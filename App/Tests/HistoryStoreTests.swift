import Foundation
import SwiftData
import Testing
import ZclackAudio
@testable import Zclack

/// The history store against a temporary folder and its own preferences (ADR-015).
@MainActor
@Suite final class HistoryStoreTests {
    private let suiteName = "dev.zclack.tests.history.\(UUID().uuidString)"
    private lazy var defaults = UserDefaults(suiteName: suiteName)!
    private let root = FileManager.default.temporaryDirectory.appending(path: "zclack-history-\(UUID().uuidString)")
    private var folder: URL { root.appending(path: "History.noindex") }

    deinit {
        UserDefaults().removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: root)
    }

    private func makeStore() -> HistoryStore {
        HistoryStore(defaults: defaults, folder: folder)
    }

    private func record(_ text: String = "Hello there.", outcome: HistoryStore.Outcome = .pasted) -> HistoryStore.Record {
        HistoryStore.Record(text: text, outcome: outcome, duration: 2.5, refined: true, aiCleanup: false)
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    /// What marks an item as excluded from Time Machine, or nil when it is not marked.
    private func backupExclusionMark(of url: URL) throws -> String? {
        let name = "com.apple.metadata:com_apple_backup_excludeItem"
        var bytes = [UInt8](repeating: 0, count: 256)
        let length = getxattr(url.path, name, &bytes, bytes.count, 0, 0)
        guard length > 0 else { return nil }
        return try PropertyListSerialization.propertyList(from: Data(bytes[..<length]), format: nil) as? String
    }

    private func audioFiles() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "Audio").path)) ?? []
    }

    // MARK: Off by default

    @Test func historyAndAudioAreOffByDefault() {
        let store = makeStore()
        #expect(!store.isEnabled)
        #expect(!store.savesAudio)
    }

    @Test func nothingIsSavedOrCreatedWhileOff() {
        let store = makeStore()
        #expect(!store.record(record(), audio: [0.1, 0.2]))
        #expect(store.items.isEmpty)
        store.load()
        #expect(!exists(folder))
    }

    @Test func audioCannotBeTurnedOnWhileHistoryIsOff() {
        let store = makeStore()
        store.setSavesAudio(true)
        #expect(!store.savesAudio)
    }

    // MARK: Saving

    @Test func aDictationIsSavedWhenHistoryIsOn() throws {
        let store = makeStore()
        store.setEnabled(true)
        #expect(store.record(record("Ship it tomorrow."), audio: nil))
        let item = try #require(store.items.first)
        #expect(store.items.count == 1)
        #expect(item.text == "Ship it tomorrow.")
        #expect(item.outcome == .pasted)
        #expect(item.duration == 2.5)
        #expect(item.refined)
        #expect(!item.aiCleanup)
        #expect(!item.hasAudio)
    }

    @Test func emptyTextIsNotSaved() {
        let store = makeStore()
        store.setEnabled(true)
        #expect(!store.record(record("  \n"), audio: nil))
        #expect(store.items.isEmpty)
    }

    @Test func audioIsNotSavedUnlessItsToggleIsOn() throws {
        let store = makeStore()
        store.setEnabled(true)
        store.record(record(), audio: Array(repeating: 0.1, count: 1600))
        #expect(store.items.first?.hasAudio == false)
        #expect(audioFiles().isEmpty)
    }

    @Test func audioIsSavedAsAWavFileWhenBothTogglesAreOn() throws {
        let store = makeStore()
        store.setEnabled(true)
        store.setSavesAudio(true)
        #expect(store.savesAudio)
        store.record(record(), audio: Array(repeating: 0.25, count: 3200))
        let item = try #require(store.items.first)
        #expect(item.hasAudio)
        let url = try #require(store.audioURL(for: item))
        #expect(url.deletingLastPathComponent().standardizedFileURL
            == folder.appending(path: "Audio").standardizedFileURL)
        #expect(url.pathExtension == "wav")
        let samples = try AudioFileLoader.loadPipelineSamples(url: url)
        #expect(samples.count == 3200)
    }

    @Test func noAudioFileWhenTheDictationHasNoSamples() throws {
        let store = makeStore()
        store.setEnabled(true)
        store.setSavesAudio(true)
        store.record(record(), audio: nil)
        #expect(store.items.first?.hasAudio == false)
        #expect(audioFiles().isEmpty)
    }

    @Test func newestEntriesComeFirstAndSurviveARelaunch() throws {
        do {
            let store = makeStore()
            store.setEnabled(true)
            store.record(HistoryStore.Record(
                text: "First.", outcome: .copied, duration: 1, refined: false, aiCleanup: true,
                date: Date(timeIntervalSince1970: 1_000)), audio: nil)
            store.record(HistoryStore.Record(
                text: "Second.", outcome: .kept, duration: 1, refined: false, aiCleanup: false,
                date: Date(timeIntervalSince1970: 2_000)), audio: nil)
            #expect(store.items.map(\.text) == ["Second.", "First."])
        }
        let relaunched = makeStore()
        #expect(relaunched.isEnabled)
        relaunched.load()
        #expect(relaunched.items.map(\.text) == ["Second.", "First."])
        #expect(relaunched.items.map(\.outcome) == [.kept, .copied])
        #expect(relaunched.items.last?.aiCleanup == true)
    }

    @Test func searchMatchesTextIgnoringCase() {
        let store = makeStore()
        store.setEnabled(true)
        store.record(record("Meeting moved to Friday."), audio: nil)
        store.record(record("Buy milk."), audio: nil)
        #expect(store.items(matching: "friday").map(\.text) == ["Meeting moved to Friday."])
        #expect(store.items(matching: "  ").count == 2)
        #expect(store.items(matching: "nothing").isEmpty)
    }

    // MARK: Where and how it is stored

    @Test func theFolderIsExcludedFromBackupAndSpotlight() throws {
        let store = makeStore()
        store.setEnabled(true)
        store.record(record(), audio: nil)
        // The mark on disk, not `isExcludedFromBackup`: on GitHub's Macs, where Time Machine is turned
        // off, that says false even though the mark is there.
        #expect(try backupExclusionMark(of: folder) == "com.apple.backupd")
        #expect(folder.lastPathComponent.hasSuffix(".noindex"))
        #expect(exists(folder.appending(path: ".metadata_never_index")))
        #expect(exists(folder.appending(path: HistoryStore.storeFileName)))
    }

    @Test func theStoreHasCloudKitOffAndLivesInItsFolder() {
        let configuration = HistoryStore.configuration(in: folder)
        #expect(String(describing: configuration.cloudKitDatabase)
            == String(describing: ModelConfiguration.CloudKitDatabase.none))
        #expect(String(describing: configuration.cloudKitDatabase)
            != String(describing: ModelConfiguration.CloudKitDatabase.automatic))
        #expect(configuration.cloudKitContainerIdentifier == nil)
        #expect(configuration.groupAppContainerIdentifier == nil)
        #expect(!configuration.isStoredInMemoryOnly)
        #expect(configuration.url.standardizedFileURL
            == folder.appending(path: HistoryStore.storeFileName).standardizedFileURL)
    }

    @Test func theDefaultFolderIsInApplicationSupport() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        #expect(HistoryStore.defaultFolder.deletingLastPathComponent().standardizedFileURL
            == support.standardizedFileURL)
        #expect(HistoryStore.defaultFolder.lastPathComponent == "History.noindex")
    }

    // MARK: Deleting

    @Test func deletingAnEntryRemovesItAndItsAudio() throws {
        let store = makeStore()
        store.setEnabled(true)
        store.setSavesAudio(true)
        store.record(record("Keep me."), audio: [0.1])
        store.record(record("Delete me."), audio: [0.2])
        let doomed = try #require(store.items.first { $0.text == "Delete me." })
        let url = try #require(store.audioURL(for: doomed))
        store.delete(doomed.id)
        #expect(store.items.map(\.text) == ["Keep me."])
        #expect(!exists(url))
        #expect(audioFiles().count == 1)
        store.load()
        #expect(store.items.map(\.text) == ["Keep me."])
    }

    @Test func deletingAudioKeepsTheEntry() throws {
        let store = makeStore()
        store.setEnabled(true)
        store.setSavesAudio(true)
        store.record(record(), audio: [0.1])
        let item = try #require(store.items.first)
        let url = try #require(store.audioURL(for: item))
        store.deleteAudio(item.id)
        #expect(!exists(url))
        #expect(store.items.first?.hasAudio == false)
        #expect(store.items.first?.text == "Hello there.")
        store.load()
        #expect(store.items.first?.hasAudio == false)
    }

    @Test func deleteAllRemovesTheWholeFolder() {
        let store = makeStore()
        store.setEnabled(true)
        store.setSavesAudio(true)
        store.record(record(), audio: [0.1])
        store.deleteAll()
        #expect(store.items.isEmpty)
        #expect(!exists(folder))
        #expect(store.isEnabled) // still on: the next dictation starts a new history
        #expect(store.record(record("Again."), audio: nil))
        #expect(store.items.map(\.text) == ["Again."])
    }

    @Test func turningHistoryOffAndDeletingWipesEverything() {
        let store = makeStore()
        store.setEnabled(true)
        store.setSavesAudio(true)
        store.record(record(), audio: [0.1])
        store.setEnabled(false, deletingExisting: true)
        #expect(!store.isEnabled)
        #expect(!store.savesAudio)
        #expect(store.items.isEmpty)
        #expect(!store.hasEntries)
        #expect(!exists(folder))
        let relaunched = makeStore()
        relaunched.load()
        #expect(relaunched.items.isEmpty)
        #expect(!relaunched.isEnabled)
    }

    // MARK: No store left without a way to delete it

    @Test func hasDataFollowsTheFolder() {
        let store = makeStore()
        #expect(!store.hasData)
        store.setEnabled(true)
        #expect(store.hasData)
        store.deleteAll()
        #expect(!store.hasData)
        #expect(makeStore().hasData == false)
    }

    @Test func deletingTheLastEntryRemovesTheFolder() throws {
        let store = makeStore()
        store.setEnabled(true)
        store.setSavesAudio(true)
        store.record(record("First."), audio: [0.1])
        store.record(record("Second."), audio: [0.2])
        let first = try #require(store.items.first { $0.text == "First." })
        store.delete(first.id)
        #expect(exists(folder)) // one entry left
        store.delete(try #require(store.items.first).id)
        #expect(store.items.isEmpty)
        #expect(!exists(folder))
        #expect(!store.hasData)
    }

    @Test func turningHistoryOffWithNothingSavedLeavesNoFolder() {
        let store = makeStore()
        store.setEnabled(true)
        #expect(exists(folder))
        store.setEnabled(false)
        #expect(!exists(folder))
        #expect(!store.hasData)
    }

    @Test func aStoreThatCannotBeOpenedCanStillBeDeleted() throws {
        // Something that is not a history folder sits where it should be: opening fails.
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("not a folder".utf8).write(to: folder)
        let store = makeStore()
        store.load()
        #expect(store.items.isEmpty)
        #expect(store.hasData)
        let error = try #require(store.lastError)
        #expect(error.hasPrefix("History could not be opened ("))
        store.setEnabled(false) // can't tell whether it holds entries: kept
        #expect(exists(folder))
        store.deleteAll()
        #expect(!exists(folder))
        #expect(!store.hasData)
    }

    @Test func errorsNameOnlyTheErrorCode() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: folder)
        let store = makeStore()
        store.load()
        let error = try #require(store.lastError)
        #expect(!error.contains(folder.path))
        #expect(error.range(of: #"\(\S+ -?\d+\)\.$"#, options: .regularExpression) != nil)
    }

    @Test func recordingsNoEntryRefersToAreRemovedOnLoad() throws {
        let store = makeStore()
        store.setEnabled(true)
        store.setSavesAudio(true)
        store.record(record(), audio: [0.1])
        let item = try #require(store.items.first)
        let kept = try #require(store.audioURL(for: item))
        let stray = folder.appending(path: "Audio/\(UUID().uuidString).wav")
        try Data("partial".utf8).write(to: stray)
        store.load()
        #expect(!exists(stray))
        #expect(exists(kept))
    }

    @Test func recordingsAreSetAsideAndNotRemovedWhenThereAreNoEntries() throws {
        let store = makeStore()
        store.setEnabled(true)
        let audio = folder.appending(path: "Audio/\(UUID().uuidString).wav")
        try Data("all that is left".utf8).write(to: audio)
        store.load()
        let aside = folder.appending(path: "\(HistoryStore.setAsideFolderName)/\(audio.lastPathComponent)")
        #expect(try Data(contentsOf: aside) == Data("all that is left".utf8))
        #expect(store.lastError?.contains(HistoryStore.setAsideFolderName) == true)
        store.record(record(), audio: nil)
        store.load()
        store.setEnabled(false)
        #expect(exists(aside))
    }

    @Test func theSchemaIsVersioned() {
        #expect(HistoryMigrationPlan.schemas.map { $0.versionIdentifier }
            == [Schema.Version(1, 0, 0), Schema.Version(2, 0, 0)])
        #expect(HistoryMigrationPlan.stages.count == 1)
        #expect(HistoryStore.configuration(in: folder).schema?.version == Schema.Version(2, 0, 0))
    }

    @Test func turningHistoryOffAndKeepingLeavesTheEntriesButStopsSaving() {
        let store = makeStore()
        store.setEnabled(true)
        store.setSavesAudio(true)
        store.record(record("Kept."), audio: [0.1])
        store.setEnabled(false)
        #expect(!store.savesAudio) // audio must be turned on again explicitly
        #expect(store.hasEntries)
        #expect(!store.record(record("Not saved."), audio: nil))
        let relaunched = makeStore()
        relaunched.load()
        #expect(relaunched.items.map(\.text) == ["Kept."])
        #expect(relaunched.hasEntries)
    }
}
