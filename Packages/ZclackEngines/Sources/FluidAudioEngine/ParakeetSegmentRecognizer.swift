import FluidAudio
import Foundation
import ZclackCore

/// Pass 2: Parakeet TDT 0.6B v3 (CC-BY-4.0, ADR-005) via FluidAudio. Offline only.
public actor ParakeetSegmentRecognizer: SegmentRecognizer {
    private let modelRoot: URL
    private var manager: AsrManager?

    public init(modelRoot: URL) {
        self.modelRoot = modelRoot
    }

    public func prepare() async throws {
        ModelHub.offlineMode = true
        let models = try await AsrModels.load(from: FluidModelFetcher.parakeetDirectory(modelRoot), version: .v3)
        let manager = AsrManager(config: .default)
        try await manager.loadModels(models)
        self.manager = manager
    }

    public func transcribe(samples: [Float]) async throws -> String {
        guard let manager else { throw FluidEngineError.notPrepared }
        guard samples.count >= AudioChunk.sampleRate / 10 else { return "" }
        var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        let result = try await manager.transcribe(samples, decoderState: &state)
        return result.text
    }
}
