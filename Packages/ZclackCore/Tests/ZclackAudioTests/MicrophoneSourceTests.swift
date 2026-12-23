import AVFoundation
import CoreAudio
import Foundation
import Synchronization
import Testing
import ZclackCore
@testable import ZclackAudio

private struct StartFailure: Error {}

private func format(_ rate: Double, channels: AVAudioChannelCount = 1) -> AVAudioFormat {
    AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: channels, interleaved: false)!
}

/// AVAudioEngine, scripted: the test pushes buffers through the tap and changes the input.
/// Like the real engine, it reports the input format it saw when it was built: after a hardware
/// change its format is stale until `rebuild()`. A tap whose format doesn't match the hardware is
/// recorded (the real engine raises a fatal exception).
private final class FakeEngine: CaptureEngine, @unchecked Sendable {
    struct Counts: Equatable {
        var prepares = 0, starts = 0, stops = 0, rebuilds = 0, taps = 0, tapRemovals = 0, tapMismatches = 0
    }

    private let lock = NSLock()
    private var hardware: AVAudioFormat
    private var engineFormat: AVAudioFormat
    private var tap: (@Sendable (AVAudioPCMBuffer) -> Void)?
    private var staleTap: (@Sendable (AVAudioPCMBuffer) -> Void)?
    private var handler: (@Sendable () -> Void)?
    private var _counts = Counts()
    private var _running = false
    private var _prepared = false
    private var _bluetooth = false
    /// start() fails this many more times.
    var startFailures = 0
    /// The next rebuild's new engine posts a change notification while it is being built.
    var notifiesDuringNextRebuild = false

    init(format: AVAudioFormat, bluetooth: Bool = false) {
        hardware = format
        engineFormat = format
        _bluetooth = bluetooth
    }

    var counts: Counts { lock.withLock { _counts } }
    var isPrepared: Bool { lock.withLock { _prepared } }
    var bluetooth: Bool {
        get { lock.withLock { _bluetooth } }
        set { lock.withLock { _bluetooth = newValue } }
    }

    var inputFormat: AVAudioFormat { lock.withLock { engineFormat } }
    var isRunning: Bool { lock.withLock { _running } }
    var inputMayBeBluetooth: Bool { lock.withLock { _bluetooth } }
    func installTap(format: AVAudioFormat, _ block: @escaping @Sendable (AVAudioPCMBuffer) -> Void) {
        lock.withLock {
            if format != hardware { _counts.tapMismatches += 1 }
            tap = block
            _counts.taps += 1
        }
    }
    func removeTap() {
        lock.withLock {
            if tap != nil { staleTap = tap }
            tap = nil
            _counts.tapRemovals += 1
        }
    }
    func prepare() { lock.withLock { _prepared = true; _counts.prepares += 1 } }
    func start() throws {
        try lock.withLock {
            _counts.starts += 1
            if startFailures > 0 {
                startFailures -= 1
                throw StartFailure()
            }
            _running = true
            _prepared = false
        }
    }
    func stop() { lock.withLock { _running = false; _prepared = false; _counts.stops += 1 } }
    func rebuild() {
        let notify = lock.withLock {
            _running = false
            _prepared = false
            tap = nil
            engineFormat = hardware
            _counts.rebuilds += 1
            defer { notifiesDuringNextRebuild = false }
            return notifiesDuringNextRebuild ? handler : nil
        }
        notify?()
    }
    func setConfigurationChangeHandler(_ handler: @escaping @Sendable () -> Void) {
        lock.withLock { self.handler = handler }
    }

    /// Sends `count` frames of a 440 Hz tone in the current input format through the tap.
    func push(_ count: Int) {
        let (tap, format) = lock.withLock { (self.tap, self.hardware) }
        tap?(Self.tone(count, format))
    }

    /// Sends a buffer through the tap that was removed last, like a late audio-thread callback.
    func pushThroughStaleTap(_ count: Int, format: AVAudioFormat) {
        let staleTap = lock.withLock { self.staleTap }
        staleTap?(Self.tone(count, format))
    }

    /// The hardware changes (AirPods plugged in, default input switched): like AVAudioEngine,
    /// the engine stops itself, then the change notification arrives.
    func changeInput(to newFormat: AVAudioFormat) {
        let handler = lock.withLock {
            hardware = newFormat
            _running = false
            _prepared = false
            return self.handler
        }
        handler?()
    }

    /// A change that leaves the engine running (an output-only change, say).
    func changeOutputOnly() {
        let handler = lock.withLock { self.handler }
        handler?()
    }

