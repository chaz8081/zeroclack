import CryptoKit
import Foundation

/// Why a model folder was not imported, or an imported copy is no longer trusted (ADR-016).
public enum ModelImportError: Error, Equatable, LocalizedError {
    case notAFolder(String)
    /// `contains`: a known model folder found inside, to point the user at it.
    case unknownModel(folder: String, known: [String], contains: String?)
    case fileSetMismatch(model: String, unknown: [String], missing: [String])
    case hashMismatch(model: String, files: [String])
    case symbolicLink(String)
    case unsupportedItem(String)
    case unreadable(String)
    case copyFailed(String)
    case storeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .notAFolder(let name):
            return "“\(name)” is not a folder. Choose the model's folder."
        case .unknownModel(let folder, let known, let contains):
            if let contains {
                return "“\(folder)” is not a model folder, but it contains \(contains). Choose that folder."
            }
            return "“\(folder)” is not a model zclack knows. zclack can import only "
                + Self.list(known, conjunction: "or") + ", checked against fingerprints shipped in the app."
        case .fileSetMismatch(let model, let unknown, let missing):
            var parts: [String] = []
            if !unknown.isEmpty {
                parts.append("\(Self.count(unknown.count, "unknown file")) (\(Self.sample(unknown)))")
            }
            if !missing.isEmpty {
                parts.append("\(Self.count(missing.count, "missing file")) (\(Self.sample(missing)))")
            }
            return "This folder doesn't match \(model): " + parts.joined(separator: " and ")
                + ". zclack copies only an exact, known set of files."
        case .hashMismatch(let model, let files):
            return "\(Self.count(files.count, "file")) of \(model) did not match the fingerprint shipped in the app ("
                + Self.sample(files) + "). The folder may be damaged or a different version."
        case .symbolicLink(let path):
            return "\(path) is a symbolic link. zclack copies only regular files."
        case .unsupportedItem(let path):
            return "\(path) is not a regular file or folder."
        case .unreadable(let message):
            return "zclack could not read the folder: \(message)"
        case .copyFailed(let message):
            return "Copying failed: \(message)"
        case .storeFailed(let message):
            return "zclack could not store the model: \(message)"
        }
    }

    private static func count(_ n: Int, _ noun: String) -> String {
        n == 1 ? "1 \(noun)" : "\(n) \(noun)s"
    }

    private static func sample(_ paths: [String]) -> String {
        paths.count <= 3 ? paths.joined(separator: ", ") : paths.prefix(3).joined(separator: ", ") + ", …"
    }

    private static func list(_ items: [String], conjunction: String) -> String {
        guard items.count > 1 else { return items.first ?? "" }
        return items.dropLast().joined(separator: ", ") + " \(conjunction) " + items.last!
    }
}

public struct ModelImportProgress: Sendable, Equatable {
    public enum Phase: Sendable, Equatable { case copying, verifying }
    public let phase: Phase
    public let done: Int
    public let total: Int
}

/// File listing and hashing for model folders.
enum ModelFiles {
    /// Finder writes these into any folder it shows; never copied, never counted.
    static let ignoredNames: Set<String> = [".DS_Store"]

    /// Regular files under `folder`, as sorted relative paths. Throws for symbolic links and
    /// anything that is neither a file nor a folder.
    static func list(_ folder: URL) throws(ModelImportError) -> [String] {
        var files: [String] = []
        try walk(folder, prefix: "", into: &files)
        return files.sorted()
    }

    private static func walk(_ folder: URL, prefix: String, into files: inout [String]) throws(ModelImportError) {
        let fm = FileManager.default
        let names: [String]
        do {
            names = try fm.contentsOfDirectory(atPath: folder.path)
        } catch {
            throw .unreadable(error.localizedDescription)
        }
        for name in names.sorted() {
            let child = folder.appending(path: name)
            let relative = prefix.isEmpty ? name : "\(prefix)/\(name)"
            let type: FileAttributeType?
            do {
                // attributesOfItem does not follow a symbolic link: it reports the link itself.
                type = try fm.attributesOfItem(atPath: child.path)[.type] as? FileAttributeType
            } catch {
                throw .unreadable(error.localizedDescription)
            }
            switch type {
            case .typeDirectory?: try walk(child, prefix: relative, into: &files)
            case .typeRegular? where ignoredNames.contains(name): continue
            case .typeRegular?: files.append(relative)
            case .typeSymbolicLink?: throw .symbolicLink(relative)
            default: throw .unsupportedItem(relative)
            }
        }
    }

