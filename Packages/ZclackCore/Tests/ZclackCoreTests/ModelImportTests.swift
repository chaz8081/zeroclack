import CryptoKit
import Foundation
import Testing
@testable import ZclackCore

/// Tiny stand-ins for the real models (ADR-016): a few bytes per file, never the real 460 MiB.
struct ModelFixture {
    static let files: [String: String] = [
        "config.json": "{\"tiny\": true}\n",
        "Encoder.mlmodelc/model.mil": "program(1.0)\n",
        "Encoder.mlmodelc/weights/weight.bin": "weights-weights-weights",
        "vocab.json": "[\"a\", \"b\"]\n",
    ]
    static let vadFiles: [String: String] = ["vad.mlmodelc/coremldata.bin": "vad"]

    let base: URL

    init() throws {
        base = FileManager.default.temporaryDirectory.appending(path: "zclack-model-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }

    func cleanUp() { try? FileManager.default.removeItem(at: base) }

    static func sha256(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static var checksums: String {
        let lines = files.map { "\(sha256($0.value))  Models/tiny-asr/\($0.key)" }
            + vadFiles.map { "\(sha256($0.value))  Models/tiny-vad/\($0.key)" }
        return lines.sorted { $0.split(separator: " ").last! < $1.split(separator: " ").last! }
            .joined(separator: "\n") + "\n"
    }

    static let identities = Data("""
        { "models": [
          { "id": "tiny-asr", "displayName": "Tiny ASR", "role": "speech", "license": "MIT" },
          { "id": "tiny-vad", "displayName": "Tiny VAD", "role": "voiceActivity", "license": "MIT" }
        ] }
        """.utf8)

    static func manifest() throws -> ModelManifest {
        try ModelManifest(checksums: checksums, identities: identities)
    }

    /// Writes the files into `<base>/<name>` and returns that folder.
    @discardableResult
    func writeModel(_ name: String = "tiny-asr", files: [String: String] = ModelFixture.files) throws -> URL {
        let folder = base.appending(path: name)
        for (path, contents) in files {
            let url = folder.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(contents.utf8).write(to: url)
        }
        return folder
    }

    func store() throws -> ModelStore {
        try ModelStore(root: base.appending(path: "Store"), manifest: Self.manifest())
    }

    /// Everything under the store's working folder (temporary copies must not stay behind).
    func storeLeftovers(_ store: ModelStore) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: store.recordsFolder.path)) ?? []
        return names.filter { !$0.hasSuffix(".json") }
    }
}

// MARK: - Manifest

@Suite struct ModelManifestTests {
    @Test func parsesChecksumsAndIdentities() throws {
        let manifest = try ModelFixture.manifest()
        #expect(manifest.models.map(\.id) == ["tiny-asr", "tiny-vad"])
        let asr = try #require(manifest.model(id: "tiny-asr"))
        #expect(asr.displayName == "Tiny ASR")
        #expect(asr.role == .speech)
        #expect(asr.license == "MIT")
        #expect(asr.folder == "Models/tiny-asr")
        #expect(asr.files.map(\.path) == ModelFixture.files.keys.sorted())
        #expect(asr.files.first { $0.path == "config.json" }?.sha256 == ModelFixture.sha256(ModelFixture.files["config.json"]!))
        #expect(manifest.models(for: .voiceActivity).map(\.id) == ["tiny-vad"])
    }

    @Test func acceptsBinaryMarkerUppercaseHexAndBlankLines() throws {
        let hash = String(repeating: "A", count: 64)
        let manifest = try ModelManifest(
            checksums: "\n\(hash) *Models/tiny-asr/a.bin\r\n\n\(hash)  Models/tiny-vad/b.bin",
            identities: ModelFixture.identities)
        #expect(manifest.model(id: "tiny-asr")?.files == [.init(path: "a.bin", sha256: String(repeating: "a", count: 64))])
    }

