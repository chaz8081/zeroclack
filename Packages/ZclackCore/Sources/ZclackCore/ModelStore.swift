import CryptoKit
import Darwin
import Foundation

/// Why a model folder was not imported, or an imported copy is no longer trusted (ADR-016).
public enum ModelImportError: Error, Equatable, LocalizedError {
    case notAFolder(String)
    /// `contains`: a known model folder found inside, to point the user at it.
    case unknownModel(folder: String, known: [String], contains: String?)
    /// The folder looked like `model` but is deeper or holds more items than any model does;
    /// refused before it is listed in full (a home folder picked by mistake is never crawled).
    case unexpectedLayout(folder: String, model: String)
    case fileSetMismatch(model: String, unknown: [String], missing: [String])
    case hashMismatch(model: String, files: [String])
    /// A file's size, dates or identity changed while it was being checked.
    case changedDuringCheck(String)
    case symbolicLink(String)
    case unsupportedItem(String)
    case unreadable(String)
    case copyFailed(String)
    case storeFailed(String)
    case removeFailed(String)
    /// The verified copy is installed, but its check record could not be written: it is fully
    /// checked again at the next launch.
    case recordNotSaved(modelID: String, message: String)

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
        case .unexpectedLayout(let folder, let model):
            return "“\(folder)” holds more files or deeper folders than \(model) has, so it isn't a copy of "
                + "that model. Choose the model's own folder."
        case .fileSetMismatch(let model, let unknown, let missing):
            var parts: [String] = []
            if !unknown.isEmpty {
                parts.append("This folder has \(Self.count(unknown.count, "file")) that \(unknown.count == 1 ? "is" : "are") "
                    + "not part of \(model) (\(Self.sample(unknown))). Remove the extra files and import again.")
            }
            if !missing.isEmpty {
                parts.append("\(Self.count(missing.count, "file")) of \(model) \(missing.count == 1 ? "is" : "are") "
                    + "missing (\(Self.sample(missing))). Use a complete copy.")
            }
            return parts.joined(separator: " ")
        case .hashMismatch(let model, let files):
            return "\(Self.count(files.count, "file")) of \(model) did not match the fingerprint shipped in the app ("
                + Self.sample(files) + "). The folder may be damaged or a different version."
        case .changedDuringCheck(let path):
            return "\(path) changed while zclack was checking it. Try again when nothing is writing to the folder."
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
        case .removeFailed(let message):
            return "zclack could not delete the imported copy: \(message)"
        case .recordNotSaved(_, let message):
            return "The copy was checked and installed, but zclack could not save the record of that check "
                + "(\(message)), so it checks the files again at the next launch."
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

/// Size, modification and status-change times, and file identity, from `lstat`. Any edit,
/// replacement, permission or extended-attribute change alters at least one of them.
struct FileStamp: Codable, Equatable, Sendable {
    var size: Int64
    var modifiedNanoseconds: Int64
    /// ctime: changes on any write, chmod or xattr change; can't be set back by a user process.
    var statusChangedNanoseconds: Int64
    var inode: UInt64

    init(_ url: URL) throws(ModelImportError) {
        var info = stat()
        guard lstat(url.path, &info) == 0 else {
            throw .unreadable(String(cString: strerror(errno)))
        }
        size = Int64(info.st_size)
        modifiedNanoseconds = Int64(info.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(info.st_mtimespec.tv_nsec)
        statusChangedNanoseconds = Int64(info.st_ctimespec.tv_sec) * 1_000_000_000 + Int64(info.st_ctimespec.tv_nsec)
        inode = UInt64(info.st_ino)
    }
}

/// File listing and hashing for model folders.
enum ModelFiles {
    /// Bounds for walking a folder (ADR-016), derived from the manifest: at most `maxDepth` path
    /// components deep (the deepest model path, plus one) and at most `maxEntries` items (twice
    /// the files and folders of the largest model; folders are those its paths imply).
    struct Limits: Equatable {
        var maxDepth: Int
        var maxEntries: Int

        init(maxDepth: Int, maxEntries: Int) {
            self.maxDepth = maxDepth
            self.maxEntries = maxEntries
        }

