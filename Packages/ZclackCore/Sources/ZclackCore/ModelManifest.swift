import CryptoKit
import Foundation

/// The models zclack may import (spec §3.6, ADR-016). Built from two files that ship in the app:
/// `models.sha256` (the same file as `Tools/models/models.sha256`: one `shasum -a 256` line per
/// model file) and `models.json` (each model's identity: id, display name, role, license). Every
/// checksum line must belong to exactly one listed model, as `Models/<id>/<path>`, and every
/// listed model needs at least one file. Adding a model is a change to both files, plus a row in
/// THIRD_PARTY_LICENSES.md and the owner's approval (ADR-016); `check-licenses.sh` enforces the row.
public struct ModelManifest: Sendable, Equatable {
    /// What the model does in the pipeline; each role has one active model at a time.
    public enum Role: String, Sendable, Codable, CaseIterable {
        /// Pass-2 speech recognition (Parakeet).
        case speech
        /// Utterance detection (Silero VAD).
        case voiceActivity
    }

    public struct File: Sendable, Equatable {
        /// Relative to the model's folder, with "/" separators.
        public let path: String
        /// Lowercase hex.
        public let sha256: String

        public init(path: String, sha256: String) {
            self.path = path
            self.sha256 = sha256
        }
    }

    public struct Model: Sendable, Equatable, Identifiable {
        /// The model's folder name under `Models/`, as in the app bundle.
        public let id: String
        public let displayName: String
        public let role: Role
        /// SPDX-style license name, as in THIRD_PARTY_LICENSES.md.
        public let license: String
        /// Sorted by path.
        public let files: [File]

        /// The folder, relative to a model root, that FluidAudio loads.
        public var folder: String { "Models/\(id)" }
    }

    public static let checksumsResource = "models.sha256"
    public static let identitiesResource = "models.json"

    /// In `models.json` order.
    public let models: [Model]
    /// SHA-256 of both files: changes whenever either changes. Recorded with each import, so an
    /// app update with a different manifest re-checks imported copies.
    public let version: String

    public init(checksums: String, identities: Data) throws(ModelManifestError) {
        let listed = try Self.parseIdentities(identities)
        var filesByModel: [String: [File]] = [:]
        var seen = Set<String>()
        let ids = Set(listed.map(\.id))
        // "\r\n" is one Character in Swift, so it is a separator of its own.
        let lines = checksums.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r\n" }
        for (index, rawLine) in lines.enumerated() {
            var line = Substring(rawLine)
            if line.hasSuffix("\r") { line = line.dropLast() }
            if line.allSatisfy(\.isWhitespace) { continue }
            guard let (hash, path) = Self.parseLine(line) else { throw .malformedLine(index + 1) }
            let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard !path.hasPrefix("/"), !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }),
                  !(parts.first == "Models" && parts.count < 3)
            else { throw .badPath(path) }
            guard parts.count >= 3, parts[0] == "Models", ids.contains(parts[1]) else { throw .notInAnyModel(path) }
            guard seen.insert(path).inserted else { throw .duplicatePath(path) }
            filesByModel[parts[1], default: []].append(
                File(path: parts.dropFirst(2).joined(separator: "/"), sha256: hash.lowercased()))
        }
        var models: [Model] = []
        for identity in listed {
            guard let files = filesByModel[identity.id], !files.isEmpty else { throw .noFiles(identity.id) }
            models.append(Model(id: identity.id, displayName: identity.displayName, role: identity.role,
                                license: identity.license, files: files.sorted { $0.path < $1.path }))
        }
        self.models = models
        var hasher = SHA256()
        hasher.update(data: Data(checksums.utf8))
        hasher.update(data: Data([0]))
        hasher.update(data: identities)
        version = hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public func model(id: String) -> Model? {
        models.first { $0.id == id }
    }

    public func models(for role: Role) -> [Model] {
        models.filter { $0.role == role }
    }

    /// `<64 hex>` + two spaces (text mode) or a space and `*` (binary mode) + path.
    private static func parseLine(_ line: Substring) -> (String, String)? {
        let chars = Array(line)
        guard chars.count > 66, chars[64] == " ", chars[65] == " " || chars[65] == "*" else { return nil }
        let hash = String(chars[0..<64])
        guard hash.allSatisfy(\.isHexDigit) else { return nil }
        return (hash, String(chars[66...]))
    }

    private struct Identity: Decodable {
        let id: String
        let displayName: String
        let role: Role
        let license: String
    }

    private struct Identities: Decodable {
        let models: [Identity]
    }

    private static func parseIdentities(_ data: Data) throws(ModelManifestError) -> [Identity] {
        let decoded: Identities
        do {
            decoded = try JSONDecoder().decode(Identities.self, from: data)
        } catch {
            throw .badIdentities("cannot read models.json: \(error)")
        }
        guard !decoded.models.isEmpty else { throw .badIdentities("no models") }
        var ids = Set<String>()
        for model in decoded.models {
            guard isValidID(model.id) else { throw .badIdentities("invalid model id \"\(model.id)\"") }
            guard ids.insert(model.id).inserted else { throw .duplicateModel(model.id) }
            guard !model.displayName.allSatisfy(\.isWhitespace) else {
                throw .badIdentities("\(model.id) has no display name")
            }
            guard !model.license.allSatisfy(\.isWhitespace) else { throw .badIdentities("\(model.id) has no license") }
        }
        return decoded.models
    }

    private static func isValidID(_ id: String) -> Bool {
        guard let first = id.unicodeScalars.first, CharacterSet.alphanumerics.contains(first), id.isASCII else {
            return false
        }
        return id.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || "._-".unicodeScalars.contains($0) }
    }
}

public enum ModelManifestError: Error, Equatable, CustomStringConvertible {
    /// 1-based line number in models.sha256.
    case malformedLine(Int)
    case badPath(String)
    case notInAnyModel(String)
    case duplicatePath(String)
    case noFiles(String)
    case duplicateModel(String)
    case badIdentities(String)

    public var description: String {
        switch self {
        case .malformedLine(let line): "models.sha256 line \(line) is not \"<sha256>  <path>\""
        case .badPath(let path): "models.sha256 has an unsafe path: \(path)"
        case .notInAnyModel(let path): "models.sha256 lists \(path), which belongs to no model in models.json"
        case .duplicatePath(let path): "models.sha256 lists \(path) twice"
        case .noFiles(let id): "models.json lists \(id), but models.sha256 has no files for it"
        case .duplicateModel(let id): "models.json lists \(id) twice"
        case .badIdentities(let reason): "models.json: \(reason)"
        }
    }
}

extension String {
    fileprivate var isASCII: Bool { unicodeScalars.allSatisfy(\.isASCII) }
}