    @Test func versionChangesWithEitherFile() throws {
        let a = try ModelFixture.manifest()
        let b = try ModelManifest(checksums: ModelFixture.checksums + "\n", identities: ModelFixture.identities)
        let changed = ModelFixture.checksums.replacingOccurrences(of: "tiny-vad/vad", with: "tiny-vad/vad2")
        let c = try ModelManifest(checksums: changed, identities: ModelFixture.identities)
        let d = try ModelManifest(
            checksums: ModelFixture.checksums,
            identities: Data(String(decoding: ModelFixture.identities, as: UTF8.self)
                .replacingOccurrences(of: "Tiny ASR", with: "Tiny ASR 2").utf8))
        #expect(a.version.count == 64)
        #expect(a.version != b.version) // any byte counts
        #expect(a.version != c.version)
        #expect(a.version != d.version)
        #expect(a.version == (try ModelFixture.manifest()).version)
    }

    @Test(arguments: [
        ("abc  Models/tiny-asr/a.bin", "line 1"),
        ("\(String(repeating: "0", count: 64)) Models/tiny-asr/a.bin", "line 1"), // one space, no marker
        ("\(String(repeating: "g", count: 64))  Models/tiny-asr/a.bin", "line 1"),
        ("\(String(repeating: "0", count: 64))  ", "line 1"),
    ])
    func refusesMalformedLines(line: String, reason: String) {
        #expect(throws: ModelManifestError.malformedLine(1)) {
            try ModelManifest(checksums: line, identities: ModelFixture.identities)
        }
    }

    @Test(arguments: [
        "/Models/tiny-asr/a.bin", "Models/tiny-asr/../tiny-vad/a.bin", "Models/tiny-asr/./a.bin",
        "Models/tiny-asr//a.bin", "Models/tiny-asr/", "Models/tiny-asr",
    ])
    func refusesUnsafePaths(path: String) {
        #expect(throws: ModelManifestError.badPath(path)) {
            try ModelManifest(checksums: "\(String(repeating: "0", count: 64))  \(path)", identities: ModelFixture.identities)
        }
    }

    @Test func refusesFilesOutsideListedModels() {
        let hash = String(repeating: "0", count: 64)
        #expect(throws: ModelManifestError.notInAnyModel("Models/other/a.bin")) {
            try ModelManifest(checksums: "\(hash)  Models/tiny-asr/a.bin\n\(hash)  Models/tiny-vad/b\n\(hash)  Models/other/a.bin",
                              identities: ModelFixture.identities)
        }
        #expect(throws: ModelManifestError.notInAnyModel("README")) {
            try ModelManifest(checksums: "\(hash)  README", identities: ModelFixture.identities)
        }
    }

    @Test func refusesDuplicatesAndModelsWithoutFiles() {
        let hash = String(repeating: "0", count: 64)
        #expect(throws: ModelManifestError.duplicatePath("Models/tiny-asr/a.bin")) {
            try ModelManifest(checksums: "\(hash)  Models/tiny-asr/a.bin\n\(hash)  Models/tiny-asr/a.bin\n\(hash)  Models/tiny-vad/b",
                              identities: ModelFixture.identities)
        }
        #expect(throws: ModelManifestError.noFiles("tiny-vad")) {
            try ModelManifest(checksums: "\(hash)  Models/tiny-asr/a.bin", identities: ModelFixture.identities)
        }
    }

    @Test func refusesBadIdentities() {
        let hash = String(repeating: "0", count: 64)
        let checksums = "\(hash)  Models/tiny-asr/a.bin"
        #expect(throws: ModelManifestError.self) { try ModelManifest(checksums: checksums, identities: Data("{}".utf8)) }
        #expect(throws: ModelManifestError.badIdentities("no models")) {
            try ModelManifest(checksums: "", identities: Data("{\"models\": []}".utf8))
        }
        let duplicate = Data("""
            {"models": [{"id": "tiny-asr", "displayName": "A", "role": "speech", "license": "MIT"},
                        {"id": "tiny-asr", "displayName": "B", "role": "speech", "license": "MIT"}]}
            """.utf8)
        #expect(throws: ModelManifestError.duplicateModel("tiny-asr")) {
            try ModelManifest(checksums: checksums, identities: duplicate)
        }
        let badID = Data("""
            {"models": [{"id": "../x", "displayName": "A", "role": "speech", "license": "MIT"}]}
            """.utf8)
        #expect(throws: ModelManifestError.badIdentities("invalid model id \"../x\"")) {
            try ModelManifest(checksums: checksums, identities: badID)
        }
        let noLicense = Data("""
            {"models": [{"id": "tiny-asr", "displayName": "A", "role": "speech", "license": " "}]}
            """.utf8)
        #expect(throws: ModelManifestError.badIdentities("tiny-asr has no license")) {
            try ModelManifest(checksums: checksums, identities: noLicense)
        }
    }

    @Test func sha256MatchesAKnownVector() throws {
        let fixture = try ModelFixture()
        defer { fixture.cleanUp() }
        let url = fixture.base.appending(path: "abc")
        try Data("abc".utf8).write(to: url)
        #expect(try ModelFiles.sha256(of: url) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }
}

