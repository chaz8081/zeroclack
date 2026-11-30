import FluidAudioEngine
import Foundation
import Testing
import ZclackAudio
import ZclackCore
@testable import Zclack

private final class TestBundleToken {}

/// Loads the models the way the shipped app does: from its own read-only bundle, offline.
@Suite struct BundledModelsTests {
    @Test func parakeetIsBundled() {
        #expect(ModelLocation.parakeetIsBundled)
    }

    @Test func parakeetAndSileroLoadFromTheAppBundle() async throws {
        let parakeet = ParakeetSegmentRecognizer(modelRoot: ModelLocation.root)
        try await parakeet.prepare()
        let fox = try #require(Bundle(for: TestBundleToken.self).url(forResource: "fox", withExtension: "aiff"))
        let text = try await parakeet.transcribe(samples: try AudioFileLoader.loadPipelineSamples(url: fox))
        let wer = WordErrorRate.compute(reference: "The quick brown fox jumps over the lazy dog.", hypothesis: text)
        #expect(wer.rate < 0.2, "transcript: \(text)")

        let silero = SileroUtteranceDetector(modelRoot: ModelLocation.root)
        try await silero.prepare()
    }
}
