import Darwin
import Foundation
import Testing
@testable import ZclackCore

/// Review fixes for ADR-016: bounded walking, stamps with ctime and inode, honest failures.
@Suite struct ModelImportBoundsTests {
    @Test func aDeepTreeNamedLikeAModelIsRefusedWithoutWalkingIt() throws {
        let fixture = try ModelFixture()
        defer { fixture.cleanUp() }
        let source = try fixture.writeModel(files: ModelFixture.files.merging(["a/b/c/d/e.bin": "deep"]) { $1 })
        // Unreadable: listing it would fail with "could not read", not with the layout refusal.
        let tooDeep = source.appending(path: "a/b/c/d")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: tooDeep.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tooDeep.path) }
        #expect(throws: ModelImportError.unexpectedLayout(folder: "tiny-asr", model: "Tiny ASR")) {
            try fixture.store().importModel(from: source)
        }
    }

    @Test func aHugeFolderStopsAtTheEntryBound() throws {
        let fixture = try ModelFixture()
        defer { fixture.cleanUp() }
        var files = ModelFixture.files
        for dir in 0..<20 { for file in 0..<50 { files["d\(dir)/f\(file).bin"] = "x" } }
        let source = try fixture.writeModel(files: files)
        let limits = ModelFiles.Limits(for: try ModelFixture.manifest())
        // Twice the largest fixture model: 4 files and 2 folders; 3 levels deep, plus one.
        #expect(limits == ModelFiles.Limits(maxDepth: 4, maxEntries: 12))
        var visited = 0
        #expect(throws: ModelFiles.ListError.tooMany) {
            try ModelFiles.list(source, limits: limits, visited: &visited)
        }
        #expect(visited == limits.maxEntries + 1) // stopped at once, not after 1,000+ items
        #expect(throws: ModelImportError.unexpectedLayout(folder: "tiny-asr", model: "Tiny ASR")) {
            try fixture.store().importModel(from: source)
        }
    }

    @Test func realModelBoundsFitTheShippedModels() throws {
        // The published manifest, as the app ships it (Packages/ZclackCore/Tests/ZclackCoreTests → repo root).
        let models = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../../../Tools/models").standardized
        let manifest = try ModelManifest(
            checksums: String(contentsOf: models.appending(path: "models.sha256"), encoding: .utf8),
            identities: Data(contentsOf: models.appending(path: "models.json")))
        // Parakeet: 23 files and 12 folders (4 .mlmodelc, each with analytics/ and weights/), 3 levels deep.
        let limits = ModelFiles.Limits(for: manifest)
        #expect(limits == ModelFiles.Limits(maxDepth: 4, maxEntries: 70))
        let parakeet = try #require(manifest.model(id: "parakeet-tdt-0.6b-v3"))
        #expect(parakeet.files.count == 23)
    }

    @Test func aFolderPickedByMistakeIsNeverWalked() throws {
        let fixture = try ModelFixture()
        defer { fixture.cleanUp() }
        let home = try fixture.writeModel("Documents", files: ["notes.txt": "x", "Projects/a/b/c/d/e/f.txt": "deep"])
        let locked = home.appending(path: "Projects")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        #expect(throws: ModelImportError.unknownModel(folder: "Documents", known: ["Tiny ASR", "Tiny VAD"], contains: nil)) {
            try fixture.store().importModel(from: home)
        }
    }

    @Test func extraFilesMessageSaysToRemoveThem() {
        let error = ModelImportError.fileSetMismatch(model: "Tiny ASR", unknown: ["notes.txt"], missing: [])
        #expect(error.localizedDescription
            == "This folder has 1 file that is not part of Tiny ASR (notes.txt). Remove the extra files and import again.")
        let missing = ModelImportError.fileSetMismatch(model: "Tiny ASR", unknown: [], missing: ["a", "b"])
        #expect(missing.localizedDescription == "2 files of Tiny ASR are missing (a, b). Use a complete copy.")
    }

    @Test func aPermissionChangeOrReplacedFileIsNoticed() throws {
        let fixture = try ModelFixture()
        defer { fixture.cleanUp() }
        let store = try fixture.store()
        let model = try store.importModel(from: try fixture.writeModel())
        let file = store.folder(for: model).appending(path: "config.json")

        // chmod changes only ctime: size and mtime stay.
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        #expect(store.quickState(of: model) == .changed(.filesChanged))
        try store.reverify(model)

        // Same bytes and mtime in a new file (new inode).
        let mtime = try #require(try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date)
        let bytes = try Data(contentsOf: file)
        try FileManager.default.removeItem(at: file)
        try bytes.write(to: file)
        try FileManager.default.setAttributes([.modificationDate: mtime, .posixPermissions: 0o600], ofItemAtPath: file.path)
        #expect(store.quickState(of: model) == .changed(.filesChanged))
    }

    @Test func aRecordThatCantBeSavedStillInstallsTheCheckedCopy() throws {
        let fixture = try ModelFixture()
        defer { fixture.cleanUp() }
        let store = try fixture.store()
        // A locked, non-empty folder where the record goes: it can be neither removed nor replaced.
        let blocker = store.recordsFolder.appending(path: "tiny-asr.json")
        try FileManager.default.createDirectory(at: blocker.appending(path: "x"), withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: blocker.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: blocker.path) }
        let source = try fixture.writeModel()
        do {
            try store.importModel(from: source)
            Issue.record("expected recordNotSaved")
        } catch {
            guard case .recordNotSaved(let id, _) = error else { Issue.record("got \(error)"); return }
            #expect(id == "tiny-asr")
            #expect(error.localizedDescription.contains("checks the files again at the next launch"))
        }
        #expect(FileManager.default.fileExists(atPath: store.root.appending(path: "Models/tiny-asr/config.json").path))
        #expect(fixture.storeLeftovers(store).filter { $0.hasPrefix(".tmp-") }.isEmpty)
    }

    @Test func aRemovalThatFailsSaysSo() throws {
        let fixture = try ModelFixture()
        defer { fixture.cleanUp() }
        let store = try fixture.store()
        let model = try store.importModel(from: try fixture.writeModel())
        let models = store.root.appending(path: "Models")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: models.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: models.path) }
        do {
            try store.remove(model)
            Issue.record("expected removeFailed")
        } catch {
            guard case .removeFailed = error else { Issue.record("got \(error)"); return }
            #expect(error.localizedDescription.hasPrefix("zclack could not delete the imported copy"))
        }
    }
}