// MARK: - Verification and import

@Suite struct ModelImportTests {
    @Test func importsAGoodCopy() throws {
        let fixture = try ModelFixture()
        defer { fixture.cleanUp() }
        let source = try fixture.writeModel()
        let store = try fixture.store()
        var phases: [ModelImportProgress.Phase] = []
        let model = try store.importModel(from: source) { phases.append($0.phase) }
        #expect(model.id == "tiny-asr")
        #expect(phases.contains(.copying) && phases.contains(.verifying))
        let folder = store.folder(for: model)
        #expect(folder.path.hasSuffix("Store/Models/tiny-asr")) // mirrors the bundle layout
        for (path, contents) in ModelFixture.files {
            #expect(try String(contentsOf: folder.appending(path: path), encoding: .utf8) == contents)
        }
        guard case .verified = store.quickState(of: model) else {
            Issue.record("expected verified, got \(store.quickState(of: model))"); return
        }
        #expect(fixture.storeLeftovers(store).isEmpty)
        // The source is only read.
        #expect(FileManager.default.fileExists(atPath: source.appending(path: "config.json").path))
    }

    @Test func importIgnoresFinderMetadata() throws {
        let fixture = try ModelFixture()
        defer { fixture.cleanUp() }
        var files = ModelFixture.files
        files[".DS_Store"] = "finder"
        files["Encoder.mlmodelc/.DS_Store"] = "finder"
        files["._config.json"] = "appledouble"
        files["Encoder.mlmodelc/._model.mil"] = "appledouble"
        let source = try fixture.writeModel(files: files)
        let store = try fixture.store()
        let model = try store.importModel(from: source)
        #expect(!FileManager.default.fileExists(atPath: store.folder(for: model).appending(path: ".DS_Store").path))
        #expect(!FileManager.default.fileExists(atPath: store.folder(for: model).appending(path: "._config.json").path))
    }

