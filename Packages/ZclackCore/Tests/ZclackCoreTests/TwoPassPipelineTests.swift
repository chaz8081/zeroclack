import Foundation
import Synchronization
import Testing
@testable import ZclackCore

/// Emits a *confirmed* "p1" per chunk, so we can check the pipeline downgrades it.
private struct FakePass1: StreamingRecognizer {
    func prepare() async throws {}
    func run(audio: AsyncStream<AudioChunk>, emit: @escaping @Sendable (RecognitionEvent) -> Void) async throws {
        for await chunk in audio {
            emit(.confirmed(text: "p1", span: TimeSpan(start: chunk.startTime, end: chunk.endTime)))
        }
    }
}

/// Returns scripted boundaries keyed by chunk.startSample.
private actor ScriptedDetector: UtteranceDetector {
    let script: [Int: [UtteranceBoundary]]
    let trailing: [UtteranceBoundary]
    init(_ script: [Int: [UtteranceBoundary]], trailing: [UtteranceBoundary] = []) {
        self.script = script
        self.trailing = trailing
    }
    func prepare() async throws {}
    func process(_ chunk: AudioChunk) async throws -> [UtteranceBoundary] { script[chunk.startSample] ?? [] }
    func flush() async -> [UtteranceBoundary] { trailing }
}

private struct CountingPass2: SegmentRecognizer {
    func prepare() async throws {}
    func transcribe(samples: [Float]) async throws -> String { "seg\(samples.count)" }
}

private func run(chunks: Int, detector: ScriptedDetector) async throws -> [RecognitionEvent] {
    let pipeline = TwoPassPipeline(pass1: FakePass1(), detector: detector, pass2: CountingPass2(), padding: 0.2)
    let recorder = EventRecorder()
    let audio = AsyncStream.of(AudioChunk.split(Array(repeating: 0, count: chunks * 1600)))
    try await pipeline.run(audio: audio) { recorder.record($0) }
    return recorder.events
}

private func confirmed(_ events: [RecognitionEvent]) -> [RecognitionEvent] {
    events.filter { if case .confirmed = $0 { true } else { false } }
}

@Test func pass1IsDowngradedAndSegmentIsConfirmed() async throws {
    let events = try await run(chunks: 20, detector: ScriptedDetector([
        3_200: [.speechStart(0.2)],
        17_600: [.speechEnd(1.0)],   // buffer holds 1.2 s when this fires
    ]))
    #expect(events.filter { if case .hypothesis("p1", _) = $0 { true } else { false } }.count == 20)
    #expect(confirmed(events) == [.confirmed(text: "seg19200", span: TimeSpan(start: 0.2, end: 1.0))])
}

@Test func openUtteranceIsClosedAtEndOfAudio() async throws {
    let events = try await run(chunks: 10, detector: ScriptedDetector([3_200: [.speechStart(0.2)]]))
    #expect(confirmed(events) == [.confirmed(text: "seg16000", span: TimeSpan(start: 0.2, end: 1.0))])
}

@Test func detectorFlushBoundariesAreHonored() async throws {
    let events = try await run(chunks: 10, detector: ScriptedDetector(
        [3_200: [.speechStart(0.2)]], trailing: [.speechEnd(0.9)]))
    #expect(confirmed(events) == [.confirmed(text: "seg16000", span: TimeSpan(start: 0.2, end: 0.9))])
}

@Test func segmentsAreConfirmedInOrder() async throws {
    let events = try await run(chunks: 20, detector: ScriptedDetector([
        3_200: [.speechStart(0.2)],
        9_600: [.speechEnd(0.5)],    // cut 0.0 ..< 0.7 s
        12_800: [.speechStart(0.8)],
        17_600: [.speechEnd(1.0)],   // cut 0.7 ..< 1.2 s
    ]))
    #expect(Transcript.final(from: events) == "seg11200 seg8000")
}

// MARK: - Fail-fast / never-hang

private struct TestError: Error {}

/// Pass 2 that suspends until `open()` is called.
private actor Gate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func open() {
        isOpen = true
        for w in waiters { w.resume() }
        waiters = []
    }
}

private struct GatedPass2: SegmentRecognizer {
    let gate: Gate
    func prepare() async throws {}
    func transcribe(samples: [Float]) async throws -> String {
        await gate.wait()
        return "seg\(samples.count)"
    }
}

