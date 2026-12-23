import CryptoKit
import FluidAudioEngine
import Foundation
import Testing
import ZclackCore
@testable import Zclack

/// Tiny fixture "models" (a few bytes each) under a temporary folder: a bundle root, a store
/// root and source folders. Never the real 460 MiB.
@MainActor
private final class LibraryFixture {
    static let asrFiles = ["config.json": "{}\n", "Encoder.mlmodelc/weights/weight.bin": "weights"]
    static let vadFiles = ["vad.mlmodelc/coremldata.bin": "vad"]

    let base = FileManager.default.temporaryDirectory.appending(path: "zclack-library-\(UUID().uuidString)")
    let suiteName = "zclack-library-tests-\(UUID().uuidString)"
    lazy var defaults = UserDefaults(suiteName: suiteName)!
    var bundleRoot: URL { base.appending(path: "Bundle") }
    var storeRoot: URL { base.appending(path: "Store") }

    static func sha256(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func manifest() throws -> ModelManifest {
        let lines = asrFiles.map { "\(sha256($0.value))  Models/tiny-asr/\($0.key)" }
            + vadFiles.map { "\(sha256($0.value))  Models/tiny-vad/\($0.key)" }
        let identities = """
            { "models": [
              { "id": "tiny-asr", "displayName": "Tiny ASR", "role": "speech", "license": "MIT" },
              { "id": "tiny-vad", "displayName": "Tiny VAD", "role": "voiceActivity", "license": "MIT" }
            ] }
            """
        return try ModelManifest(checksums: lines.joined(separator: "\n"), identities: Data(identities.utf8))
    }

    deinit {
        try? FileManager.default.removeItem(at: base)
        UserDefaults().removePersistentDomain(forName: suiteName)
    }

    @discardableResult
    func write(_ files: [String: String], to folder: URL) throws -> URL {
        for (path, contents) in files {
            let url = folder.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(contents.utf8).write(to: url)
        }
        return folder
    }

    /// Both models inside the "app bundle".
    func bundleBoth() throws {
        try write(Self.asrFiles, to: bundleRoot.appending(path: "Models/tiny-asr"))
        try write(Self.vadFiles, to: bundleRoot.appending(path: "Models/tiny-vad"))
    }

    func source(_ files: [String: String] = LibraryFixture.asrFiles, name: String = "tiny-asr") throws -> URL {
        try write(files, to: base.appending(path: "Source/\(name)"))
    }

    func library() throws -> ModelLibrary {
        ModelLibrary(manifest: .success(try Self.manifest()), bundleRoot: bundleRoot, storeRoot: storeRoot,
                     defaults: defaults)
    }
}

@MainActor
@Suite struct ModelLibraryTests {
    @Test func usesTheBundleUntilAModelIsImported() throws {
        let fixture = LibraryFixture()
        try fixture.bundleBoth()
        let library = try fixture.library()
        #expect(library.bundled == ["tiny-asr", "tiny-vad"])
        #expect(library.activeRoots == EngineHub.ModelRoots(both: fixture.bundleRoot))
        #expect(library.rows.map(\.id) == ["bundled:tiny-asr", "bundled:tiny-vad"])
        #expect(library.isActive(ModelChoice(id: "tiny-asr", source: .bundled)))
    }

    @Test func importSwitchesThatRoleToTheImportedCopy() async throws {
        let fixture = LibraryFixture()
        try fixture.bundleBoth()
        let library = try fixture.library()
        var changes: [EngineHub.ModelRoots] = []
        library.onRootsChanged = { changes.append($0) }

        await library.importModel(from: try fixture.source())

        #expect(library.message?.isError == false)
        #expect(library.message?.text.hasPrefix("Imported Tiny ASR: all 2 files match") == true)
        #expect(library.activity == nil)
        let expected = EngineHub.ModelRoots(speech: fixture.storeRoot, voiceActivity: fixture.bundleRoot)
        #expect(library.activeRoots == expected)
        #expect(changes == [expected])
        #expect(library.isActive(ModelChoice(id: "tiny-asr", source: .imported)))
        #expect(FileManager.default.fileExists(atPath: fixture.storeRoot.appending(path: "Models/tiny-asr/config.json").path))
        // Kept across launches: a new library reads the record without hashing and keeps the choice.
        let relaunched = try fixture.library()
        #expect(relaunched.activeRoots == expected)
        guard case .verified? = relaunched.imported["tiny-asr"] else {
            Issue.record("expected verified, got \(String(describing: relaunched.imported["tiny-asr"]))"); return
        }
    }