    @Test func refusesAnExtraFile() throws {
        let fixture = try ModelFixture()
        defer { fixture.cleanUp() }
        var files = ModelFixture.files
        files["Encoder.mlmodelc/extra.bin"] = "surprise"
        let source = try fixture.writeModel(files: files)
        let store = try fixture.store()
        #expect(throws: ModelImportError.fileSetMismatch(model: "Tiny ASR", unknown: ["Encoder.mlmodelc/extra.bin"], missing: [])) {
            try store.importModel(from: source)
        }
        #expect(!FileManager.default.fileExists(atPath: store.root.appending(path: "Models/tiny-asr").path))
        #expect(fixture.storeLeftovers(store).isEmpty)
    }

    @Test func refusesAMissingFile() throws {
        let fixture = try ModelFixture()
        defer { fixture.cleanUp() }
        var files = ModelFixture.files
        files["vocab.json"] = nil
        let source = try fixture.writeModel(files: files)
        let store = try fixture.store()
        #expect(throws: ModelImportError.fileSetMismatch(model: "Tiny ASR", unknown: [], missing: ["vocab.json"])) {
            try store.importModel(from: source)
        }
        #expect(fixture.storeLeftovers(store).isEmpty)
    }

    @Test func refusesAnAlteredByteAndCleansUpTheCopy() throws {
        let fixture = try ModelFixture()
        defer { fixture.cleanUp() }
        var files = ModelFixture.files
        files["Encoder.mlmodelc/weights/weight.bin"] = "weights-weights-weightz"
        let source = try fixture.writeModel(files: files)
        let store = try fixture.store()
        #expect(throws: ModelImportError.hashMismatch(model: "Tiny ASR", files: ["Encoder.mlmodelc/weights/weight.bin"])) {
            try store.importModel(from: source)
        }
        // The copy was made, failed verification and was removed: nothing half-imported remains.
        #expect(!FileManager.default.fileExists(atPath: store.root.appending(path: "Models/tiny-asr").path))
        #expect(fixture.storeLeftovers(store).isEmpty)
    }

    @Test func refusesSymbolicLinks() throws {
        let fixture = try ModelFixture()
        defer { fixture.cleanUp() }
        var files = ModelFixture.files
        files["vocab.json"] = nil
        let source = try fixture.writeModel(files: files)
        try FileManager.default.createSymbolicLink(
            at: source.appending(path: "vocab.json"), withDestinationURL: source.appending(path: "config.json"))
        let store = try fixture.store()
        #expect(throws: ModelImportError.symbolicLink("vocab.json")) { try store.importModel(from: source) }
    }

    @Test func refusesAnUnknownFolderAndPointsIntoAParent() throws {
        let fixture = try ModelFixture()
        defer { fixture.cleanUp() }
        let store = try fixture.store()
        let other = try fixture.writeModel("something-else", files: ["a.bin": "a"])
        #expect(throws: ModelImportError.unknownModel(folder: "something-else", known: ["Tiny ASR", "Tiny VAD"], contains: nil)) {
            try store.importModel(from: other)
        }
        try fixture.writeModel("Parent/Models/tiny-asr")
        #expect(throws: ModelImportError.unknownModel(folder: "Parent", known: ["Tiny ASR", "Tiny VAD"], contains: "Models/tiny-asr")) {
            try store.importModel(from: fixture.base.appending(path: "Parent"))
        }
        #expect(throws: ModelImportError.unknownModel(folder: "Models", known: ["Tiny ASR", "Tiny VAD"], contains: "tiny-asr")) {
            try store.importModel(from: fixture.base.appending(path: "Parent/Models"))
        }
        #expect(throws: ModelImportError.notAFolder("config.json")) {
            try store.importModel(from: fixture.base.appending(path: "Parent/Models/tiny-asr/config.json"))
        }
    }

    @Test func identifiesARenamedFolderByItsFiles() throws {
        let fixture = try ModelFixture()
        defer { fixture.cleanUp() }
        let source = try fixture.writeModel("my copy of the vad", files: ModelFixture.vadFiles)
        let model = try fixture.store().importModel(from: source)
        #expect(model.id == "tiny-vad")
    }

    @Test func reimportReplacesTheOldCopy() throws {
        let fixture = try ModelFixture()
        defer { fixture.cleanUp() }
        let store = try fixture.store()
        let model = try store.importModel(from: try fixture.writeModel())
        let stray = store.folder(for: model).appending(path: "stray.txt")
        try Data("x".utf8).write(to: stray)
        _ = try store.importModel(from: fixture.base.appending(path: "tiny-asr"))
        #expect(!FileManager.default.fileExists(atPath: stray.path))
        guard case .verified = store.quickState(of: model) else { Issue.record("not verified"); return }
        #expect(fixture.storeLeftovers(store).isEmpty)
    }

    @Test func failedReimportKeepsTheGoodCopy() throws {
        let fixture = try ModelFixture()
        defer { fixture.cleanUp() }
        let store = try fixture.store()
        let model = try store.importModel(from: try fixture.writeModel())
        var bad = ModelFixture.files
        bad["config.json"] = "{}"
        let badSource = try fixture.writeModel("bad/tiny-asr", files: bad)
        #expect(throws: ModelImportError.hashMismatch(model: "Tiny ASR", files: ["config.json"])) {
            try store.importModel(from: badSource)
        }
        guard case .verified = store.quickState(of: model) else { Issue.record("good copy lost"); return }
        #expect(try String(contentsOf: store.folder(for: model).appending(path: "config.json"), encoding: .utf8)
            == ModelFixture.files["config.json"])
    }

    @Test func leftoversFromAnInterruptedImportAreRemoved() throws {
        let fixture = try ModelFixture()
        defer { fixture.cleanUp() }
        let store = try fixture.store()
        let stale = store.recordsFolder.appending(path: ".tmp-crashed/Models/tiny-asr")
        try FileManager.default.createDirectory(at: stale, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: store.recordsFolder.appending(path: ".tmp-swapped-out-old-copy"), withIntermediateDirectories: true)
        store.removeLeftovers()
        #expect(fixture.storeLeftovers(store).isEmpty)
    }

    @Test func removeDeletesTheCopyAndItsRecord() throws {
        let fixture = try ModelFixture()
        defer { fixture.cleanUp() }
        let store = try fixture.store()
        let model = try store.importModel(from: try fixture.writeModel())
        try store.remove(model)
        #expect(store.quickState(of: model) == .absent)
        #expect(!FileManager.default.fileExists(atPath: store.folder(for: model).path))
        #expect(!FileManager.default.fileExists(atPath: store.recordsFolder.appending(path: "tiny-asr.json").path))
    }
}

