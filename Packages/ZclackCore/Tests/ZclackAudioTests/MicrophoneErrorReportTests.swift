@preconcurrency import AVFoundation
import Synchronization
import Testing
import ZclackCore
@testable import ZclackAudio

private struct StartRefused: Error {}

/// An input that changes, and then refuses to start again.
private final class OneStartEngine: CaptureEngine, @unchecked Sendable {
    private let state = Mutex((starts: 0, running: false))
    let inputFormat = AudioFormats.pipeline
    var isRunning: Bool { state.withLock { $0.running } }
    let inputMayBeBluetooth = false
    func installTap(format: AVAudioFormat, _ block: @escaping @Sendable (AVAudioPCMBuffer) -> Void) {}
    func removeTap() {}
    func prepare() {}
    func start() throws {
        try state.withLock {
            $0.starts += 1
            if $0.starts > 1 { throw StartRefused() }
            $0.running = true
        }
    }
    func stop() { state.withLock { $0.running = false } }
    func rebuild() {}
    func setConfigurationChangeHandler(_ handler: @escaping @Sendable () -> Void) {}
}

@Suite struct MicrophoneErrorReportTests {
    @Test func aFailedRestartIsReported() throws {
        let source = MicrophoneSource(engine: OneStartEngine())
        let reports = Mutex<[(MicrophoneSource.SilentFailure, Bool)]>([])
        source.onError = { failure, error in reports.withLock { $0.append((failure, error is StartRefused)) } }
        _ = try source.start()
        source.simulateConfigurationChange()
        source.waitForPendingWork()
        let seen = reports.withLock { $0 }
        #expect(seen.map(\.0) == [.restart])
        #expect(seen.map(\.1) == [true])
        #expect(source.interruption == .inputChanged)
    }
}
