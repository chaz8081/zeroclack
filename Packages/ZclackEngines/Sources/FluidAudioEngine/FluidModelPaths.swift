import Foundation

public enum FluidEngineError: Error, Equatable {
    case notPrepared
}

/// Where FluidAudio's model files live under a model root. Paths only: this target never
/// downloads anything. The dev-only downloader lives in `FluidModelDownload`, which the app
/// does not link.
public enum FluidModelPaths {
    public static func parakeetDirectory(_ root: URL) -> URL {
        root.appending(path: "Models/parakeet-tdt-0.6b-v3")
    }

    public static func vadDirectory(_ root: URL) -> URL {
        root.appending(path: "Models/silero-vad")
    }
}
