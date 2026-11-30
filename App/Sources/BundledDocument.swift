import Foundation

/// A markdown document copied into the app bundle at build time (see project.yml resources).
struct BundledDocument: Sendable {
    struct Missing: Error, CustomStringConvertible {
        let name: String
        var description: String { "\(name).md is missing from the app bundle." }
    }

    let name: String

    static let licenses = BundledDocument(name: "THIRD_PARTY_LICENSES")
    static let privacy = BundledDocument(name: "PRIVACY")

    func load(from bundle: Bundle = .main) throws -> String {
        guard let url = bundle.url(forResource: name, withExtension: "md") else {
            throw Missing(name: name)
        }
        return try String(contentsOf: url, encoding: .utf8)
    }
}
