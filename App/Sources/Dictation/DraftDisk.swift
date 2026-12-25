import Foundation

/// What the draft file holds.
struct DraftRecord: Codable, Equatable, Sendable {
    var text: String
    /// When the text was last written, for the message after a crash.
    var date: Date
}

/// The draft file and the rules for touching it (ADR-029). Foundation only, so the kill test
/// (`Tests/draft-kill`) builds it without the app.
///
/// One file in a folder of its own. It is replaced in one step (written beside it, then renamed),
/// so a process that dies in the middle leaves the draft before. It is not forced to the disk, so
/// a power cut can lose more.
///
/// Two copies of zclack can run for a moment. A lock on the folder says whose draft it is; the
/// kernel releases it when its holder dies, however it dies. A copy that does not hold it neither
/// reads, writes nor removes the draft, and a draft this copy has not read or written is never
/// overwritten: it is some crash's, and the next launch offers it.
///
/// Not thread-safe: `DraftStore` calls it on one serial queue.
final class DraftDisk: @unchecked Sendable {
    static let fileName = "Draft.json"
    static let temporaryName = "Draft.json.new"

    let folder: URL
    private var lock: Int32 = -1
    /// This copy wrote or read the file that is there.
    private var ownsFile = false

    init(folder: URL) {
        self.folder = folder
    }

    deinit { release() }

    private var file: URL { folder.appending(path: Self.fileName) }
    private var temporary: URL { folder.appending(path: Self.temporaryName) }

    /// The draft left from before, which becomes this copy's. A damaged or empty one is removed,
    /// as is a half-written one. nil while another copy holds the draft.
    func read() -> DraftRecord? {
        guard claim() else { return nil }
        unlink(temporary.path)
        guard let record = decode() else {
            unlink(file.path)
            release()
            return nil
        }
        ownsFile = true
        return record
    }

    /// Replaces the draft. False if it could not, and then the draft before is still there.
    func write(_ record: DraftRecord) -> Bool {
        do {
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            guard claim() else { return false }
            if !ownsFile, decode() != nil {
                release()
                return false
            }
            let data = try JSONEncoder().encode(record)
            guard replaceFile(with: data) else { return false }
            ownsFile = true
            return true
        } catch {
            return false
        }
    }

    /// Removes this copy's draft. Another copy's stays.
    func remove() {
        guard ownsFile, claim() else { return }
        unlink(temporary.path)
        unlink(file.path)
        release()
    }

    /// The switch was turned off: the folder goes, whoever wrote what is in it.
    func wipe() {
        release()
        try? FileManager.default.removeItem(at: folder)
    }

    /// At a launch with the switch off: removes what is left, unless another copy holds it.
    func wipeIfFree() {
        if claim() { wipe() }
    }

    private func decode() -> DraftRecord? {
        guard let data = try? Data(contentsOf: file),
              let record = try? JSONDecoder().decode(DraftRecord.self, from: data),
              !record.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        return record
    }

    private func replaceFile(with data: Data) -> Bool {
        let path = temporary.path
        unlink(path)
        let descriptor = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return false }
        var written = fchmod(descriptor, 0o600) == 0 // whatever the umask
        data.withUnsafeBytes { bytes in
            var offset = 0
            while written, offset < bytes.count {
                let count = Darwin.write(descriptor, bytes.baseAddress! + offset, bytes.count - offset)
                if count > 0 { offset += count } else if errno != EINTR { written = false }
            }
        }
        written = close(descriptor) == 0 && written
        guard written, rename(path, file.path) == 0 else {
            unlink(path)
            return false
        }
        return true
    }

    /// Takes the lock on the folder, or keeps it. False if there is no folder or another copy has
    /// it.
    private func claim() -> Bool {
        if lock >= 0 {
            // The folder may have been removed and made again since.
            var held = stat()
            var there = stat()
            if fstat(lock, &held) == 0, stat(folder.path, &there) == 0, held.st_ino == there.st_ino { return true }
            release()
        }
        let descriptor = open(folder.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard descriptor >= 0 else { return false }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            close(descriptor)
            return false
        }
        lock = descriptor
        markFolder()
        return true
    }

    private func release() {
        if lock >= 0 { close(lock) }
        lock = -1
        ownsFile = false
    }

    /// As for history (ADR-015): excluded from backup, and kept out of Spotlight by the
    /// `.noindex` name and a `.metadata_never_index` marker.
    private func markFolder() {
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var url = folder
        try? url.setResourceValues(values)
        let marker = folder.appending(path: ".metadata_never_index").path
        if !FileManager.default.fileExists(atPath: marker) {
            _ = FileManager.default.createFile(atPath: marker, contents: Data())
        }
    }
}
