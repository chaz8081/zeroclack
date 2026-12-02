import AVFoundation
import CoreAudio
import Foundation
import Synchronization
import Testing
import ZclackCore
@testable import ZclackAudio

/// Dev-only checks against the real microphone (backlog items 2 and 3, ADR-012). Off by default:
/// they turn the microphone on. Run with `ZCLACK_MIC_TESTS=1 xcrun swift test --filter
/// MicrophoneLiveTests`. They print timings only, never audio.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["ZCLACK_MIC_TESTS"] == "1"))
struct MicrophoneLiveTests {
    /// Whether any process is running audio input on the default input device (what drives
    /// macOS's microphone indicator).
    private static func defaultInputIsRunning() -> Bool {
        var device = AudioObjectID(0)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        var running: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        address.mSelector = kAudioDevicePropertyDeviceIsRunningSomewhere
        AudioObjectGetPropertyData(device, &address, 0, nil, &size, &running)
        return running != 0
    }

    /// Milliseconds from `start()` to the first chunk.
    private static func timeToFirstChunk(_ source: MicrophoneSource) async throws -> Double {
        let clock = ContinuousClock()
        let begin = clock.now
        let stream = try source.start()
        var elapsed = Duration.zero
        for await _ in stream {
            elapsed = clock.now - begin
            break
        }
        source.stop()
        return Double(elapsed.components.attoseconds) / 1e15 + Double(elapsed.components.seconds) * 1000
    }

    @Test func prepareStartsNoAudioInput() async throws {
        try #require(!Self.defaultInputIsRunning(), "another app is using the microphone")
        let source = MicrophoneSource()
        source.prepare()
        source.waitForPendingWork()
        #expect(!Self.defaultInputIsRunning())
        _ = try await Self.timeToFirstChunk(source)
        source.waitForPendingWork() // the prepare after stop
        try await Task.sleep(for: .milliseconds(200))
        #expect(!Self.defaultInputIsRunning())
    }

    @Test func startLatency() async throws {
        var cold: [Double] = []
        var prepared: [Double] = []
        for _ in 0..<5 {
            cold.append(try await Self.timeToFirstChunk(MicrophoneSource()))
            let source = MicrophoneSource()
            source.prepare()
            source.waitForPendingWork()
            prepared.append(try await Self.timeToFirstChunk(source))
            try await Task.sleep(for: .milliseconds(200))
        }
        func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }
        print(String(format: "start to first chunk: cold p50 %.0f ms, prepared p50 %.0f ms", median(cold), median(prepared)))
        #expect(median(prepared) < median(cold))
    }

    @Test func restartContinuesTheStream() async throws {
        let source = MicrophoneSource()
        let stream = try source.start()
        let chunks = Mutex<[AudioChunk]>([])
        let reader = Task { for await chunk in stream { chunks.withLock { $0.append(chunk) } } }
        try await Task.sleep(for: .milliseconds(400))
        source.configurationChanged() // what the hardware notification does
        try await Task.sleep(for: .milliseconds(600))
        source.stop()
        await reader.value
        let all = chunks.withLock { $0 }
        var next = 0
        for chunk in all {
            #expect(chunk.startSample == next)
            next += chunk.samples.count
        }
        #expect(source.interruption == nil)
        // About 1 s of wall time, less the restart gap.
        print("samples after restart test:", next)
        #expect(next > 12_000)
    }
}