// MARK: - Re-verification policy

@Suite struct ModelReverifyTests {
    @Test func unchangedCopyIsTrustedWithoutHashing() throws {
        let fixture = try ModelFixture()
        defer { fixture.cleanUp() }
        let store = try fixture.store()
        let model = try store.importModel(from: try fixture.writeModel())
        guard case .verified = store.quickState(of: model) else { Issue.record("not verified"); return }
    }

    @Test func aChangedSizeOrDateNeedsAFullCheck() throws {
        let fixture = try ModelFixture()
        defer { fixture.cleanUp() }
        let store = try fixture.store()
        let model = try store.importModel(from: try fixture.writeModel())
        let file = store.folder(for: model).appending(path: "config.json")

        // Same bytes, new date: the full check passes and the record is refreshed.
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: file.path)
        #expect(store.quickState(of: model) == .changed(.filesChanged))
        _ = try store.reverify(model)
        guard case .verified = store.quickState(of: model) else { Issue.record("not re-verified"); return }

        // A different byte: refused.
        try Data("{\"tiny\": false}\n".utf8).write(to: file)
        #expect(store.quickState(of: model) == .changed(.filesChanged))
        #expect(throws: ModelImportError.hashMismatch(model: "Tiny ASR", files: ["config.json"])) { try store.reverify(model) }
        #expect(store.quickState(of: model) == .changed(.noRecord)) // never trusted again until it checks out
    }

    @Test func anAddedFileOrMissingRecordNeedsAFullCheck() throws {
        let fixture = try ModelFixture()
        defer { fixture.cleanUp() }
        let store = try fixture.store()
        let model = try store.importModel(from: try fixture.writeModel())
        try Data("x".utf8).write(to: store.folder(for: model).appending(path: "new.bin"))
        #expect(store.quickState(of: model) == .changed(.filesChanged))
        #expect(throws: ModelImportError.fileSetMismatch(model: "Tiny ASR", unknown: ["new.bin"], missing: [])) {
            try store.reverify(model)
        }
        try FileManager.default.removeItem(at: store.folder(for: model).appending(path: "new.bin"))
        try? FileManager.default.removeItem(at: store.recordsFolder.appending(path: "tiny-asr.json")) // the failed check removed it already
        #expect(store.quickState(of: model) == .changed(.noRecord))
        _ = try store.reverify(model)
        guard case .verified = store.quickState(of: model) else { Issue.record("not re-verified"); return }
    }

    @Test func aNewManifestVersionNeedsAFullCheck() throws {
        let fixture = try ModelFixture()
        defer { fixture.cleanUp() }
        let store = try fixture.store()
        let model = try store.importModel(from: try fixture.writeModel())
        let renamed = Data(String(decoding: ModelFixture.identities, as: UTF8.self)
            .replacingOccurrences(of: "Tiny VAD", with: "Tiny VAD 2").utf8)
        let updated = try ModelStore(root: store.root,
                                     manifest: ModelManifest(checksums: ModelFixture.checksums, identities: renamed))
        #expect(updated.quickState(of: model) == .changed(.manifestChanged))
    }
}