/// Hashing a large file keeps memory at about one chunk (ADR-016 review). The footprint is
/// process-wide, so other tests running in parallel skew it, and 200 MiB of reading slows the
/// timing tests: run it alone with `ZCLACK_MEMORY_TEST=1 xcrun swift test --filter ModelFilesMemoryTests`.
/// Measured 2026-12-02: about 1 MiB of growth with the pool per chunk, 200 MiB without it.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["ZCLACK_MEMORY_TEST"] == "1"))
struct ModelFilesMemoryTests {
    private static func footprint() -> Int64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int64(info.phys_footprint) : 0
    }

    @Test func hashingA200MBFileStaysBounded() throws {
        let fixture = try ModelFixture()
        defer { fixture.cleanUp() }
        let url = fixture.base.appending(path: "big.bin")
        // Sparse: quick to create, and every byte is still read and hashed.
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: 200 << 20)
        try handle.close()
        let before = Self.footprint()
        let hash = try ModelFiles.sha256(of: url)
        let growth = Self.footprint() - before
        #expect(hash.count == 64)
        // Without a pool per chunk, each 1 MiB chunk stays alive until the thread's pool drains.
        #expect(growth < 64 << 20, "footprint grew by \(growth >> 20) MiB while hashing 200 MiB")
        print("ModelFilesMemoryTests: footprint grew by \(growth >> 10) KiB while hashing 200 MiB")
    }
}
