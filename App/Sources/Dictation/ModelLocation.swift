import FluidAudioEngine
import Foundation
import ZclackCore

/// The app's bundled models live in Contents/Resources/Models (staged by Tools/models).
/// Imported copies live in the container's Application Support/Models (ADR-016).
enum ModelLocation {
    /// The FluidAudio model root: it contains Models/parakeet-tdt-0.6b-v3 and Models/silero-vad.
    static var root: URL { Bundle.main.resourceURL! }

    /// The model root for imported copies: Application Support, which the App Sandbox maps into
    /// zclack's own container (~/Library/Containers/dev.zclack.app/Data/Library/Application Support).
    static var importRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    static var parakeetIsBundled: Bool {
        FileManager.default.fileExists(atPath: FluidModelPaths.parakeetDirectory(root).path)
    }

    /// The import manifest shipped in Contents/Resources: models.sha256 (the same file as
    /// Tools/models/models.sha256) and models.json.
    static func bundledManifest(in bundle: Bundle = .main) -> Result<ModelManifest, ManifestUnavailable> {
        guard let checksumsURL = bundle.url(forResource: "models", withExtension: "sha256"),
              let identitiesURL = bundle.url(forResource: "models", withExtension: "json")
        else { return .failure(ManifestUnavailable(reason: "The model list is missing from the app.")) }
        do {
            let checksums = try String(contentsOf: checksumsURL, encoding: .utf8)
            let identities = try Data(contentsOf: identitiesURL)
            return .success(try ModelManifest(checksums: checksums, identities: identities))
        } catch let error as ModelManifestError {
            return .failure(ManifestUnavailable(reason: "The model list in the app is damaged (\(error))."))
        } catch {
            return .failure(ManifestUnavailable(reason: "The model list could not be read (\(error.localizedDescription))."))
        }
    }

    struct ManifestUnavailable: Error, Equatable {
        let reason: String
    }
}
