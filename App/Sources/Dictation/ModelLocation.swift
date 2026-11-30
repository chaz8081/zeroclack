import FluidAudioEngine
import Foundation

/// The app's bundled models live in Contents/Resources/Models (staged by Tools/models).
enum ModelLocation {
    /// The FluidAudio model root: it contains Models/parakeet-tdt-0.6b-v3 and Models/silero-vad.
    static var root: URL { Bundle.main.resourceURL! }

    static var parakeetIsBundled: Bool {
        FileManager.default.fileExists(atPath: FluidModelPaths.parakeetDirectory(root).path)
    }
}
