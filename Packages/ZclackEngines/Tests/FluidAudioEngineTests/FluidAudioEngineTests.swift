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
    #expect(FluidModelFetcher.parakeetDirectory(root).path == "/tmp/m/Models/parakeet-tdt-0.6b-v3-coreml")
    #expect(FluidModelFetcher.vadDirectory(root).path == "/tmp/m/Models/silero-vad-coreml")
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
func sileroFindsOneUtteranceInPaddedFixture() async throws {
    let silence = [Float](repeating: 0, count: 16_000)
    let samples = silence + (try fox()) + silence + silence
    let detector = SileroUtteranceDetector(modelRoot: modelRoot)
    try await detector.prepare()
    var boundaries: [UtteranceBoundary] = []
    for chunk in AudioChunk.split(samples) { boundaries += try await detector.process(chunk) }
    boundaries += await detector.flush()
    #expect(boundaries.count == 2, "boundaries: \(boundaries)")
    if case .speechStart(let start) = boundaries.first { #expect(start > 0.7 && start < 1.4) }
}

@Test(.enabled(if: integration))
func onsetDetectorFindsSpeechAfterSilence() async throws {
    let samples = [Float](repeating: 0, count: 16_000) + (try fox())
    let onset = try await SpeechOnsetDetector(modelRoot: modelRoot).firstOnset(samples)
    #expect(onset > 0.8 && onset < 1.4, "onset: \(onset)")
}
