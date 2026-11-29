import Foundation
import Testing
import ZclackAudio
import ZclackCore
@testable import WhisperKitEngine

private let env = ProcessInfo.processInfo.environment
private let integration = env["ZCLACK_INTEGRATION"] == "1" && env["ZCLACK_WHISPER_MODEL"] != nil

private func repoRoot(_ file: String = #filePath) -> URL {
    var url = URL(filePath: file)
    for _ in 0..<5 { url.deleteLastPathComponent() }
    return url
}

@Test func runWithoutPrepareThrows() async {
    let recognizer = WhisperLocalAgreementRecognizer(modelFolder: URL(filePath: "/nonexistent"), tokenizerFolder: nil)
    await #expect(throws: WhisperEngineError.notPrepared) {
        try await recognizer.run(audio: .of([])) { _ in }
    }
}

@Test(.enabled(if: integration))
func whisperTranscribesSmokeFixture() async throws {
    let samples = try AudioFileLoader.loadPipelineSamples(url: repoRoot().appending(path: "Tests/fixtures/smoke/fox.aiff"))
    let recognizer = WhisperLocalAgreementRecognizer(
        modelFolder: URL(filePath: env["ZCLACK_WHISPER_MODEL"]!),
        tokenizerFolder: env["ZCLACK_WHISPER_TOKENIZERS"].map { URL(filePath: $0) })
    try await recognizer.prepare()
    let recorder = EventRecorder()
    try await recognizer.run(audio: .of(AudioChunk.split(samples))) { recorder.record($0) }
    let text = Transcript.final(from: recorder.events)
    let wer = WordErrorRate.compute(reference: "The quick brown fox jumps over the lazy dog.", hypothesis: text)
    #expect(wer.rate < 0.2, "transcript: \(text)")
}
