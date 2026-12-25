@preconcurrency import AVFoundation
import Synchronization
import ZclackCore

/// Captures the default input device as 16 kHz mono chunks. Audio stays in memory.
///
/// When the input device changes mid-dictation (AirPods connected or removed, a new default
/// input), capture restarts on the new device and the stream goes on with contiguous sample
/// indices. If it cannot restart, or no input is left, the stream finishes and `interruption`
/// says why (ADR-012).
///
/// Once asked to (`prepare()`), the engine is kept prepared between dictations so a start only
/// has to turn the microphone on. Preparing starts no audio input: the microphone is on only
/// between `start()` and `stop()`. A Bluetooth input is never prepared ahead: whether that
/// changes the headset's audio mode is not verified yet (ADR-012).
public final class MicrophoneSource: @unchecked Sendable {
    /// Where capture dealt with an error itself, so no caller saw it.
    public enum SilentFailure: Sendable, Equatable {
        /// Capture could not restart after the input changed.
        case restart
        /// Audio could not be converted, so a piece of it is missing.
        case conversion
    }

    /// More input changes than this in one dictation end it (`.inputChanged`): the device is
    /// flapping, and each restart loses a little audio.
    static let maxRestarts = 5

    private let engine: any CaptureEngine
    /// A Bluetooth input's changes this soon after `start()` are part of its start-up (the
    /// headset switching audio mode), not flapping: they don't count toward `maxRestarts`.
    private let startUpGrace: Duration
    /// Set by the change notification itself, before its queued work runs: the engine's formats
    /// may be stale, and a tap whose format doesn't match the hardware is fatal. `start()` and
    /// preparing rebuild the engine first while it is set.
    private let needsRebuild = Mutex(false)
    /// Set by `prepare()`, cleared by `unprepare()`: whether to keep the engine prepared.
    private let wantsPrepared = Mutex(false)
    /// Serializes every engine call and the fields marked (engine). Never taken by the tap.
    private let engineLock = NSLock()
    /// Runs configuration changes and the prepare after stop, off the hotkey and stop paths.
    private let queue = DispatchQueue(label: "dev.zclack.microphone", qos: .userInitiated)
    private var prepared = false // (engine)
    private var restarts = 0     // (engine)
    private var startedAt = ContinuousClock.now // (engine)

    /// Guards the fields below: the tap runs on an audio thread, the rest elsewhere.
    /// Lock order: `engineLock`, then `lock`.
    private let lock = NSLock()
    private var continuation: AsyncStream<AudioChunk>.Continuation?
    private var converter: PCMConverter?
    private var inputFormat: AVAudioFormat?
    private var nextStartSample = 0
    private var dropped = 0
    private var running = false
    /// Bumped whenever the tap is replaced, so a late callback from an old tap is ignored.
    private var tapGeneration = 0
    private var _interruption: CaptureInterruption?
    private var _level: Float = 0
    private var errorHandler: (@Sendable (SilentFailure, any Error) -> Void)?
    /// A failing converter fails on every buffer: one report per dictation says enough.
    private var reportedConversion = false

    public convenience init() {
        self.init(engine: SystemCaptureEngine())
    }

    init(engine: any CaptureEngine, startUpGrace: Duration = .milliseconds(300)) {
        self.engine = engine
        self.startUpGrace = startUpGrace
        let queue = queue
        engine.setConfigurationChangeHandler { [weak self] in
            self?.needsRebuild.withLock { $0 = true }
            queue.async { [weak self] in self?.configurationChanged() }
        }
    }

    /// Buffers the tap failed to convert and therefore dropped.
    public var droppedBuffers: Int { lock.withLock { dropped } }

    /// Why the last stream finished by itself, if it did. Cleared by `start()`.
    public var interruption: CaptureInterruption? { lock.withLock { _interruption } }

    /// How loud the last chunk was (0 to 1); 0 when the microphone is off.
    public var level: Float { lock.withLock { _level } }

    /// Told about errors capture handles itself (the error log). Called on a background queue,
    /// for audio conversion at most once per dictation.
    public var onError: (@Sendable (SilentFailure, any Error) -> Void)? {
        get { lock.withLock { errorHandler } }
        set { lock.withLock { errorHandler = newValue } }
    }

