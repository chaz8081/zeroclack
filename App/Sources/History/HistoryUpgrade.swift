import CoreData
import Foundation
import SQLite3
import SwiftData

/// Brings a store with an older schema up to date without risking it (ADR-030): a copy is
/// migrated, and only a finished copy takes the store's place. If anything fails, or zclack stops
/// half way, the old store or the finished copy is complete, and the next open goes on from it.
///
/// Replacing the store is not one step: it can stop with the old store gone and the new one half
/// written. So the finished copy first gets another name, `readyName`, and keeps it until the
/// store is whole. While that folder exists, it is the history.
@MainActor
enum HistoryUpgrade {
    /// The copy being made. Inside the history folder, like the two below, so it is excluded from
    /// backups and goes with Delete All.
    static let folderName = "Upgrade"
    /// The finished copy, from before the replacement until it succeeded.
    static let readyName = "Upgrade-ready"
    static let lockName = ".upgrade.lock"

    enum Failure: Error {
        case cannotLock
        case cannotCount
        /// The migrated copy has fewer entries than the store: it must not replace it.
        case entriesLost
    }

    /// The points where `Tests/upgrade-kill` kills the process.
    enum Step: String, CaseIterable {
        case locked, copied, migrated, ready, cleared, replaced, retired
    }

    static func run(in folder: URL, plan: any SchemaMigrationPlan.Type, reached: (Step) -> Void = { _ in }) throws {
        // Two copies of zclack can start together (Restart zclack). One at a time here, or one
        // removes the other's copy and an empty store replaces the history.
        let lock = open(folder.appending(path: lockName).path, O_CREAT | O_RDWR, 0o600)
        guard lock >= 0 else { throw Failure.cannotLock }
        defer { close(lock) } // also releases the lock
        guard flock(lock, LOCK_EX) == 0 else { throw Failure.cannotLock }
        reached(.locked)

        let store = folder.appending(path: HistoryStore.storeFileName)
        let staging = folder.appending(path: folderName, directoryHint: .isDirectory)
        let ready = folder.appending(path: readyName, directoryHint: .isDirectory)
        let manager = FileManager.default
        // A replacement that was interrupted: finish it before anything reads the store.
        if manager.fileExists(atPath: ready.path) { try replace(store, from: ready, via: staging, reached: reached) }
        // Left by an upgrade that stopped earlier: a second copy of the text, never needed again.
        if manager.fileExists(atPath: staging.path) { try manager.removeItem(at: staging) }
        guard isOutdated(store) else { return }

        guard let entries = entryCount(store) else { throw Failure.cannotCount }
        try manager.createDirectory(at: staging, withIntermediateDirectories: true)
        // After the rename below there is nothing here; before it, the copy is of no use.
        defer { try? manager.removeItem(at: staging) }
        let copy = staging.appending(path: HistoryStore.storeFileName)
        // Core Data's own copy, not a file copy: it includes what is still in the -wal file.
        try coordinator().replacePersistentStore(at: copy, withPersistentStoreFrom: store, type: .sqlite)
        reached(.copied)
        try autoreleasepool {
            let container = try ModelContainer(
                for: Schema(versionedSchema: HistorySchemaV2.self), migrationPlan: plan,
                configurations: [HistoryStore.configuration(in: staging)])
            // Reading every entry shows that the migrated copy is usable.
            let migrated = try ModelContext(container).fetch(FetchDescriptor<HistoryEntry>())
            guard migrated.count >= entries else { throw Failure.entriesLost }
        }
        reached(.migrated)
        try manager.moveItem(at: staging, to: ready) // one step: the copy is now the history
        reached(.ready)
        try replace(store, from: ready, via: staging, reached: reached)
        try? manager.removeItem(at: staging)
    }

    /// Puts the finished copy in the store's place. `ready` goes only after that succeeded, by
    /// taking the name `retired` in one step, so a half-removed copy is never replaced from.
    private static func replace(_ store: URL, from ready: URL, via retired: URL, reached: (Step) -> Void) throws {
        let manager = FileManager.default
        let copy = ready.appending(path: HistoryStore.storeFileName)
        // Never remove the store for a copy that is not there.
        guard entryCount(copy) != nil else { throw Failure.cannotCount }
        // What an interrupted replacement left may not be readable as a database.
        for suffix in ["", "-wal", "-shm"] where manager.fileExists(atPath: store.path + suffix) {
            try manager.removeItem(atPath: store.path + suffix)
        }
        reached(.cleared)
        try coordinator().replacePersistentStore(at: store, withPersistentStoreFrom: copy, type: .sqlite)
        reached(.replaced)
        if manager.fileExists(atPath: retired.path) { try manager.removeItem(at: retired) }
        try manager.moveItem(at: ready, to: retired)
        reached(.retired)
    }

    private static func coordinator() -> NSPersistentStoreCoordinator {
        NSPersistentStoreCoordinator(managedObjectModel: NSManagedObjectModel())
    }

    /// The entries in a store of either schema, or nil when it can't be read. Asked of SQLite,
    /// which needs no model and changes nothing.
    private static func entryCount(_ store: URL) -> Int? {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_open_v2(store.path, &database, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK,
              sqlite3_prepare_v2(database, "SELECT COUNT(*) FROM ZHISTORYENTRY", -1, &statement, nil) == SQLITE_OK,
              sqlite3_step(statement) == SQLITE_ROW
        else { return nil }
        return Int(sqlite3_column_int64(statement, 0))
    }

    /// A store this version has to migrate. False for no store, and for a file that can't be read:
    /// opening it reports that.
    static func isOutdated(_ store: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: store.path),
              let metadata = try? NSPersistentStoreCoordinator.metadataForPersistentStore(type: .sqlite, at: store),
              let versions = metadata[NSStoreModelVersionIdentifiersKey] as? [String]
        else { return false }
        return versions.contains("\(HistorySchemaV1.versionIdentifier)")
    }
}
