import Foundation

/// Where a model's files come from: the app bundle, or a verified copy the user imported.
public enum ModelSource: String, Sendable, Codable, CaseIterable {
    case bundled
    case imported
}

/// One model from one source, as chosen in Settings › Dictation.
public struct ModelChoice: Hashable, Sendable {
    public let id: String
    public let source: ModelSource

    public init(id: String, source: ModelSource) {
        self.id = id
        self.source = source
    }

    /// "imported:parakeet-tdt-0.6b-v3", for UserDefaults.
    public var storedValue: String { "\(source.rawValue):\(id)" }

    public init?(storedValue: String) {
        guard let colon = storedValue.firstIndex(of: ":"),
              let source = ModelSource(rawValue: String(storedValue[..<colon]))
        else { return nil }
        let id = String(storedValue[storedValue.index(after: colon)...])
        guard !id.isEmpty else { return nil }
        self.init(id: id, source: source)
    }
}

/// Which model each role uses (ADR-016).
public enum ModelSelection {
    /// The user's choice if it is available (bundled, or imported and verified), else the
    /// first bundled model for the role, else the first verified imported one, else nil.
    public static func active(for role: ModelManifest.Role, in manifest: ModelManifest,
                              bundled: Set<String>, imported: Set<String>,
                              preferred: ModelChoice?) -> ModelChoice? {
        let models = manifest.models(for: role)
        func isAvailable(_ choice: ModelChoice) -> Bool {
            models.contains { $0.id == choice.id }
                && (choice.source == .bundled ? bundled : imported).contains(choice.id)
        }
        if let preferred, isAvailable(preferred) { return preferred }
        if let model = models.first(where: { bundled.contains($0.id) }) {
            return ModelChoice(id: model.id, source: .bundled)
        }
        if let model = models.first(where: { imported.contains($0.id) }) {
            return ModelChoice(id: model.id, source: .imported)
        }
        return nil
    }
}