    private static func tone(_ count: Int, _ format: AVAudioFormat) -> AVAudioPCMBuffer {
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(max(count, 1)))!
        buffer.frameLength = AVAudioFrameCount(count)
        for channel in 0..<Int(format.channelCount) {
            for i in 0..<count {
                buffer.floatChannelData![channel][i] = Float(sin(2 * Double.pi * 440 * Double(i) / format.sampleRate)) * 0.5
            }
        }
        return buffer
    }
}

/// Collects a stream's chunks in the background.
private final class Collector: Sendable {
    private final class Box: Sendable { let chunks = Mutex<[AudioChunk]>([]) }
    private let box: Box
    private let task: Task<Void, Never>

    init(_ stream: AsyncStream<AudioChunk>) {
        let box = Box()
        self.box = box
        task = Task { for await chunk in stream { box.chunks.withLock { $0.append(chunk) } } }
    }

    var all: [AudioChunk] { box.chunks.withLock { $0 } }
    var sampleCount: Int { all.reduce(0) { $0 + $1.samples.count } }

    func waitUntilFinished() async { await task.value }
}

/// Each chunk starts where the previous one ended: SampleBuffer requires it.
private func isContiguous(_ chunks: [AudioChunk]) -> Bool {
    var next = 0
    for chunk in chunks {
        guard chunk.startSample == next else { return false }
        next += chunk.samples.count
    }
    return true
}

@Suite struct MicrophoneSourceTests {
    @Test func capturesContiguousPipelineChunks() async throws {
        let engine = FakeEngine(format: format(48_000))
        let source = MicrophoneSource(engine: engine)
        let collector = Collector(try source.start())
        for _ in 0..<5 { engine.push(4_800) }       // 0.5 s at 48 kHz
        source.stop()
        await collector.waitUntilFinished()
        #expect(isContiguous(collector.all))
        #expect(abs(collector.sampleCount - 8_000) <= 160)
        #expect(source.interruption == nil)
        #expect(!engine.isRunning)
    }

    @Test func inputChangeRestartsOnTheNewInputAndContinuesTheStream() async throws {
        let engine = FakeEngine(format: format(48_000))
        let source = MicrophoneSource(engine: engine)
        let collector = Collector(try source.start())
        for _ in 0..<5 { engine.push(4_800) }       // 0.5 s at 48 kHz
        engine.changeInput(to: format(44_100, channels: 2))
        source.waitForPendingWork()
        #expect(engine.isRunning)
        #expect(engine.counts.rebuilds == 1)
        #expect(engine.counts.taps == 2)
        for _ in 0..<5 { engine.push(4_410) }       // 0.5 s at 44.1 kHz stereo
        source.stop()
        await collector.waitUntilFinished()
        // Nothing heard before the change is lost, and the stream stays one timeline.
        #expect(isContiguous(collector.all))
        #expect(abs(collector.sampleCount - 16_000) <= 320)
        #expect(source.interruption == nil)
        #expect(source.droppedBuffers == 0)
    }

    @Test func inputGoingAwayFinishesTheStreamAndKeepsWhatWasHeard() async throws {
        let engine = FakeEngine(format: format(48_000))
        let source = MicrophoneSource(engine: engine)
        let collector = Collector(try source.start())
        for _ in 0..<5 { engine.push(4_800) }
        engine.changeInput(to: format(0))             // no input device left
        source.waitForPendingWork()
        await collector.waitUntilFinished()
        #expect(source.interruption == .inputLost)
        #expect(abs(collector.sampleCount - 8_000) <= 160)
        #expect(isContiguous(collector.all))
        // The session still calls stop(); it must be harmless and keep the reason.
        source.stop()
        #expect(source.interruption == .inputLost)
    }

    @Test func failedRestartFinishesTheStream() async throws {
        let engine = FakeEngine(format: format(48_000))
        let source = MicrophoneSource(engine: engine)
        let collector = Collector(try source.start())
        engine.push(4_800)
        engine.startFailures = 1
        engine.changeInput(to: format(16_000))
        source.waitForPendingWork()
        await collector.waitUntilFinished()
        #expect(source.interruption == .inputChanged)
        #expect(collector.sampleCount > 0)
        #expect(!engine.isRunning)
    }

