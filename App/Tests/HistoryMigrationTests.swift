import Foundation
import SwiftData
import Testing
@testable import Zclack

/// A store written by the first schema, opened by this code (ADR-030). It holds what people saved,
/// so nothing may be lost, and a failed or interrupted update must leave it as it was.
@MainActor
@Suite final class HistoryMigrationTests {
    private let suiteName = "dev.zclack.tests.migration.\(UUID().uuidString)"
    private lazy var defaults = UserDefaults(suiteName: suiteName)!
    private let root = FileManager.default.temporaryDirectory.appending(path: "zclack-migration-\(UUID().uuidString)")
    private var folder: URL { root.appending(path: "History.noindex") }
    private var storeURL: URL { folder.appending(path: HistoryStore.storeFileName) }
    private var upgradeFolder: URL { folder.appending(path: HistoryUpgrade.folderName) }

    deinit {
        UserDefaults().removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: root)
    }

    /// What a first-schema entry holds.
    private struct Saved: Equatable {
        var id: UUID, date: Date, text: String, outcome: String, duration: Double
        var refined: Bool, aiCleanup: Bool, audioFile: String?
    }

    private let saved: [Saved] = [
        Saved(id: UUID(), date: Date(timeIntervalSince1970: 3_000), text: "Newest, with a recording.",
              outcome: "pasted", duration: 4.5, refined: true, aiCleanup: false, audioFile: "one.wav"),
        Saved(id: UUID(), date: Date(timeIntervalSince1970: 2_000), text: String(repeating: "Long café. ", count: 900),
              outcome: "copied", duration: 90, refined: false, aiCleanup: true, audioFile: nil),
        Saved(id: UUID(), date: Date(timeIntervalSince1970: 1_000), text: "Oldest.",
              outcome: "kept", duration: 1, refined: false, aiCleanup: false, audioFile: "three.wav"),
    ]

    private func firstSchemaContainer(in folder: URL) throws -> ModelContainer {
        try ModelContainer(
            for: Schema(versionedSchema: HistorySchemaV1.self),
            configurations: [ModelConfiguration(
                "History", schema: Schema(versionedSchema: HistorySchemaV1.self),
                url: folder.appending(path: HistoryStore.storeFileName), cloudKitDatabase: .none)])
    }

    /// Writes the store as the first schema did, and history switched on with audio.
    private func writeFirstSchemaStore() throws {
        try FileManager.default.createDirectory(
            at: folder.appending(path: "Audio"), withIntermediateDirectories: true)
        try autoreleasepool {
            let container = try firstSchemaContainer(in: folder)
            for entry in saved {
                container.mainContext.insert(HistorySchemaV1.HistoryEntry(
                    id: entry.id, date: entry.date, text: entry.text, outcome: entry.outcome,
                    duration: entry.duration, refined: entry.refined, aiCleanup: entry.aiCleanup,
                    audioFile: entry.audioFile))
                if let name = entry.audioFile {
                    try Data(name.utf8).write(to: folder.appending(path: "Audio/\(name)"))
                }
            }
            try container.mainContext.save()
        }
        defaults.set(true, forKey: "historyEnabled")
        defaults.set(true, forKey: "historyAudio")
    }

    /// Reads the store with the first schema only, as the previous version of zclack would.
    private func readFirstSchemaStore() throws -> [Saved] {
        try autoreleasepool {
            let container = try firstSchemaContainer(in: folder)
            let descriptor = FetchDescriptor<HistorySchemaV1.HistoryEntry>(
                sortBy: [SortDescriptor(\.date, order: .reverse)])
            return try container.mainContext.fetch(descriptor).map {
                Saved(id: $0.id, date: $0.date, text: $0.text, outcome: $0.outcome, duration: $0.duration,
                      refined: $0.refined, aiCleanup: $0.aiCleanup, audioFile: $0.audioFile)
            }
        }
    }

    private func expectEverything(in store: HistoryStore) throws {
        #expect(store.lastError == nil)
        #expect(store.items.map(\.id) == saved.map(\.id))
        for (item, entry) in zip(store.items, saved) {
            #expect(item.date == entry.date)
            #expect(item.text == entry.text)
            #expect(item.outcome.rawValue == entry.outcome)
            #expect(item.duration == entry.duration)
            #expect(item.refined == entry.refined)
            #expect(item.aiCleanup == entry.aiCleanup)
            #expect(item.hasAudio == (entry.audioFile != nil))
            #expect(item.audioExpires == nil)
            #expect(!item.audioCut)
            if let name = entry.audioFile {
                let url = try #require(store.audioURL(for: item))
                #expect(try Data(contentsOf: url) == Data(name.utf8))
            }
        }
    }

    @Test func aFirstSchemaStoreKeepsEveryEntryTextAndRecordingWithoutExpiry() throws {
        try writeFirstSchemaStore()
        #expect(HistoryUpgrade.isOutdated(storeURL))
        let store = HistoryStore(defaults: defaults, folder: folder)
        store.load(now: .distantFuture) // however much later
        try expectEverything(in: store)
        #expect(!HistoryUpgrade.isOutdated(storeURL))
        #expect(!FileManager.default.fileExists(atPath: upgradeFolder.path))
        // And it goes on working: saving, and reading again after a relaunch.
        #expect(store.record(.init(text: "After.", outcome: .pasted, duration: 1, refined: true, aiCleanup: false),
                             audio: nil))
        let relaunched = HistoryStore(defaults: defaults, folder: folder)
        relaunched.load()
        #expect(relaunched.items.map(\.text).dropFirst().elementsEqual(saved.map(\.text)))
    }

    /// zclack can stop without closing the store, leaving entries only in the -wal file.
    @Test func entriesStillInTheWriteAheadLogAreMigratedToo() throws {
        let source = root.appending(path: "open")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let container = try firstSchemaContainer(in: source)
        container.mainContext.insert(HistorySchemaV1.HistoryEntry(
            id: UUID(), date: Date(), text: "Only in the log.", outcome: "pasted", duration: 1,
            refined: false, aiCleanup: false, audioFile: nil))
        try container.mainContext.save()
        for name in try FileManager.default.contentsOfDirectory(atPath: source.path)
        where name.hasPrefix(HistoryStore.storeFileName) {
            try FileManager.default.copyItem(at: source.appending(path: name), to: folder.appending(path: name))
        }
        #expect(FileManager.default.fileExists(atPath: storeURL.path + "-wal"))
        let store = HistoryStore(defaults: defaults, folder: folder)
        store.load()
        #expect(store.items.map(\.text) == ["Only in the log."])
        withExtendedLifetime(container) {}
    }

    /// Fails after the copy has already been changed: the latest a migration can fail.
    private enum FailsAfterMigrating: SchemaMigrationPlan {
        struct Failure: Error {}
        static var schemas: [any VersionedSchema.Type] { HistoryMigrationPlan.schemas }
        static var stages: [MigrationStage] {
            [.custom(fromVersion: HistorySchemaV1.self, toVersion: HistorySchemaV2.self,
                     willMigrate: nil, didMigrate: { _ in throw Failure() })]
        }
    }

    private enum FailsBeforeMigrating: SchemaMigrationPlan {
        static var schemas: [any VersionedSchema.Type] { HistoryMigrationPlan.schemas }
        static var stages: [MigrationStage] {
            [.custom(fromVersion: HistorySchemaV1.self, toVersion: HistorySchemaV2.self,
                     willMigrate: { _ in throw FailsAfterMigrating.Failure() }, didMigrate: nil)]
        }
    }

    @Test(arguments: [false, true])
    func aFailedMigrationLeavesTheOldStoreAsItWas(afterMigrating: Bool) throws {
        try writeFirstSchemaStore()
        let plan: any SchemaMigrationPlan.Type = afterMigrating
            ? FailsAfterMigrating.self : FailsBeforeMigrating.self
        let store = HistoryStore(defaults: defaults, folder: folder, migrationPlan: plan)
        store.load()
        #expect(store.items.isEmpty)
        #expect(store.lastError?.hasPrefix("History could not be opened (") == true)
        #expect(store.hasData)
        // Nothing is saved over it, and turning history off keeps it.
        #expect(!store.record(.init(text: "No.", outcome: .pasted, duration: 1, refined: true, aiCleanup: false),
                              audio: [0.1]))
        store.setEnabled(false)
        #expect(!FileManager.default.fileExists(atPath: upgradeFolder.path))
        #expect(HistoryUpgrade.isOutdated(storeURL))
        #expect(try readFirstSchemaStore() == saved)
        for name in saved.compactMap(\.audioFile) {
            #expect(try Data(contentsOf: folder.appending(path: "Audio/\(name)")) == Data(name.utf8))
        }
        // A later version that can migrate it still finds everything.
        let fixed = HistoryStore(defaults: defaults, folder: folder)
        fixed.load()
        try expectEverything(in: fixed)
    }

    @Test func theCopyOfAnInterruptedUpdateIsRemoved() throws {
        try writeFirstSchemaStore()
        try FileManager.default.createDirectory(at: upgradeFolder, withIntermediateDirectories: true)
        try Data("half a copy".utf8).write(to: upgradeFolder.appending(path: HistoryStore.storeFileName))
        let store = HistoryStore(defaults: defaults, folder: folder)
        store.load()
        try expectEverything(in: store)
        #expect(!FileManager.default.fileExists(atPath: upgradeFolder.path))
    }
}