    @Test func choosingTheBundledCopyAgainSwitchesBack() async throws {
        let fixture = LibraryFixture()
        try fixture.bundleBoth()
        let library = try fixture.library()
        await library.importModel(from: try fixture.source())
        var changes: [EngineHub.ModelRoots] = []
        library.onRootsChanged = { changes.append($0) }
        library.select(ModelChoice(id: "tiny-asr", source: .bundled))
        #expect(changes == [EngineHub.ModelRoots(both: fixture.bundleRoot)])
        library.select(ModelChoice(id: "tiny-asr", source: .bundled)) // no change, no call
        #expect(changes.count == 1)
    }

    @Test func refusedImportSaysWhyAndChangesNothing() async throws {
        let fixture = LibraryFixture()
        try fixture.bundleBoth()
        let library = try fixture.library()
        var changes = 0
        library.onRootsChanged = { _ in changes += 1 }
        var altered = LibraryFixture.asrFiles
        altered["config.json"] = "{ }\n"
        await library.importModel(from: try fixture.source(altered))
        #expect(library.message?.isError == true)
        #expect(library.message?.text.contains("did not match the fingerprint") == true)
        #expect(library.message?.text.contains("config.json") == true)
        #expect(library.imported.isEmpty)
        #expect(changes == 0)
        #expect(!FileManager.default.fileExists(atPath: fixture.storeRoot.appending(path: "Models/tiny-asr").path))

        await library.importModel(from: try fixture.source(["model.bin": "other"], name: "whisper-large"))
        #expect(library.message?.text.contains("is not a model zclack knows") == true)
    }

    @Test func removeGoesBackToTheBundleBeforeDeleting() async throws {
        let fixture = LibraryFixture()
        try fixture.bundleBoth()
        let library = try fixture.library()
        await library.importModel(from: try fixture.source())
        var changes: [EngineHub.ModelRoots] = []
        library.onRootsChanged = { roots in
            // The engines move away while the imported files still exist.
            #expect(FileManager.default.fileExists(atPath: fixture.storeRoot.appending(path: "Models/tiny-asr").path))
            changes.append(roots)
        }
        let model = try #require(library.manifest?.model(id: "tiny-asr"))
        await library.remove(model)
        #expect(changes == [EngineHub.ModelRoots(both: fixture.bundleRoot)])
        #expect(library.imported.isEmpty)
        #expect(library.message?.text == "Removed the imported copy of Tiny ASR. zclack uses the copy inside the app.")
        #expect(!FileManager.default.fileExists(atPath: fixture.storeRoot.appending(path: "Models/tiny-asr").path))
    }

    @Test func importedCopyIsUsedWhenNothingIsBundled() async throws {
        let fixture = LibraryFixture()
        let library = try fixture.library()
        #expect(library.bundled.isEmpty)
        await library.importModel(from: try fixture.source(LibraryFixture.vadFiles, name: "tiny-vad"))
        #expect(library.activeRoots == EngineHub.ModelRoots(speech: fixture.bundleRoot, voiceActivity: fixture.storeRoot))
    }

