import Foundation
import Testing
import ZclackAudio
import ZclackCore
@testable import FluidAudioEngine

private let env = ProcessInfo.processInfo.environment
private let integration = env["ZCLACK_INTEGRATION"] == "1"
private let modelRoot = URL(filePath: env["ZCLACK_MODELS"]
    ?? FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Library/Application Support/zclack-spike").path)

private func repoRoot(_ file: String = #filePath) -> URL {
    var url = URL(filePath: file)
    for _ in 0..<5 { url.deleteLastPathComponent() }
    return url
}

private func fox() throws -> [Float] {
    try AudioFileLoader.loadPipelineSamples(url: repoRoot().appending(path: "Tests/fixtures/smoke/fox.aiff"))
}

@Test func modelPathsFollowFluidAudioLayout() {
    let root = URL(filePath: "/tmp/m")
    #expect(FluidModelFetcher.parakeetDirectory(root).path == "/tmp/m/Models/parakeet-tdt-0.6b-v3")
    #expect(FluidModelFetcher.vadDirectory(root).path == "/tmp/m/Models/silero-vad")
}

@Test(.enabled(if: integration))
func parakeetTranscribesSmokeFixture() async throws {
    let recognizer = ParakeetSegmentRecognizer(modelRoot: modelRoot)
    try await recognizer.prepare()
    let text = try await recognizer.transcribe(samples: try fox())
    let wer = WordErrorRate.compute(reference: "The quick brown fox jumps over the lazy dog.", hypothesis: text)
    #expect(wer.rate < 0.2, "transcript: \(text)")
}

@Test(.enabled(if: integration))
func parakeetReturnsEmptyBelowFluidAudioMinimum() async throws {
    let recognizer = ParakeetSegmentRecognizer(modelRoot: modelRoot)
    try await recognizer.prepare()
    // 0.2 s is below FluidAudio's 0.3 s guard, which would otherwise throw invalidAudioData.
    let slice = Array(try fox().prefix(AudioChunk.sampleRate / 5))
    #expect(try await recognizer.transcribe(samples: slice) == "")
}

@Test(.enabled(if: integration))
func sileroFindsOneUtteranceInPaddedFixture() async throws {
    let silence = [Float](repeating: 0, count: 16_000)
    let samples = silence + (try fox()) + silence + silence
    let detector = SileroUtteranceDetector(modelRoot: modelRoot)
    try await detector.prepare()
    var boundaries: [UtteranceBoundary] = []
    for chunk in AudioChunk.split(samples) { boundaries += try await detector.process(chunk) }
    boundaries += await detector.flush()
    #expect(boundaries.count == 2, "boundaries: \(boundaries)")
    guard boundaries.count == 2,
          case .speechStart(let start) = boundaries[0],
          case .speechEnd(let end) = boundaries[1]
    else {
        Issue.record("expected [speechStart, speechEnd], got \(boundaries)")
        return
    }
    let foxEnd = 1.0 + Double(try fox().count) / Double(AudioChunk.sampleRate)
    #expect(start > 0.7 && start < 1.4, "start: \(start)")
    #expect(end > foxEnd - 0.3 && end < foxEnd + 1.0, "end: \(end), fox ends at \(foxEnd)")
}

/// Pass 1 that emits nothing, so only pass 2 (Parakeet) produces confirmed text.
private struct SilentStreamingRecognizer: StreamingRecognizer {
    func prepare() async throws {}
    func run(audio: AsyncStream<AudioChunk>, emit: @escaping @Sendable (RecognitionEvent) -> Void) async throws {
        for await _ in audio {}
    }
}

@Test(.enabled(if: integration))
func twoPassPipelineIsReusableAcrossSessions() async throws {
    let samples = [Float](repeating: 0, count: 16_000) + (try fox()) + [Float](repeating: 0, count: 24_000)
    let pipeline = TwoPassPipeline(
        pass1: SilentStreamingRecognizer(),
        detector: SileroUtteranceDetector(modelRoot: modelRoot),
        pass2: ParakeetSegmentRecognizer(modelRoot: modelRoot))
    try await pipeline.prepare()

    var starts: [TimeInterval] = []
    for run in 1...2 {
        let recorder = EventRecorder()
        try await pipeline.run(audio: .of(AudioChunk.split(samples))) { recorder.record($0) }
        let text = Transcript.final(from: recorder.events)
        let wer = WordErrorRate.compute(reference: "The quick brown fox jumps over the lazy dog.", hypothesis: text)
        #expect(wer.rate < 0.2, "run \(run) transcript: \(text)")
        let spans = recorder.events.compactMap { event -> TimeSpan? in
            guard case .confirmed(let text, let span) = event, !text.isEmpty else { return nil }
            return span
        }
        #expect(!spans.isEmpty, "run \(run) events: \(recorder.events)")
        if let first = spans.first { starts.append(first.start) }
    }
    if starts.count == 2 {
        #expect(abs(starts[0] - starts[1]) <= 0.3, "span starts: \(starts)")
    }
}

@Test(.enabled(if: integration))
func speechSpanCoversPaddedFixture() async throws {
    let speech = try fox()
    let samples = [Float](repeating: 0, count: 16_000) + speech + [Float](repeating: 0, count: 32_000)
    let span = try await SpeechOnsetDetector(modelRoot: modelRoot).speechSpan(samples)
    let foxEnd = 1.0 + Double(speech.count) / Double(AudioChunk.sampleRate)
    #expect(span != nil)
    if let span {
        #expect(abs(span.start - 1.0) <= 0.4, "start: \(span.start)")
        #expect(abs(span.end - foxEnd) <= 0.4, "end: \(span.end), fox ends at \(foxEnd)")
    }
}

@Test(.enabled(if: integration))
func speechSpanEndIgnoresShortTrailingSilence() async throws {
    // 0.6 s of trailing silence is below Silero's 0.75 s minimum, so an unpadded pass reports the file end.
    let speech = try fox()
    let samples = [Float](repeating: 0, count: 16_000) + speech + [Float](repeating: 0, count: 9_600)
    let span = try await SpeechOnsetDetector(modelRoot: modelRoot).speechSpan(samples)
    let foxEnd = 1.0 + Double(speech.count) / Double(AudioChunk.sampleRate)
    #expect(span.map { abs($0.end - foxEnd) <= 0.4 } == true, "span: \(String(describing: span)), fox ends at \(foxEnd)")
}

@Test(.enabled(if: integration))
func speechSpanIsNilForSilence() async throws {
    let samples = [Float](repeating: 0, count: 3 * 16_000)
    #expect(try await SpeechOnsetDetector(modelRoot: modelRoot).speechSpan(samples) == nil)
}
