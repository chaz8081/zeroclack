import FluidAudio
import FluidAudioEngine
import Foundation

/// DEV ONLY. Downloads models from Hugging Face for the spike harness and other developer tools.
/// This target must never be linked into the app: the app bundles or imports models (ADR-004)
/// and `Tools/ci/check-privacy.sh` fails if `FluidModelDownload` appears in its link inputs.
public enum FluidModelFetcher {
    public static func fetchAll(to root: URL) async throws {
        ModelHub.offlineMode = false
        defer { ModelHub.offlineMode = true }
        _ = try await AsrModels.download(to: FluidModelPaths.parakeetDirectory(root), version: .v3)
        _ = try await VadManager(config: .default, modelDirectory: root)
    }
}