    @Test func aChangedCopyIsReCheckedBeforeUse() async throws {
        let fixture = LibraryFixture()
        try fixture.bundleBoth()
        let library = try fixture.library()
        await library.importModel(from: try fixture.source())
        let config = fixture.storeRoot.appending(path: "Models/tiny-asr/config.json")

        // Same bytes, new date: not trusted at launch, re-checked, then used again.
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -60)], ofItemAtPath: config.path)
        let relaunched = try fixture.library()
        #expect(relaunched.imported["tiny-asr"] == .checking(.filesChanged))
        #expect(relaunched.activeRoots == EngineHub.ModelRoots(both: fixture.bundleRoot))
        var changes: [EngineHub.ModelRoots] = []
        relaunched.onRootsChanged = { changes.append($0) }
        await relaunched.checkChangedCopies()
        let imported = EngineHub.ModelRoots(speech: fixture.storeRoot, voiceActivity: fixture.bundleRoot)
        #expect(changes == [imported])
        #expect(relaunched.refusedChoiceNotice == nil)

        // Different bytes: refused, and the bundle is used.
        try Data("{\"x\": 1}\n".utf8).write(to: config)
        let tampered = try fixture.library()
        await tampered.checkChangedCopies()
        guard case .refused(let reason)? = tampered.imported["tiny-asr"] else {
            Issue.record("expected refused, got \(String(describing: tampered.imported["tiny-asr"]))"); return
        }
        #expect(reason.contains("config.json"))
        #expect(tampered.activeRoots == EngineHub.ModelRoots(both: fixture.bundleRoot))
        #expect(tampered.rows.first { $0.id == "imported:tiny-asr" }?.isUsable == false)

        // Said where it is always visible, until the user chooses another copy or removes this one.
        let name = try #require(tampered.manifest?.model(id: "tiny-asr")?.displayName)
        #expect(tampered.refusedChoiceNotice == "Your imported copy of \(name) failed a check and is not used. "
            + "zclack uses the one inside the app instead. See Advanced.")
        tampered.select(ModelChoice(id: "tiny-asr", source: .bundled))
        #expect(tampered.refusedChoiceNotice == nil)
    }

    @Test func aMissingManifestTurnsImportOff() {
        let library = ModelLibrary(manifest: .failure(.init(reason: "The model list is missing from the app.")),
                                   bundleRoot: URL(filePath: "/nonexistent"), storeRoot: URL(filePath: "/nonexistent"))
        #expect(library.manifest == nil)
        #expect(library.manifestProblem == "The model list is missing from the app.")
        #expect(library.rows.isEmpty)
        #expect(library.activeRoots == EngineHub.ModelRoots(both: URL(filePath: "/nonexistent")))
    }

    @Test func appModelMovesTheEnginesWhenTheLibraryChanges() async throws {
        let fixture = LibraryFixture()
        try fixture.bundleBoth()
        let library = try fixture.library()
        let engines = EngineHub(modelRoots: library.activeRoots, aiAvailability: { .unavailable("Not in tests.") },
                                prewarmAI: {})
        let model = AppModel(defaults: fixture.defaults, engines: engines, models: library,
                             permissions: Permissions(probe: { .init(microphone: .granted, accessibility: true) }),
                             capture: SilentCapture(),
                             loginItem: LoginItem(service: SetupLoginItem(), appURL: URL(filePath: "/tmp/Zclack.app")))
        await library.importModel(from: try fixture.source())
        #expect(model.engines.modelRoots == EngineHub.ModelRoots(speech: fixture.storeRoot, voiceActivity: fixture.bundleRoot))
        #expect(model.engines.refinement == .notStarted) // loaded at launch or on the next change
    }
}

/// The shipped manifest matches the shipped models.
@Suite struct BundledManifestTests {
    @Test func bundledManifestListsExactlyTheApprovedModels() throws {
        let manifest = try ModelLocation.bundledManifest().get()
        // Only models already approved and registered (ADR-005, ADR-016).
        #expect(manifest.models.map(\.id) == ["parakeet-tdt-0.6b-v3", "silero-vad"])
        #expect(manifest.models.map(\.license) == ["CC-BY-4.0", "MIT"])
        #expect(manifest.model(id: "parakeet-tdt-0.6b-v3")?.role == .speech)
        #expect(manifest.model(id: "silero-vad")?.role == .voiceActivity)
    }