private struct ThrowingPass2: SegmentRecognizer {
    func prepare() async throws {}
    func transcribe(samples: [Float]) async throws -> String { throw TestError() }
}

private final class RecordingPass2: SegmentRecognizer {
    let calls = Mutex<[Int]>([])
    func prepare() async throws {}
    func transcribe(samples: [Float]) async throws -> String {
        calls.withLock { $0.append(samples.count) }
        return "seg"
    }
}

private actor ThrowingDetector: UtteranceDetector {
    var seen = 0
    func prepare() async throws {}
    func process(_ chunk: AudioChunk) async throws -> [UtteranceBoundary] {
        seen += 1
        if seen == 2 { throw TestError() }
        return []
    }
    func flush() async -> [UtteranceBoundary] { [] }
}

private struct ThrowingPass1: StreamingRecognizer {
    func prepare() async throws {}
    func run(audio: AsyncStream<AudioChunk>, emit: @escaping @Sendable (RecognitionEvent) -> Void) async throws {
        for await _ in audio { throw TestError() }
    }
}

private func audioStream(chunks: Int) -> AsyncStream<AudioChunk> {
    .of(AudioChunk.split(Array(repeating: 0, count: chunks * 1600)))
}

@Test(.timeLimit(.minutes(1)))
func pass2NeverBlocksPass1() async throws {
    let gate = Gate()
    let detector = ScriptedDetector([3_200: [.speechStart(0.2)], 17_600: [.speechEnd(1.0)]])
    let pipeline = TwoPassPipeline(pass1: FakePass1(), detector: detector, pass2: GatedPass2(gate: gate), padding: 0.2)
    let recorder = EventRecorder()
    let task = Task { try await pipeline.run(audio: audioStream(chunks: 20)) { recorder.record($0) } }

    for _ in 0..<200 {
        if recorder.events.count >= 20 { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    let before = recorder.events
    #expect(before.filter { if case .hypothesis = $0 { true } else { false } }.count == 20)
    #expect(confirmed(before).isEmpty)

    await gate.open()
    try await task.value
    #expect(confirmed(recorder.events).count == 1)
}

@Test(.timeLimit(.minutes(1)))
func throwingPass2FailsRunWithoutHanging() async throws {
    let detector = ScriptedDetector([3_200: [.speechStart(0.2)], 9_600: [.speechEnd(0.5)]])
    let pipeline = TwoPassPipeline(pass1: FakePass1(), detector: detector, pass2: ThrowingPass2())
    await #expect(throws: TestError.self) {
        try await pipeline.run(audio: audioStream(chunks: 20)) { _ in }
    }
}

@Test(.timeLimit(.minutes(1)))
func throwingDetectorFailsRunWithoutHanging() async throws {
    let pipeline = TwoPassPipeline(pass1: FakePass1(), detector: ThrowingDetector(), pass2: CountingPass2())
    await #expect(throws: TestError.self) {
        try await pipeline.run(audio: audioStream(chunks: 20)) { _ in }
    }
}

@Test(.timeLimit(.minutes(1)))
func throwingPass1FailsRunWithoutHanging() async throws {
    let pipeline = TwoPassPipeline(
        pass1: ThrowingPass1(), detector: ScriptedDetector([:]), pass2: CountingPass2())
    await #expect(throws: TestError.self) {
        try await pipeline.run(audio: audioStream(chunks: 10_000)) { _ in }
    }
}

@Test(.timeLimit(.minutes(1)))
func emptySegmentsAreSkipped() async throws {
    // Second segment is fully covered by the first cut (0.0 ..< 0.7 s), so its padded slice is empty.
    let detector = ScriptedDetector([
        3_200: [.speechStart(0.2)],
        9_600: [.speechEnd(0.5)],
        12_800: [.speechStart(0.3), .speechEnd(0.5)],
    ])
    let pass2 = RecordingPass2()
    let pipeline = TwoPassPipeline(pass1: FakePass1(), detector: detector, pass2: pass2, padding: 0.2)
    try await pipeline.run(audio: audioStream(chunks: 20)) { _ in }
    let calls = pass2.calls.withLock { $0 }
    #expect(calls == [11_200])
}
