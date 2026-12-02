@preconcurrency import AVFoundation
import ZclackCore

/// Captures the default input device as 16 kHz mono chunks. Audio stays in memory.
///
/// When the input device changes mid-dictation (AirPods connected or removed, a new default
/// input), capture restarts on the new device and the stream goes on with contiguous sample
/// indices. If it cannot restart, or no input is left, the stream finishes and `interruption`
/// says why (ADR-012).
///
/// The engine is prepared ahead of time (`prepare()`, and again after each stop) so a start
/// only has to turn the microphone on. Preparing starts no audio input: the microphone is on
/// only between `start()` and `stop()`.
public final class MicrophoneSource: @unchecked Sendable {
    /// More input changes than this in one dictation end it (`.inputChanged`): the device is
    /// flapping, and each restart loses a little audio.
    static let maxRestarts = 5

    private let engine: any CaptureEngine
    /// Serializes every engine call and the fields marked (engine). Never taken by the tap.
    private let engineLock = NSLock()
    /// Runs configuration changes and the prepare after stop, off the hotkey and stop paths.
    private let queue = DispatchQueue(label: "dev.zclack.microphone", qos: .userInitiated)
    private var prepared = false // (engine)
    private var restarts = 0     // (engine)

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

    public convenience init() {
        self.init(engine: SystemCaptureEngine())
    }

    init(engine: any CaptureEngine) {
        self.engine = engine
        let queue = queue
        engine.setConfigurationChangeHandler { [weak self] in
            queue.async { [weak self] in self?.configurationChanged() }
        }
    }

    /// Buffers the tap failed to convert and therefore dropped.
    public var droppedBuffers: Int { lock.withLock { dropped } }

    /// Why the last stream finished by itself, if it did. Cleared by `start()`.
    public var interruption: CaptureInterruption? { lock.withLock { _interruption } }

    public static func requestPermission() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    /// Gets the engine ready, in the background, so the next `start()` is quicker (the first
    /// preparation takes about 0.1–0.2 s). Starts no audio input. Call only once microphone
    /// access is granted. Cheap when already prepared.
    public func prepare() {
        queue.async { [weak self] in
            guard let self else { return }
            engineLock.withLock { prepareIfIdle() }
        }
    }

    public func start() throws -> AsyncStream<AudioChunk> {
        try engineLock.withLock {
            guard !lock.withLock({ running }) else { throw AudioIOError.alreadyRunning }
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
                _interruption = nil
                tapGeneration += 1
                return tapGeneration
            }
            restarts = 0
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
        // Ready for the next dictation, without delaying this one's text.
        prepare()
    }

    /// For tests: waits until queued configuration changes and prepares have run.
    func waitForPendingWork() {
        queue.sync {}
    }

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
                tapGeneration += 1
            }
            restarts += 1
            guard restarts <= Self.maxRestarts else {
                lock.withLock { finish(drain: false, interruption: .inputChanged) }
                return
            }
            // A fresh engine reads the new hardware format; the old one's formats can be stale,
            // and a tap whose format does not match the hardware is fatal.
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
                engine.removeTap()
                engine.stop()
                lock.withLock { finish(drain: false, interruption: .inputChanged) }
            }
        }
    }

    // MARK: Helpers

    static func isUsable(_ format: AVAudioFormat) -> Bool {
        format.sampleRate > 0 && format.channelCount > 0
    }

    /// Caller holds `engineLock`.
    private func prepareIfIdle() {
        guard !prepared, !lock.withLock({ running }), Self.isUsable(engine.inputFormat) else { return }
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
        tapGeneration += 1
    }

    /// Emits what the converter still holds for the current input. Caller holds `lock`.
    private func drainConverter() {
        guard let converter, let inputFormat, let continuation,
              let empty = try? AVAudioPCMBuffer.make(samples: [], format: inputFormat),
              let tail = try? converter.convert(empty, isFinal: true)
        else { return }
        emit(tail, to: continuation)
    }

    /// Caller holds `lock`.
    private func emit(_ converted: AVAudioPCMBuffer, to continuation: AsyncStream<AudioChunk>.Continuation) {
        let samples = converted.monoFloatSamples()
        guard !samples.isEmpty else { return }
        continuation.yield(AudioChunk(samples: samples, startSample: nextStartSample))
        nextStartSample += samples.count
    }
}

extension MicrophoneSource: AudioCapture {}