        init(for manifest: ModelManifest) {
            var depth = 0, entries = 0
            for model in manifest.models {
                var folders = Set<String>()
                for file in model.files {
                    let parts = file.path.split(separator: "/")
                    depth = max(depth, parts.count)
                    for end in parts.indices.dropLast() { folders.insert(parts[...end].joined(separator: "/")) }
                }
                entries = max(entries, model.files.count + folders.count)
            }
            self.init(maxDepth: depth + 1, maxEntries: 2 * entries)
        }
    }

    enum ListError: Error, Equatable {
        case tooDeep, tooMany
        case item(ModelImportError)
    }

    /// Finder metadata: `.DS_Store` and AppleDouble `._*` files. Never copied, never counted.
    static func isIgnored(_ name: String) -> Bool {
        name == ".DS_Store" || name.hasPrefix("._")
    }

    /// Names in `folder` itself (one directory read), without Finder metadata.
    static func topLevel(_ folder: URL) throws(ModelImportError) -> Set<String> {
        do {
            return Set(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { !isIgnored($0) })
        } catch {
            throw .unreadable(error.localizedDescription)
        }
    }

    /// Regular files under `folder`, as sorted relative paths, within `limits`: a folder that
    /// would go deeper or hold more items stops the walk at once (`visited` counts the items
    /// looked at, for tests). Throws for symbolic links and anything that is neither a file nor
    /// a folder.
    static func list(_ folder: URL, limits: Limits, visited: inout Int) throws(ListError) -> [String] {
        var files: [String] = []
        try walk(folder, prefix: "", depth: 0, limits: limits, visited: &visited, into: &files)
        return files.sorted()
    }

    /// `list` for a folder already identified as `model`: the bounds become a plain refusal.
    static func list(_ folder: URL, as model: ModelManifest.Model, limits: Limits) throws(ModelImportError) -> [String] {
        var visited = 0
        do {
            return try list(folder, limits: limits, visited: &visited)
        } catch .item(let error) {
            throw error
        } catch {
            throw .unexpectedLayout(folder: folder.lastPathComponent, model: model.displayName)
        }
    }

    private static func walk(_ folder: URL, prefix: String, depth: Int, limits: Limits,
                             visited: inout Int, into files: inout [String]) throws(ListError) {
        // Its items would be depth + 1 components deep.
        guard depth < limits.maxDepth else { throw .tooDeep }
        let fm = FileManager.default
        let names: [String]
        do {
            names = try fm.contentsOfDirectory(atPath: folder.path)
        } catch {
            throw .item(.unreadable(error.localizedDescription))
        }
        for name in names.sorted() where !isIgnored(name) {
            visited += 1
            guard visited <= limits.maxEntries else { throw .tooMany }
            let child = folder.appending(path: name)
            let relative = prefix.isEmpty ? name : "\(prefix)/\(name)"
            let type: FileAttributeType?
            do {
                // attributesOfItem does not follow a symbolic link: it reports the link itself.
                type = try fm.attributesOfItem(atPath: child.path)[.type] as? FileAttributeType
            } catch {
                throw .item(.unreadable(error.localizedDescription))
            }
            switch type {
            case .typeDirectory?:
                try walk(child, prefix: relative, depth: depth + 1, limits: limits, visited: &visited, into: &files)
            case .typeRegular?: files.append(relative)
            case .typeSymbolicLink?: throw .item(.symbolicLink(relative))
            default: throw .item(.unsupportedItem(relative))
            }
        }
    }

    /// Streams the file in 1 MiB chunks. Each chunk is read inside its own autorelease pool, so
    /// memory stays at about one chunk however large the file is (ModelFilesMemoryTests).
    static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while try autoreleasepool(invoking: { () throws -> Bool in
            guard let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty else { return false }
            hasher.update(data: chunk)
            return true
        }) {}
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