    @Test func bundledModelFilesAreExactlyTheManifestFiles() throws {
        let manifest = try ModelLocation.bundledManifest().get()
        for model in manifest.models {
            let folder = ModelLocation.root.appending(path: model.folder)
            let present = try #require(FileManager.default.enumerator(atPath: folder.path)).compactMap { item -> String? in
                guard let path = item as? String else { return nil }
                var isFolder: ObjCBool = false
                FileManager.default.fileExists(atPath: folder.appending(path: path).path, isDirectory: &isFolder)
                return isFolder.boolValue ? nil : path
            }
            #expect(present.sorted() == model.files.map(\.path), "\(model.id)")
        }
    }

    @Test func parakeetFolderIsWhereTheEngineLoadsIt() throws {
        let manifest = try ModelLocation.bundledManifest().get()
        let parakeet = try #require(manifest.models(for: .speech).first)
        #expect(ModelLocation.root.appending(path: parakeet.folder) == FluidModelPaths.parakeetDirectory(ModelLocation.root))
        let silero = try #require(manifest.models(for: .voiceActivity).first)
        #expect(ModelLocation.root.appending(path: silero.folder) == FluidModelPaths.vadDirectory(ModelLocation.root))
    }
}

@MainActor
@Suite struct EngineHubModelRootsTests {
    @Test func switchingRootsResetsRefinementAndIgnoresTheOldLoad() async {
        let missing = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let hub = EngineHub(modelRoot: missing, aiAvailability: { .unavailable("Not in tests.") }, prewarmAI: {})
        #expect(!hub.useModelRoots(EngineHub.ModelRoots(both: missing)))
        await hub.prepareRefinement()
        guard case .unavailable = hub.refinement else { Issue.record("expected unavailable"); return }

        let other = missing.appending(path: "other")
        #expect(hub.useModelRoots(EngineHub.ModelRoots(speech: other, voiceActivity: missing)))
        #expect(hub.refinement == .notStarted)
        #expect(hub.modelRoots.speech == other)

        // A load started before a switch does not decide the state after it.
        let load = Task { await hub.prepareRefinement() }
        while hub.refinement != .preparing { await Task.yield() }
        hub.useModelRoots(EngineHub.ModelRoots(both: missing))
        await load.value
        #expect(hub.refinement == .notStarted)
    }
}

private struct SilentCapture: AudioCapture {
    var interruption: CaptureInterruption? { nil }
    func start() throws -> AsyncStream<AudioChunk> { AsyncStream { $0.finish() } }
    func stop() {}
}