    @Test func endlessInputChangesFinishTheStream() async throws {
        let engine = FakeEngine(format: format(48_000))
        let source = MicrophoneSource(engine: engine)
        let collector = Collector(try source.start())
        for i in 0..<(MicrophoneSource.maxRestarts + 1) {
            engine.changeInput(to: format(i.isMultiple(of: 2) ? 44_100 : 48_000))
            source.waitForPendingWork()
        }
        await collector.waitUntilFinished()
        #expect(source.interruption == .inputChanged)
        #expect(engine.counts.starts == MicrophoneSource.maxRestarts + 1)
    }

    @Test func aChangeThatLeavesTheEngineRunningIsIgnored() async throws {
        let engine = FakeEngine(format: format(48_000))
        let source = MicrophoneSource(engine: engine)
        let collector = Collector(try source.start())
        engine.push(4_800)
        engine.changeOutputOnly()
        source.waitForPendingWork()
        #expect(engine.counts.rebuilds == 0)
        #expect(engine.counts.starts == 1)
        engine.push(4_800)
        source.stop()
        await collector.waitUntilFinished()
        #expect(isContiguous(collector.all))
        #expect(abs(collector.sampleCount - 3_200) <= 160)
    }

    @Test func aLateBufferFromTheOldInputIsIgnored() async throws {
        let engine = FakeEngine(format: format(48_000))
        let source = MicrophoneSource(engine: engine)
        let collector = Collector(try source.start())
        engine.push(4_800)
        engine.changeInput(to: format(16_000))
        source.waitForPendingWork()
        engine.pushThroughStaleTap(4_800, format: format(48_000))
        engine.push(1_600)
        source.stop()
        await collector.waitUntilFinished()
        #expect(source.droppedBuffers == 0)
        #expect(isContiguous(collector.all))
        #expect(abs(collector.sampleCount - 3_200) <= 160)
    }

    @Test func restartAfterAnInterruptionClearsIt() async throws {
        let engine = FakeEngine(format: format(48_000))
        let source = MicrophoneSource(engine: engine)
        _ = try source.start()
        engine.changeInput(to: format(0))
        source.waitForPendingWork()
        #expect(source.interruption == .inputLost)
        source.stop()
        #expect(throws: AudioIOError.noInputDevice) { try source.start() }
        engine.changeInput(to: format(48_000))
        source.waitForPendingWork()
        let collector = Collector(try source.start())
        #expect(source.interruption == nil)
        engine.push(4_800)
        source.stop()
        await collector.waitUntilFinished()
        #expect(collector.all.first?.startSample == 0)
    }

    @Test func secondStartIsRefused() throws {
        let engine = FakeEngine(format: format(48_000))
        let source = MicrophoneSource(engine: engine)
        _ = try source.start()
        #expect(throws: AudioIOError.alreadyRunning) { try source.start() }
        source.stop()
    }

    @Test func failedStartFinishesTheStreamAndAllowsAnotherTry() throws {
        let engine = FakeEngine(format: format(48_000))
        engine.startFailures = 1
        let source = MicrophoneSource(engine: engine)
        #expect(throws: StartFailure.self) { try source.start() }
        _ = try source.start()
        #expect(engine.isRunning)
        source.stop()
    }

    @Test func aMissingMicrophoneIsExplainedInPlainWords() {
        let error: any Error = AudioIOError.noInputDevice
        #expect((error as? any LocalizedError)?.errorDescription == "No microphone found. Connect one and try again.")
    }

    // MARK: Level

    @Test func levelFollowsTheMicrophoneAndIsZeroWhenOff() async throws {
        let engine = FakeEngine(format: format(48_000))
        let source = MicrophoneSource(engine: engine)
        #expect(source.level == 0)
        let collector = Collector(try source.start())
        engine.push(4_800)
        #expect(source.level > 0)
        source.stop()
        #expect(source.level == 0)
        await collector.waitUntilFinished()
    }

    @Test func levelIsZeroAfterAnInterruptionAndAFailedStart() throws {
        let engine = FakeEngine(format: format(48_000))
        let source = MicrophoneSource(engine: engine)
        _ = try source.start()
        engine.push(4_800)
        engine.changeInput(to: format(0))             // no input device left
        source.waitForPendingWork()
        #expect(source.level == 0)
        source.stop()
        engine.changeInput(to: format(48_000))
        source.waitForPendingWork()
        engine.startFailures = 1
        #expect(throws: StartFailure.self) { try source.start() }
        #expect(source.level == 0)
    }

    @Test func levelIsZeroWhileRestartingOnANewInput() throws {
        let engine = FakeEngine(format: format(48_000))
        let source = MicrophoneSource(engine: engine)
        _ = try source.start()
        engine.push(4_800)
        engine.changeInput(to: format(44_100))
        source.waitForPendingWork()
        #expect(source.level == 0)                    // nothing heard from the new input yet
        engine.push(4_410)
        #expect(source.level > 0)
        source.stop()
    }