    /// The full check: the exact file set, then every file's SHA-256. Returns each file's stamp,
    /// taken before it was hashed and confirmed unchanged after, for the import record.
    static func verify(_ folder: URL, as model: ModelManifest.Model, limits: Limits,
                       progress: ((ModelImportProgress) -> Void)?) throws(ModelImportError) -> [String: FileStamp] {
        try checkFileSet(list(folder, as: model, limits: limits), of: model)
        var mismatched: [String] = []
        var stamps: [String: FileStamp] = [:]
        for (index, file) in model.files.enumerated() {
            progress?(ModelImportProgress(phase: .verifying, done: index, total: model.files.count))
            let url = folder.appending(path: file.path)
            let before = try FileStamp(url)
            let actual: String
            do {
                actual = try sha256(of: url)
            } catch {
                throw .unreadable(error.localizedDescription)
            }
            guard try FileStamp(url) == before else { throw .changedDuringCheck(file.path) }
            if actual != file.sha256 { mismatched.append(file.path) }
            stamps[file.path] = before
        }
        progress?(ModelImportProgress(phase: .verifying, done: model.files.count, total: model.files.count))
        guard mismatched.isEmpty else { throw .hashMismatch(model: model.displayName, files: mismatched) }
        return stamps
    }
}

/// Imported model copies in the app's own container (spec §3.6, ADR-016).
///
/// Layout under `root` (Application Support in the sandbox container):
/// - `Models/<id>/…`: the verified copy, laid out like `Contents/Resources/Models/<id>` in the
///   app bundle, so FluidAudio loads it with `root` as its model root.
/// - `ModelImports/<id>.json`: the import record (manifest version; each file's size, dates and
///   identity as the full check saw them).
/// - `ModelImports/.tmp-*`: work folders of an import in progress (or, after a replacement, the
///   old copy); removed at launch and at the next import if one was interrupted.
///
/// An import first decides which model the chosen folder is from its name or its top-level
/// items, then walks it within a model's bounds, copies the model's files into a work folder,
/// verifies the copy (not the source, which could change while it is read), and swaps it into
/// place atomically. A refused or failed import leaves nothing behind and keeps an older good
/// copy. The source folder is only read.
public struct ModelStore: Sendable {
    public enum ChangeReason: Equatable, Sendable {
        /// No usable record (an import or check was interrupted, or the record was lost).
        case noRecord
        /// The record was made with another manifest (an app update changed the model list).
        case manifestChanged
        /// A file was added, removed or touched since the last full check.
        case filesChanged
    }

    public enum State: Equatable, Sendable {
        case absent
        /// Sizes, dates and identities match the record of a full check against this manifest.
        case verified(checkedAt: Date)
        /// Present, but needs the full check before it can be used.
        case changed(ChangeReason)
    }

    public let root: URL
    public let manifest: ModelManifest
    let limits: ModelFiles.Limits

    public init(root: URL, manifest: ModelManifest) {
        self.root = root
        self.manifest = manifest
        limits = ModelFiles.Limits(for: manifest)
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
    /// Throws `recordNotSaved` after a successful install whose record could not be written.
    @discardableResult
    public func importModel(from source: URL,
                            progress: ((ModelImportProgress) -> Void)? = nil) throws(ModelImportError) -> ModelManifest.Model {
        removeLeftovers()
        let source = source.resolvingSymlinksInPath()
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: source.path, isDirectory: &isFolder), isFolder.boolValue else {
            throw .notAFolder(source.lastPathComponent)
        }
        // Identify first, from the name or one directory read; only then walk, within bounds.
        let model = try identify(source)
        let files = try ModelFiles.list(source, as: model, limits: limits)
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
        let stamps = try ModelFiles.verify(work, as: model, limits: limits, progress: progress)
        try install(work, as: model)
        do {
            // The files keep their stamps through the rename: the folder moves, they don't.
            try writeRecord(for: model, stamps: stamps)
        } catch {
            throw .recordNotSaved(modelID: model.id, message: error.localizedDescription)
        }
        return model
    }

    /// Puts a verified work folder in place. An existing copy is swapped with it in one atomic
    /// rename (`RENAME_SWAP`), so `Models/<id>` always holds a whole copy, even after a crash;
    /// the old copy ends up in the work folder, which the caller deletes.
    private func install(_ work: URL, as model: ModelManifest.Model) throws(ModelImportError) {
        let fm = FileManager.default
        let destination = folder(for: model)
        do {
            try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        } catch {
            throw .storeFailed(error.localizedDescription)
        }
        // Without a record, a crash below leaves a copy that is fully checked before use.
        try? fm.removeItem(at: recordURL(model))
        let flags = fm.fileExists(atPath: destination.path) ? UInt32(RENAME_SWAP) : UInt32(RENAME_EXCL)
        guard renamex_np(work.path, destination.path, flags) == 0 else {
            throw .storeFailed(String(cString: strerror(errno)))
        }
    }