/// ADR-016 review fixes at the library level.
@MainActor
@Suite struct ModelLibraryReviewTests {
    @Test func aCopyRefusedAfterAnUpdateSaysTheListChanged() async throws {
        let fixture = LibraryFixture()
        try fixture.bundleBoth()
        await (try fixture.library()).importModel(from: try fixture.source())
        // The "update" ships a different config.json for the same model.
        let lines = LibraryFixture.asrFiles.map { path, contents in
            "\(LibraryFixture.sha256(path == "config.json" ? "{\"v\": 2}\n" : contents))  Models/tiny-asr/\(path)"
        } + LibraryFixture.vadFiles.map { "\(LibraryFixture.sha256($0.value))  Models/tiny-vad/\($0.key)" }
        let identities = """
            { "models": [
              { "id": "tiny-asr", "displayName": "Tiny ASR", "role": "speech", "license": "MIT" },
              { "id": "tiny-vad", "displayName": "Tiny VAD", "role": "voiceActivity", "license": "MIT" }
            ] }
            """
        let updated = try ModelManifest(checksums: lines.joined(separator: "\n"), identities: Data(identities.utf8))
        let library = ModelLibrary(manifest: .success(updated), bundleRoot: fixture.bundleRoot,
                                   storeRoot: fixture.storeRoot, defaults: fixture.defaults)
        #expect(library.imported["tiny-asr"] == .checking(.manifestChanged))
        await library.checkChangedCopies()
        guard case .refused(let text)? = library.imported["tiny-asr"] else {
            Issue.record("expected refused, got \(String(describing: library.imported["tiny-asr"]))"); return
        }
        #expect(text.hasPrefix("This version of zclack checks models against a new list"))
        #expect(library.activeRoots == EngineHub.ModelRoots(both: fixture.bundleRoot))
    }

    @Test func launchChecksRemoveInterruptedWork() async throws {
        let fixture = LibraryFixture()
        let leftover = fixture.storeRoot.appending(path: "ModelImports/.tmp-interrupted/Models/tiny-asr")
        try FileManager.default.createDirectory(at: leftover, withIntermediateDirectories: true)
        let library = try fixture.library()
        await library.launchChecks()
        #expect(!FileManager.default.fileExists(atPath: fixture.storeRoot.appending(path: "ModelImports/.tmp-interrupted").path))
    }

    @Test func aCheckWaitsForAnImportInProgress() async throws {
        let fixture = LibraryFixture()
        try fixture.bundleBoth()
        let first = try fixture.library()
        await first.importModel(from: try fixture.source(LibraryFixture.vadFiles, name: "tiny-vad"))
        let vadFile = fixture.storeRoot.appending(path: "Models/tiny-vad/vad.mlmodelc/coremldata.bin")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -60)], ofItemAtPath: vadFile.path)

        let library = try fixture.library()
        #expect(library.imported["tiny-vad"] == .checking(.filesChanged))
        let source = try fixture.source()
        let importing = Task { await library.importModel(from: source) }
        while library.activity == nil { await Task.yield() }
        await library.checkChangedCopies() // queued behind the import
        await importing.value
        guard case .verified? = library.imported["tiny-asr"], case .verified? = library.imported["tiny-vad"] else {
            Issue.record("expected both verified, got \(library.imported)"); return
        }
        #expect(library.activity == nil)
    }

    @Test func anImportWhoseRecordCantBeSavedIsStillUsedWithAWarning() async throws {
        let fixture = LibraryFixture()
        try fixture.bundleBoth()
        let blocker = fixture.storeRoot.appending(path: "ModelImports/tiny-asr.json")
        try FileManager.default.createDirectory(at: blocker.appending(path: "x"), withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: blocker.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: blocker.path) }
        let library = try fixture.library()
        await library.importModel(from: try fixture.source())
        #expect(library.isActive(ModelChoice(id: "tiny-asr", source: .imported)))
        #expect(library.message?.isError == true)
        #expect(library.message?.text.contains("checks the files again at the next launch") == true)
    }
}

@MainActor
@Suite struct ModelLibraryRemovalTests {
    @Test func aFailedRemovalSaysItCouldNotBeDeleted() async throws {
        let fixture = LibraryFixture()
        try fixture.bundleBoth()
        let library = try fixture.library()
        await library.importModel(from: try fixture.source())
        let models = fixture.storeRoot.appending(path: "Models")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: models.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: models.path) }
        let model = try #require(library.manifest?.model(id: "tiny-asr"))
        await library.remove(model)
        // The record is already gone, yet the row says the copy could not be deleted, not that a check stopped.
        #expect(library.imported["tiny-asr"] == .refused("It could not be deleted."))
        #expect(library.message?.isError == true)
        #expect(library.message?.text.hasPrefix("zclack could not delete the imported copy") == true)
        #expect(library.message?.text.hasSuffix("zclack no longer uses it and uses the copy inside the app.") == true)
        #expect(library.activeRoots == EngineHub.ModelRoots(both: fixture.bundleRoot))
    }
}
