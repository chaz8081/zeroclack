import FluidAudio
import Foundation

public enum FluidEngineError: Error, Equatable {
    case notPrepared
}

/// DEV ONLY. Downloads models from Hugging Face for the spike harness.
/// The shipping app never calls this; it bundles or imports models (ADR-004).
public enum FluidModelFetcher {
    public static func parakeetDirectory(_ root: URL) -> URL {
        root.appending(path: "Models/parakeet-tdt-0.6b-v3")
    }

    public static func vadDirectory(_ root: URL) -> URL {
        root.appending(path: "Models/silero-vad")
    }

    public static func fetchAll(to root: URL) async throws {
        ModelHub.offlineMode = false
        defer { ModelHub.offlineMode = true }
        _ = try await AsrModels.download(to: parakeetDirectory(root), version: .v3)
        _ = try await VadManager(config: .default, modelDirectory: root)
    }
}
