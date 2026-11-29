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