    /// The listed model this folder holds, from its name, else from its top-level items (a
    /// renamed folder). Reads at most one directory: a folder picked by mistake is never walked.
    private func identify(_ source: URL) throws(ModelImportError) -> ModelManifest.Model {
        let name = source.lastPathComponent
        if let model = manifest.model(id: name) { return model }
        let top = try ModelFiles.topLevel(source)
        if let model = manifest.models.first(where: { model in
            Set(model.files.map { String($0.path.split(separator: "/")[0]) }) == top
        }) { return model }
        let fm = FileManager.default
        let hint = manifest.models.lazy.flatMap { [$0.folder, $0.id] }.first { path in
            var isFolder: ObjCBool = false
            return fm.fileExists(atPath: source.appending(path: path).path, isDirectory: &isFolder) && isFolder.boolValue
        }
        throw .unknownModel(folder: name, known: manifest.models.map(\.displayName), contains: hint)
    }

    /// Deletes work folders an interrupted import left behind (and old copies a replacement
    /// swapped out). Called at launch and before each import; never during one.
    public func removeLeftovers() {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: recordsFolder.path) else { return }
        for name in names where name.hasPrefix(".tmp-") {
            try? fm.removeItem(at: recordsFolder.appending(path: name))
        }
    }

    public func remove(_ model: ModelManifest.Model) throws(ModelImportError) {
        let fm = FileManager.default
        do {
            try? fm.removeItem(at: recordURL(model))
            if fm.fileExists(atPath: folder(for: model).path) { try fm.removeItem(at: folder(for: model)) }
        } catch {
            throw .removeFailed(error.localizedDescription)
        }
    }

    // MARK: Re-verification

    /// Cheap check for launch: the file list (within a model's bounds), and each file's size,
    /// dates and identity against the record of the last full check, made with this manifest.
    /// Reads no file contents.
    public func quickState(of model: ModelManifest.Model) -> State {
        guard FileManager.default.fileExists(atPath: folder(for: model).path) else { return .absent }
        guard let data = try? Data(contentsOf: recordURL(model)),
              let record = try? JSONDecoder().decode(Record.self, from: data), record.modelID == model.id
        else { return .changed(.noRecord) }
        guard record.manifestVersion == manifest.version else { return .changed(.manifestChanged) }
        guard let files = try? ModelFiles.list(folder(for: model), as: model, limits: limits),
              files == model.files.map(\.path).sorted(), Set(record.files.keys) == Set(files),
              let stamps = try? currentStamps(for: model), stamps == record.files
        else { return .changed(.filesChanged) }
        return .verified(checkedAt: record.checkedAt)
    }

    /// The full check (every file's SHA-256), then a fresh record. Throws if the copy no longer
    /// matches; it is not used until a check passes.
    @discardableResult
    public func reverify(_ model: ModelManifest.Model,
                         progress: ((ModelImportProgress) -> Void)? = nil) throws(ModelImportError) -> Date {
        try? FileManager.default.removeItem(at: recordURL(model))
        let stamps = try ModelFiles.verify(folder(for: model), as: model, limits: limits, progress: progress)
        do {
            return try writeRecord(for: model, stamps: stamps)
        } catch {
            throw .recordNotSaved(modelID: model.id, message: error.localizedDescription)
        }
    }

    private struct Record: Codable {
        var manifestVersion: String
        var modelID: String
        var checkedAt: Date
        var files: [String: FileStamp]
    }

    private func currentStamps(for model: ModelManifest.Model) throws(ModelImportError) -> [String: FileStamp] {
        var stamps: [String: FileStamp] = [:]
        for file in model.files {
            stamps[file.path] = try FileStamp(folder(for: model).appending(path: file.path))
        }
        return stamps
    }

    @discardableResult
    private func writeRecord(for model: ModelManifest.Model, stamps: [String: FileStamp]) throws -> Date {
        let now = Date()
        let record = Record(manifestVersion: manifest.version, modelID: model.id, checkedAt: now, files: stamps)
        try FileManager.default.createDirectory(at: recordsFolder, withIntermediateDirectories: true)
        try JSONEncoder().encode(record).write(to: recordURL(model), options: .atomic)
        return now
    }
}
