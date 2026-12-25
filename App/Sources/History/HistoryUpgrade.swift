import CoreData
import Foundation
import SwiftData

/// Brings a store with an older schema up to date without risking it (ADR-030): a copy is
/// migrated, and only a finished copy takes the store's place. If anything fails, or zclack stops
/// half way, the old store is still there as it was.
@MainActor
enum HistoryUpgrade {
    /// Inside the history folder, so it is excluded from backups and goes with Delete All.
    static let folderName = "Upgrade"

    static func run(in folder: URL, plan: any SchemaMigrationPlan.Type) throws {
        let store = folder.appending(path: HistoryStore.storeFileName)
        let staging = folder.appending(path: folderName, directoryHint: .isDirectory)
        let manager = FileManager.default
        // Left by an upgrade that was interrupted: a second copy of the text, never needed again.
        if manager.fileExists(atPath: staging.path) { try manager.removeItem(at: staging) }
        guard isOutdated(store) else { return }

        try manager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: staging) }
        let copy = staging.appending(path: HistoryStore.storeFileName)
        // Core Data's own copy and replace, not file copies: they include what is still in the
        // -wal file, and replacing is one SQLite transaction.
        let files = NSPersistentStoreCoordinator(managedObjectModel: NSManagedObjectModel())
        try files.replacePersistentStore(at: copy, withPersistentStoreFrom: store, type: .sqlite)
        try autoreleasepool {
            let container = try ModelContainer(
                for: Schema(versionedSchema: HistorySchemaV2.self), migrationPlan: plan,
                configurations: [HistoryStore.configuration(in: staging)])
            // Reading every entry shows that the migrated copy is usable.
            _ = try ModelContext(container).fetch(FetchDescriptor<HistoryEntry>())
        }
        try files.replacePersistentStore(at: store, withPersistentStoreFrom: copy, type: .sqlite)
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