    public static func requestPermission() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    /// Gets the engine ready, in the background, so the next `start()` is quicker (the first
    /// preparation takes about 0.1–0.2 s), and keeps it ready after each stop and input change.
    /// Starts no audio input. Call only once microphone access is granted. Cheap when already
    /// prepared. Does nothing for a Bluetooth input.
    public func prepare() {
        wantsPrepared.withLock { $0 = true }
        queue.async { [weak self] in
            guard let self else { return }
            engineLock.withLock { prepareIfIdle() }
        }
    }

    /// Stops keeping the engine prepared and releases its input (microphone access was turned
    /// off, say). During a dictation, the input is released when it stops.
    public func unprepare() {
        wantsPrepared.withLock { $0 = false }
        queue.async { [weak self] in
            guard let self else { return }
            engineLock.withLock { releaseIfIdle() }
        }
    }

    public func start() throws -> AsyncStream<AudioChunk> {
        try engineLock.withLock {
            guard !lock.withLock({ running }) else { throw AudioIOError.alreadyRunning }
            rebuildIfNeeded()
            let format = engine.inputFormat
            guard Self.isUsable(format) else { throw AudioIOError.noInputDevice }
            let converter = try PCMConverter(from: format, to: AudioFormats.pipeline)
            let (stream, continuation) = AsyncStream<AudioChunk>.makeStream()
            let generation = lock.withLock {
                running = true
                self.converter = converter
                self.inputFormat = format
                self.continuation = continuation
                nextStartSample = 0
                dropped = 0
                reportedConversion = false
                _interruption = nil
                tapGeneration += 1
                return tapGeneration
            }
            restarts = 0
            startedAt = .now
            prepared = false
            installTap(format: format, generation: generation)
            do {
                try engine.start()
            } catch {
                engine.removeTap()
                lock.withLock { finish(drain: false, interruption: nil) }
                throw error
            }
            return stream
        }
    }

    public func stop() {
        engineLock.withLock {
            // Remove the tap and stop the engine first so the tap no longer runs concurrently.
            engine.removeTap()
            engine.stop()
            lock.withLock { finish(drain: true, interruption: nil) }
        }
        // Ready for the next dictation if wanted; otherwise (no prepare request, or `unprepare()`
        // during the dictation) release the engine's input. Off the stop path either way.
        queue.async { [weak self] in
            guard let self else { return }
            engineLock.withLock {
                if wantsPrepared.withLock({ $0 }) {
                    prepareIfIdle()
                } else {
                    releaseIfIdle()
                }
            }
        }
    }

    /// For tests: waits until queued configuration changes and prepares have run.
    func waitForPendingWork() {
        queue.sync {}
    }

    /// For tests: holds queued work back, to order it against `start()`.
    func suspendQueueForTesting() { queue.suspend() }
    func resumeQueueForTesting() { queue.resume() }

    /// For live tests: what a hardware change does. The engine stops itself, then the
    /// notification arrives.
    func simulateConfigurationChange() {
        engineLock.withLock { engine.stop() }
        configurationChanged()
    }

    // MARK: Input changes

    /// `AVAudioEngineConfigurationChange`: the engine stopped itself. While dictating, keep what
    /// was heard and restart on the current input; when idle, get ready for it.
    private func configurationChanged() {
        engineLock.withLock {
            prepared = false
            guard lock.withLock({ running }) else {
                // Rebuilding touches no input; preparing does, and only when wanted.
                // Cleared first: a notification from the new engine during the rebuild must stick.
                needsRebuild.withLock { $0 = false }
                engine.rebuild()
                prepareIfIdle()
                return
            }
            // Still running: nothing stopped (an output-only change, say), so nothing to restart.
            guard !engine.isRunning else { return }
            engine.removeTap()
            engine.stop()
            // Emit the resampler's tail for the old input; the stream itself goes on.
            lock.withLock {
                drainConverter()
                converter = nil
                inputFormat = nil
                _level = 0 // off until the new input delivers
                tapGeneration += 1
            }
            let startingUp = ContinuousClock.now - startedAt < startUpGrace && engine.inputMayBeBluetooth
            if !startingUp { restarts += 1 }
            guard restarts <= Self.maxRestarts else {
                // The next start or prepare rebuilds first.
                needsRebuild.withLock { $0 = true }
                lock.withLock { finish(drain: false, interruption: .inputChanged) }
                return
            }
            // A fresh engine reads the new hardware format; the old one's formats can be stale,
            // and a tap whose format does not match the hardware is fatal.
            needsRebuild.withLock { $0 = false }
            engine.rebuild()
            let format = engine.inputFormat
            guard Self.isUsable(format) else {
                lock.withLock { finish(drain: false, interruption: .inputLost) }
                return
            }
            do {
                let converter = try PCMConverter(from: format, to: AudioFormats.pipeline)
                let generation = lock.withLock {
                    self.converter = converter
                    inputFormat = format
                    tapGeneration += 1
                    return tapGeneration
                }
                installTap(format: format, generation: generation)
                try engine.start()
            } catch {
                lock.withLock { report(.restart, error) }
                engine.removeTap()
                engine.stop()
                needsRebuild.withLock { $0 = true }
                lock.withLock { finish(drain: false, interruption: .inputChanged) }
            }
        }
    }

