import FluidAudio
import Foundation

/// Offline Silero pass used by the harness as the reference "speech onset" for every pipeline.
public actor SpeechOnsetDetector {
    private let modelRoot: URL
    private var manager: VadManager?

    public init(modelRoot: URL) {
        self.modelRoot = modelRoot
    }

    public func firstOnset(_ samples: [Float]) async throws -> TimeInterval {
        if manager == nil {
            ModelHub.offlineMode = true
            manager = try await VadManager(config: .default, modelDirectory: modelRoot)
        }
        var config = VadSegmentationConfig.default
        config.speechPadding = 0
        let segments = try await manager!.segmentSpeech(samples, config: config)
        return segments.first?.startTime ?? 0
    }
}