    static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Exactly the model's files: no unknown file, none missing.
    static func checkFileSet(_ actual: [String], of model: ModelManifest.Model) throws(ModelImportError) {
        let expected = Set(model.files.map(\.path))
        let present = Set(actual)
        let unknown = present.subtracting(expected).sorted()
        let missing = expected.subtracting(present).sorted()
        guard unknown.isEmpty, missing.isEmpty else {
            throw .fileSetMismatch(model: model.displayName, unknown: unknown, missing: missing)
        }
    }

    /// The full check: the exact file set, then every file's SHA-256.
    static func verify(_ folder: URL, as model: ModelManifest.Model,
                       progress: ((ModelImportProgress) -> Void)?) throws(ModelImportError) {
        try checkFileSet(list(folder), of: model)
        var mismatched: [String] = []
        for (index, file) in model.files.enumerated() {
            progress?(ModelImportProgress(phase: .verifying, done: index, total: model.files.count))
            let actual: String
            do {
                actual = try sha256(of: folder.appending(path: file.path))
            } catch {
                throw .unreadable(error.localizedDescription)
            }
            if actual != file.sha256 { mismatched.append(file.path) }
        }
        progress?(ModelImportProgress(phase: .verifying, done: model.files.count, total: model.files.count))
        guard mismatched.isEmpty else { throw .hashMismatch(model: model.displayName, files: mismatched) }
    }
}

/// Imported model copies in the app's own container (spec §3.6, ADR-016).
///
/// Layout under `root` (Application Support in the sandbox container):
/// - `Models/<id>/…`: the verified copy, laid out like `Contents/Resources/Models/<id>` in the
///   app bundle, so FluidAudio loads it with `root` as its model root.
/// - `ModelImports/<id>.json`: the import record (manifest version, each file's size and
///   modification date).
/// - `ModelImports/.tmp-*`, `.old-*`: work folders of an import in progress; removed at the
///   start of the next import if one was interrupted.
///
/// An import copies the chosen folder's model files into a work folder, verifies the copy (not
/// the source, which could change while it is read) file by file against the manifest, then
/// renames it into place. A refused or failed import leaves nothing behind and keeps an older
/// good copy. The source folder is only read.
public struct ModelStore: Sendable {
    public enum State: Equatable, Sendable {
        case absent
        /// Sizes and dates match the record of a full check against this manifest.
        case verified(checkedAt: Date)
        /// Present, but needs the full check before it can be used (changed files, no record,
        /// or a different manifest).
        case changed
    }

    public let root: URL
    public let manifest: ModelManifest

    public init(root: URL, manifest: ModelManifest) {
        self.root = root
        self.manifest = manifest
    }

    public var recordsFolder: URL { root.appending(path: "ModelImports") }

    public func folder(for model: ModelManifest.Model) -> URL {
        root.appending(path: model.folder)
    }

    private func recordURL(_ model: ModelManifest.Model) -> URL {
        recordsFolder.appending(path: "\(model.id).json")
    }

    // MARK: Import

    /// Copies, verifies and stores the model in `source`, replacing an earlier copy. Runs
    /// synchronously; call it off the main thread. `progress` is called on the calling thread.
    @discardableResult
    public func importModel(from source: URL,
                            progress: ((ModelImportProgress) -> Void)? = nil) throws(ModelImportError) -> ModelManifest.Model {
        removeLeftovers()
        let source = source.resolvingSymlinksInPath()
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: source.path, isDirectory: &isFolder), isFolder.boolValue else {
            throw .notAFolder(source.lastPathComponent)
        }
        let files = try ModelFiles.list(source)
        let model = try identify(source, files: files)
        try ModelFiles.checkFileSet(files, of: model) // refuse before copying hundreds of MB