    // MARK: Start latency (backlog item 3)

    @Test func prepareReadiesTheEngineWithoutStartingIt() {
        let engine = FakeEngine(format: format(48_000))
        let source = MicrophoneSource(engine: engine)
        source.prepare()
        source.prepare()
        source.waitForPendingWork()
        #expect(engine.isPrepared)
        #expect(!engine.isRunning)
        #expect(engine.counts.prepares == 1)
    }

    @Test func stopPreparesForTheNextDictationWithoutStarting() throws {
        let engine = FakeEngine(format: format(48_000))
        let source = MicrophoneSource(engine: engine)
        source.prepare()
        source.waitForPendingWork()
        _ = try source.start()
        source.stop()
        source.waitForPendingWork()
        #expect(engine.isPrepared)
        #expect(!engine.isRunning)
    }

    @Test func inputChangeWhileIdleRebuildsAndPrepares() throws {
        let engine = FakeEngine(format: format(48_000))
        let source = MicrophoneSource(engine: engine)
        source.prepare()
        source.waitForPendingWork()
        engine.changeInput(to: format(44_100))
        source.waitForPendingWork()
        #expect(engine.counts.rebuilds == 1)
        #expect(engine.isPrepared)
        #expect(!engine.isRunning)
        _ = try source.start()
        #expect(engine.counts.taps == 1)
        source.stop()
    }

    @Test func noInputDeviceIsNotPrepared() {
        let engine = FakeEngine(format: format(0))
        let source = MicrophoneSource(engine: engine)
        source.prepare()
        source.waitForPendingWork()
        #expect(!engine.isPrepared)
    }

    // MARK: Review fixes

    @Test func noPreparingWithoutAPrepareRequest() throws {
        let engine = FakeEngine(format: format(48_000))
        let source = MicrophoneSource(engine: engine)
        _ = try source.start()
        source.stop()
        source.waitForPendingWork()
        #expect(!engine.isPrepared)
        #expect(engine.counts.rebuilds == 1)          // released after stop
        engine.changeInput(to: format(44_100))       // idle change: rebuilt, not prepared
        source.waitForPendingWork()
        #expect(engine.counts.rebuilds == 2)
        #expect(!engine.isPrepared)
        #expect(engine.counts.prepares == 0)
    }

    @Test func unprepareReleasesTheInputAndStopsLaterPreparing() throws {
        let engine = FakeEngine(format: format(48_000))
        let source = MicrophoneSource(engine: engine)
        source.prepare()
        source.waitForPendingWork()
        #expect(engine.isPrepared)
        source.unprepare()
        source.waitForPendingWork()
        #expect(!engine.isPrepared)
        #expect(engine.counts.rebuilds == 1)
        _ = try source.start()
        source.stop()
        engine.changeInput(to: format(44_100))
        source.waitForPendingWork()
        #expect(!engine.isPrepared)
        #expect(engine.counts.prepares == 1)
    }

    @Test func aBluetoothInputIsNotPreparedAhead() throws {
        let engine = FakeEngine(format: format(24_000), bluetooth: true)
        let source = MicrophoneSource(engine: engine)
        source.prepare()
        source.waitForPendingWork()
        #expect(!engine.isPrepared)
        _ = try source.start()
        source.stop()
        source.waitForPendingWork()
        #expect(!engine.isPrepared)
        engine.changeInput(to: format(16_000))
        source.waitForPendingWork()
        #expect(!engine.isPrepared)
        // Back on the built-in microphone: prepared again.
        engine.bluetooth = false
        engine.changeInput(to: format(48_000))
        source.waitForPendingWork()
        #expect(engine.isPrepared)
    }

    @Test func bluetoothStartUpChangesDoNotCountTowardTheLimit() async throws {
        let engine = FakeEngine(format: format(24_000), bluetooth: true)
        let source = MicrophoneSource(engine: engine, startUpGrace: .seconds(60))
        let collector = Collector(try source.start())
        for i in 0..<(MicrophoneSource.maxRestarts + 2) {
            engine.changeInput(to: format(i.isMultiple(of: 2) ? 16_000 : 24_000))
            source.waitForPendingWork()
        }
        #expect(engine.isRunning)
        #expect(source.interruption == nil)
        engine.push(1_600)
        source.stop()
        await collector.waitUntilFinished()
        #expect(isContiguous(collector.all))
    }