// MARK: - Selection

@Suite struct ModelSelectionTests {
    let manifest: ModelManifest

    init() throws { manifest = try ModelFixture.manifest() }

    private func active(_ role: ModelManifest.Role = .speech, bundled: Set<String>, imported: Set<String>,
                        preferred: ModelChoice?) -> ModelChoice? {
        ModelSelection.active(for: role, in: manifest, bundled: bundled, imported: imported, preferred: preferred)
    }

    @Test func usesTheSelectedImportedCopyWhenVerified() {
        let choice = ModelChoice(id: "tiny-asr", source: .imported)
        #expect(active(bundled: ["tiny-asr"], imported: ["tiny-asr"], preferred: choice) == choice)
    }

    @Test func fallsBackToTheBundleWhenTheImportedCopyIsNotVerified() {
        let choice = ModelChoice(id: "tiny-asr", source: .imported)
        #expect(active(bundled: ["tiny-asr"], imported: [], preferred: choice) == ModelChoice(id: "tiny-asr", source: .bundled))
    }

    @Test func defaultsToTheBundleEvenWithAnImportedCopy() {
        #expect(active(bundled: ["tiny-asr"], imported: ["tiny-asr"], preferred: nil) == ModelChoice(id: "tiny-asr", source: .bundled))
    }

    @Test func usesAnImportedCopyWhenNothingIsBundled() {
        #expect(active(bundled: [], imported: ["tiny-asr"], preferred: ModelChoice(id: "tiny-asr", source: .bundled))
            == ModelChoice(id: "tiny-asr", source: .imported))
        #expect(active(bundled: [], imported: [], preferred: nil) == nil)
    }

    @Test func ignoresAChoiceForAnotherRoleOrUnknownModel() {
        #expect(active(bundled: ["tiny-asr"], imported: ["tiny-vad"], preferred: ModelChoice(id: "tiny-vad", source: .imported))
            == ModelChoice(id: "tiny-asr", source: .bundled))
        #expect(active(.voiceActivity, bundled: ["tiny-vad"], imported: [], preferred: ModelChoice(id: "gone", source: .imported))
            == ModelChoice(id: "tiny-vad", source: .bundled))
    }

    @Test func choiceRoundTripsThroughItsStoredText() {
        let choice = ModelChoice(id: "tiny-asr", source: .imported)
        #expect(choice.storedValue == "imported:tiny-asr")
        #expect(ModelChoice(storedValue: "imported:tiny-asr") == choice)
        #expect(ModelChoice(storedValue: "bundled:tiny-asr") == ModelChoice(id: "tiny-asr", source: .bundled))
        #expect(ModelChoice(storedValue: "elsewhere:tiny-asr") == nil)
        #expect(ModelChoice(storedValue: "imported") == nil)
    }
}