        let fm = FileManager.default
        let work = recordsFolder.appending(path: ".tmp-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: work) }
        do {
            try fm.createDirectory(at: work, withIntermediateDirectories: true)
        } catch {
            throw .storeFailed(error.localizedDescription)
        }
        for (index, file) in model.files.enumerated() {
            progress?(ModelImportProgress(phase: .copying, done: index, total: model.files.count))
            let destination = work.appending(path: file.path)
            do {
                try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.copyItem(at: source.appending(path: file.path), to: destination)
                try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: destination.path)
            } catch {
                throw .copyFailed(error.localizedDescription)
            }
        }
        try ModelFiles.verify(work, as: model, progress: progress)
        try install(work, as: model)
        return model
    }

    /// Moves a verified work folder into place, keeping the old copy until the move succeeded.
    private func install(_ work: URL, as model: ModelManifest.Model) throws(ModelImportError) {
        let fm = FileManager.default
        let destination = folder(for: model)
        let old = recordsFolder.appending(path: ".old-\(UUID().uuidString)")
        do {
            try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Without a record, a crash below leaves a copy that is fully checked before use.
            try? fm.removeItem(at: recordURL(model))
            let hadOld = fm.fileExists(atPath: destination.path)
            if hadOld { try fm.moveItem(at: destination, to: old) }
            do {
                try fm.moveItem(at: work, to: destination)
            } catch {
                if hadOld { try? fm.moveItem(at: old, to: destination) }
                throw error
            }
            try? fm.removeItem(at: old)
            try writeRecord(for: model)
        } catch let error as ModelImportError {
            throw error
        } catch {
            throw .storeFailed(error.localizedDescription)
        }
    }

    /// The listed model this folder holds: by folder name, else by an exact file set (a
    /// renamed folder).
    private func identify(_ source: URL, files: [String]) throws(ModelImportError) -> ModelManifest.Model {
        let name = source.lastPathComponent
        if let model = manifest.model(id: name) { return model }
        if let model = manifest.models.first(where: { Set($0.files.map(\.path)) == Set(files) }) { return model }
        let fm = FileManager.default
        let hint = manifest.models.lazy.flatMap { [$0.folder, $0.id] }.first { path in
            var isFolder: ObjCBool = false
            return fm.fileExists(atPath: source.appending(path: path).path, isDirectory: &isFolder) && isFolder.boolValue
        }
        throw .unknownModel(folder: name, known: manifest.models.map(\.displayName), contains: hint)
    }

    /// Deletes work folders an interrupted import left behind.
    public func removeLeftovers() {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: recordsFolder.path) else { return }
        for name in names where name.hasPrefix(".tmp-") || name.hasPrefix(".old-") {
            try? fm.removeItem(at: recordsFolder.appending(path: name))
        }
    }

    public func remove(_ model: ModelManifest.Model) throws(ModelImportError) {
        let fm = FileManager.default
        do {
            try? fm.removeItem(at: recordURL(model))
            if fm.fileExists(atPath: folder(for: model).path) { try fm.removeItem(at: folder(for: model)) }
        } catch {
            throw .storeFailed(error.localizedDescription)
        }
    }

    // MARK: Re-verification

    /// Cheap check for launch: the file list, sizes and modification dates against the record
    /// of the last full check, made with this manifest. Reads no file contents.
    public func quickState(of model: ModelManifest.Model) -> State {
        guard FileManager.default.fileExists(atPath: folder(for: model).path) else { return .absent }
        guard let data = try? Data(contentsOf: recordURL(model)),
              let record = try? JSONDecoder().decode(Record.self, from: data),
              record.manifestVersion == manifest.version, record.modelID == model.id,
              let files = try? ModelFiles.list(folder(for: model)),
              files == model.files.map(\.path).sorted(), Set(record.files.keys) == Set(files),
              let stamps = try? stamps(for: model),
              stamps == record.files
        else { return .changed }
        return .verified(checkedAt: record.checkedAt)
    }

    /// The full check (every file's SHA-256), then a fresh record. Throws if the copy no longer
    /// matches; it is not used until a check passes.
    @discardableResult
    public func reverify(_ model: ModelManifest.Model,
                         progress: ((ModelImportProgress) -> Void)? = nil) throws(ModelImportError) -> Date {
        try? FileManager.default.removeItem(at: recordURL(model))
        try ModelFiles.verify(folder(for: model), as: model, progress: progress)
        do {
            return try writeRecord(for: model)
        } catch {
            throw .storeFailed(error.localizedDescription)
        }
    }

    private struct Record: Codable {
        var manifestVersion: String
        var modelID: String
        var checkedAt: Date
        var files: [String: Stamp]
    }

    private struct Stamp: Codable, Equatable {
        var size: UInt64
        var modified: Double
    }

    private func stamps(for model: ModelManifest.Model) throws -> [String: Stamp] {
        var stamps: [String: Stamp] = [:]
        for file in model.files {
            let attributes = try FileManager.default.attributesOfItem(atPath: folder(for: model).appending(path: file.path).path)
            guard let size = (attributes[.size] as? NSNumber)?.uint64Value,
                  let modified = attributes[.modificationDate] as? Date
            else { throw CocoaError(.fileReadUnknown) }
            stamps[file.path] = Stamp(size: size, modified: modified.timeIntervalSince1970)
        }
        return stamps
    }

    @discardableResult
    private func writeRecord(for model: ModelManifest.Model) throws -> Date {
        let now = Date()
        let record = Record(manifestVersion: manifest.version, modelID: model.id, checkedAt: now,
                            files: try stamps(for: model))
        try FileManager.default.createDirectory(at: recordsFolder, withIntermediateDirectories: true)
        try JSONEncoder().encode(record).write(to: recordURL(model), options: .atomic)
        return now
    }
}