    @Test func startUpGraceIsOnlyForBluetooth() async throws {
        let engine = FakeEngine(format: format(48_000))
        let source = MicrophoneSource(engine: engine, startUpGrace: .seconds(60))
        let collector = Collector(try source.start())
        for i in 0..<(MicrophoneSource.maxRestarts + 1) {
            engine.changeInput(to: format(i.isMultiple(of: 2) ? 44_100 : 48_000))
            source.waitForPendingWork()
        }
        await collector.waitUntilFinished()
        #expect(source.interruption == .inputChanged)
    }

    @Test func theNextStartAfterTheRestartLimitUsesARebuiltEngine() async throws {
        let engine = FakeEngine(format: format(48_000))
        let source = MicrophoneSource(engine: engine)
        let collector = Collector(try source.start())
        for i in 0..<(MicrophoneSource.maxRestarts + 1) {
            engine.changeInput(to: format(i.isMultiple(of: 2) ? 44_100 : 48_000))
            source.waitForPendingWork()
        }
        await collector.waitUntilFinished()
        #expect(source.interruption == .inputChanged)
        let rebuildsAtLimit = engine.counts.rebuilds
        // Rebuilt before the next start, whether by start() itself or by the release after stop.
        source.suspendQueueForTesting()
        source.stop()
        _ = try source.start()
        #expect(engine.counts.rebuilds == rebuildsAtLimit + 1)
        #expect(engine.counts.tapMismatches == 0)
        source.resumeQueueForTesting()
        source.waitForPendingWork()
        source.stop()
    }

    @Test func aNotificationDuringARebuildIsNotLost() throws {
        let engine = FakeEngine(format: format(48_000))
        let source = MicrophoneSource(engine: engine)
        source.suspendQueueForTesting()
        engine.changeInput(to: format(44_100))
        engine.notifiesDuringNextRebuild = true
        _ = try source.start()                        // rebuilds; the new engine reports a change
        source.stop()
        _ = try source.start()                        // so this start rebuilds again
        #expect(engine.counts.rebuilds == 2)
        source.stop()
        source.resumeQueueForTesting()
        source.waitForPendingWork()
    }

    @Test func unprepareDuringADictationReleasesTheEngineAfterIt() throws {
        let engine = FakeEngine(format: format(48_000))
        let source = MicrophoneSource(engine: engine)
        source.prepare()
        source.waitForPendingWork()
        _ = try source.start()
        source.unprepare()                            // access turned off mid-dictation
        source.waitForPendingWork()
        #expect(engine.counts.rebuilds == 0)          // not while running
        source.stop()
        source.waitForPendingWork()
        #expect(engine.counts.rebuilds == 1)
        #expect(!engine.isPrepared)
    }

    @Test func aChangeQueuedBeforeStartIsHandledByStart() throws {
        let engine = FakeEngine(format: format(48_000))
        let source = MicrophoneSource(engine: engine)
        source.suspendQueueForTesting()
        engine.changeInput(to: format(44_100))       // the notification; its work waits in the queue
        _ = try source.start()
        #expect(engine.counts.rebuilds == 1)
        #expect(engine.counts.tapMismatches == 0)
        source.resumeQueueForTesting()
        source.waitForPendingWork()
        #expect(engine.isRunning)                     // the queued change found nothing to do
        #expect(engine.counts.rebuilds == 1)
        source.stop()
    }

    @Test func noTestedPathInstallsAMismatchedTap() async throws {
        let engine = FakeEngine(format: format(48_000))
        let source = MicrophoneSource(engine: engine)
        source.prepare()
        let collector = Collector(try source.start())
        engine.changeInput(to: format(44_100, channels: 2))
        source.waitForPendingWork()
        engine.changeInput(to: format(0))
        source.waitForPendingWork()
        await collector.waitUntilFinished()
        source.stop()
        engine.changeInput(to: format(16_000))
        source.waitForPendingWork()
        _ = try source.start()
        source.stop()
        #expect(engine.counts.tapMismatches == 0)
    }

    @Test func transportTypeBluetoothCheck() {
        #expect(SystemCaptureEngine.isBluetooth(transportType: kAudioDeviceTransportTypeBluetooth))
        #expect(SystemCaptureEngine.isBluetooth(transportType: kAudioDeviceTransportTypeBluetoothLE))
        #expect(!SystemCaptureEngine.isBluetooth(transportType: kAudioDeviceTransportTypeBuiltIn))
        #expect(!SystemCaptureEngine.isBluetooth(transportType: kAudioDeviceTransportTypeUSB))
    }
}
