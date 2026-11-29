import Foundation
import Testing
import ZclackAudio
import ZclackCore
@testable import AppleSpeechEngine

private let integration = ProcessInfo.processInfo.environment["ZCLACK_INTEGRATION"] == "1"

private func repoRoot(_ file: String = #filePath) -> URL {
    var url = URL(filePath: file)
    for _ in 0..<5 { url.deleteLastPathComponent() }
    return url
}

@Test(.enabled(if: integration), .timeLimit(.minutes(2)))
func transcribesSmokeFixture() async throws {
    let samples = try AudioFileLoader.loadPipelineSamples(url: repoRoot().appending(path: "Tests/fixtures/smoke/fox.aiff"))
    let recognizer = AppleStreamingRecognizer()
    try await recognizer.prepare()
    let recorder = EventRecorder()
    try await recognizer.run(audio: .of(AudioChunk.split(samples))) { recorder.record($0) }

    let text = Transcript.final(from: recorder.events)
    let wer = WordErrorRate.compute(reference: "The quick brown fox jumps over the lazy dog.", hypothesis: text)
    #expect(wer.rate < 0.2, "transcript: \(text)")
    let starts: [Double] = recorder.events.compactMap {
        if case .confirmed(_, let span) = $0 { span.start } else { nil }
    }
    #expect(zip(starts, starts.dropFirst()).allSatisfy { $0 <= $1 }, "confirmed span starts: \(starts)")
    #expect(recorder.events.contains { if case .hypothesis = $0 { true } else { false } })
}

@Test func reportsAssetStatusWithoutThrowing() async {
    let status = await AppleStreamingRecognizer().assetStatus()
    print("Apple speech asset status: \(status)")
}