    // MARK: Helpers

    static func isUsable(_ format: AVAudioFormat) -> Bool {
        format.sampleRate > 0 && format.channelCount > 0
    }

    /// Caller holds `engineLock`.
    private func rebuildIfNeeded() {
        // Cleared before rebuilding: a notification from the new engine during the rebuild must
        // stick.
        guard needsRebuild.withLock({ let was = $0; $0 = false; return was }) else { return }
        engine.rebuild()
        prepared = false
    }

    /// A fresh engine whose input node was never touched holds no input unit. Caller holds
    /// `engineLock`.
    private func releaseIfIdle() {
        guard !lock.withLock({ running }) else { return }
        needsRebuild.withLock { $0 = false }
        engine.rebuild()
        prepared = false
    }

    /// Caller holds `engineLock`.
    private func prepareIfIdle() {
        guard wantsPrepared.withLock({ $0 }), !lock.withLock({ running }) else { return }
        rebuildIfNeeded()
        guard !prepared, !engine.inputMayBeBluetooth, Self.isUsable(engine.inputFormat) else { return }
        engine.prepare()
        prepared = true
    }

    /// Caller holds `engineLock`.
    private func installTap(format: AVAudioFormat, generation: Int) {
        engine.installTap(format: format) { [weak self] buffer in
            self?.handleTap(buffer, generation: generation)
        }
    }

    private func handleTap(_ buffer: AVAudioPCMBuffer, generation: Int) {
        lock.withLock {
            guard generation == tapGeneration, let converter, let continuation else { return }
            do {
                emit(try converter.convert(buffer), to: continuation)
            } catch {
                dropped += 1
                reportConversion(error)
            }
        }
    }

    /// Ends the stream. Caller holds `lock`.
    private func finish(drain: Bool, interruption: CaptureInterruption?) {
        if drain { drainConverter() }
        if let interruption, continuation != nil { _interruption = interruption }
        continuation?.finish()
        continuation = nil
        converter = nil
        inputFormat = nil
        running = false
        _level = 0
        tapGeneration += 1
    }

    /// Emits what the converter still holds for the current input. Caller holds `lock`.
    private func drainConverter() {
        guard let converter, let inputFormat, let continuation else { return }
        do {
            let empty = try AVAudioPCMBuffer.make(samples: [], format: inputFormat)
            emit(try converter.convert(empty, isFinal: true), to: continuation)
        } catch {
            reportConversion(error)
        }
    }

    /// Caller holds `lock`.
    private func reportConversion(_ error: any Error) {
        guard !reportedConversion else { return }
        reportedConversion = true
        report(.conversion, error)
    }

    /// Caller holds `lock`. The handler runs later, off the audio thread and outside the locks.
    private func report(_ failure: SilentFailure, _ error: any Error) {
        guard let errorHandler else { return }
        queue.async { errorHandler(failure, error) }
    }

    /// Caller holds `lock`.
    private func emit(_ converted: AVAudioPCMBuffer, to continuation: AsyncStream<AudioChunk>.Continuation) {
        let samples = converted.monoFloatSamples()
        guard !samples.isEmpty else { return }
        _level = AudioLevel.normalized(samples)
        continuation.yield(AudioChunk(samples: samples, startSample: nextStartSample))
        nextStartSample += samples.count
    }
}

extension MicrophoneSource: AudioCapture {}
