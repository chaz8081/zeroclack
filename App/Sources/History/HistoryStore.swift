import Foundation
import Observation
import SwiftData
import ZclackAudio

/// Opt-in local history (spec §5.1, ADR-015). Off by default; audio only behind a second switch.
///
/// Everything lives in one folder in the app's Application Support (inside the sandbox
/// container): the SwiftData store (CloudKit off) and an Audio folder of WAV files. The folder is
/// excluded from backups and kept out of Spotlight. Nothing here touches the network.
/// Deleting removes entries and files at once. "Delete all", turning history off with Delete,
/// deleting the last entry and turning history off with nothing saved remove the whole folder,
/// database files included, so no store is left behind without entries to show for it.
@MainActor
@Observable
final class HistoryStore {
    enum Outcome: String, Sendable {
        /// Pasted into the app in front.
        case pasted
        /// Left on the clipboard for the user to paste (copy-only mode).
        case copied
        /// Not inserted: the text stayed in the panel (the engine failed while listening).
        case kept
    }

    /// What is saved about one dictation.
    struct Record {
        var text: String
        var outcome: Outcome
        var duration: TimeInterval
        var refined: Bool
        var aiCleanup: Bool
        var date = Date()
        /// The audio holds only the beginning of the dictation.
        var audioCut = false
    }

    /// How long a recording is kept while `recordingsExpire` is on.
    static let recordingLifetime: TimeInterval = 30 * 24 * 60 * 60

    /// Saving dictations is on (Settings › Privacy). Off by default.
    private(set) var isEnabled: Bool
    /// Saving each dictation's audio is on too. Off by default; only with history on.
    private(set) var savesAudio: Bool
    /// Recordings made from now on are deleted after 30 days. On by default (ADR-030).
    private(set) var recordingsExpire: Bool
    /// Saved dictations, newest first. Empty until `load()` (or the first save).
    private(set) var items: [HistoryItem] = []
    /// The history folder exists: there is something to delete, even if the store can't be read.
    private(set) var hasData: Bool
    /// Why the store could not be opened or written, for Settings: a fixed message and the
    /// error's domain and code only, never the error's text (which can hold paths or contents).
    private(set) var lastError: String?

    var hasEntries: Bool { !items.isEmpty }

    /// The history folder: the store file, its SQLite companions, and Audio/.
    let folder: URL
    private let defaults: UserDefaults
    @ObservationIgnored private var container: ModelContainer?
    private let migrationPlan: any SchemaMigrationPlan.Type
    @ObservationIgnored private let log: ErrorLog

    static let storeFileName = "History.store"
    private static let audioFolderName = "Audio"
    /// Recordings found beside a history without entries: kept, for the user to look at.
    static let setAsideFolderName = "Audio set aside"
    private static let enabledKey = "historyEnabled"
    private static let audioKey = "historyAudio"
    private static let expiryKey = "historyAudioExpires"

    /// `History.noindex` in the app's Application Support. Sandboxed, that is
    /// ~/Library/Containers/dev.zclack.app/Data/Library/Application Support. The `.noindex`
    /// suffix keeps Spotlight out of it.
    static var defaultFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "History.noindex", directoryHint: .isDirectory)
    }

    /// The store's configuration: a file in `folder`, never synced (CloudKit off explicitly,
    /// no app group).
    static func configuration(in folder: URL) -> ModelConfiguration {
        ModelConfiguration(
            "History", schema: Schema(versionedSchema: HistorySchemaV2.self),
            url: folder.appending(path: storeFileName), allowsSave: true, cloudKitDatabase: .none)
    }

    /// Reads only the switches; the store is opened by `load()` or the first save.
    init(
        defaults: UserDefaults, folder: URL = HistoryStore.defaultFolder,
        migrationPlan: any SchemaMigrationPlan.Type = HistoryMigrationPlan.self, log: ErrorLog = .shared
    ) {
        self.log = log
        self.migrationPlan = migrationPlan
        recordingsExpire = defaults.object(forKey: Self.expiryKey) as? Bool ?? true
        self.defaults = defaults
        self.folder = folder
        let enabled = defaults.bool(forKey: Self.enabledKey)
        isEnabled = enabled
        savesAudio = enabled && defaults.bool(forKey: Self.audioKey)
        hasData = FileManager.default.fileExists(atPath: folder.path)
    }

    private var audioFolder: URL { folder.appending(path: Self.audioFolderName, directoryHint: .isDirectory) }

    // MARK: Switches

    /// Turns history on or off. Off also turns audio off. With `deletingExisting`, or when
    /// nothing is saved, it removes the whole folder. A store that can't be read is kept (it
    /// may hold entries); Delete All still removes it.
    func setEnabled(_ on: Bool, deletingExisting: Bool = false) {
        isEnabled = on
        defaults.set(on, forKey: Self.enabledKey)
        if on {
            load()
            return
        }
        setAudio(false)
        let setAside = FileManager.default.fileExists(atPath: folder.appending(path: Self.setAsideFolderName).path)
        if deletingExisting || (hasData && !setAside && entryCount() == 0) { deleteAll() }
    }

    /// Turns audio saving on or off. Ignored (stays off) while history is off.
    func setSavesAudio(_ on: Bool) {
        setAudio(on && isEnabled)
    }

    /// Off: zclack deletes nothing by itself any more, so every saved recording loses its expiry
    /// date. On again: only recordings made from then on get one.
    func setRecordingsExpire(_ on: Bool) {
        // Also when turning on: a date that could not be removed must not come back to life.
        let cleared = removeExpiryDates()
        guard cleared || !on else { return }
        recordingsExpire = on
        defaults.set(on, forKey: Self.expiryKey)
    }

    private func setAudio(_ on: Bool) {
        savesAudio = on
        defaults.set(on, forKey: Self.audioKey)
    }

    // MARK: Reading

    /// Opens the store and reads the entries, if a history folder exists. Creates nothing when
    /// history was never used. Also removes recordings no entry refers to (left by a crash or a
    /// failed save), and recordings that have expired by `now`.
    func load(now: Date = Date()) {
        hasData = FileManager.default.fileExists(atPath: folder.path)
        guard isEnabled || hasData else {
            items = []
            return
        }
        guard let context = openContext() else { return }
        do {
            let descriptor = FetchDescriptor<HistoryEntry>(sortBy: [SortDescriptor(\.date, order: .reverse)])
            let entries = try context.fetch(descriptor)
            removeExpiredRecordings(entries, in: context, now: now)
            items = entries.map(Self.item)
            removeStrayRecordings(keeping: Set(entries.compactMap(\.audioFile)))
        } catch {
            lastError = report("History could not be read", error)
        }
    }

    /// Entries whose text contains `query` (case- and diacritic-insensitive); all for a blank query.
    func items(matching query: String) -> [HistoryItem] {
        let term = HistorySearch.term(query)
        guard !term.isEmpty else { return items }
        return items.filter { HistorySearch.text($0.text, contains: term) }
    }

    /// The entry's audio file, if it has one.
    func audioURL(for item: HistoryItem) -> URL? {
        guard let entry = entry(item.id), let name = entry.audioFile else { return nil }
        return audioFolder.appending(path: name)
    }

    // MARK: Saving

    /// Saves a dictation, only while history is on and only if it has text. `audio` (16 kHz mono
    /// samples) is written only while audio saving is on too. Also removes recordings that have
    /// expired by `now`, because zclack can run for weeks without loading history again. Returns
    /// whether it was saved.
    @discardableResult
    func record(_ record: Record, audio: [Float]?, now: Date = Date()) -> Bool {
        let text = record.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isEnabled, !text.isEmpty, let context = openContext() else { return false }
        let id = UUID()
        var audioFile: String?
        if savesAudio, let audio, !audio.isEmpty {
            let name = "\(id.uuidString).wav"
            do {
                try AudioFileLoader.writeWAV(samples: audio, to: audioFolder.appending(path: name))
                audioFile = name
            } catch {
                removeAudio(named: name) // a partly written file
                lastError = report("The recording could not be saved", error)
            }
        }
        let entry = HistoryEntry(
            id: id, date: record.date, text: text, outcome: record.outcome.rawValue, duration: record.duration,
            refined: record.refined, aiCleanup: record.aiCleanup, audioFile: audioFile,
            audioExpires: audioFile != nil && recordingsExpire
                ? record.date.addingTimeInterval(Self.recordingLifetime) : nil,
            audioCut: audioFile != nil && record.audioCut)
        context.insert(entry)
        do {
            try context.save()
        } catch {
            context.delete(entry)
            removeAudio(named: audioFile)
            lastError = report("The dictation could not be saved to history", error)
            return false
        }
        let item = Self.item(entry)
        let index = items.firstIndex { $0.date <= item.date } ?? items.endIndex
        items.insert(item, at: index)
        let expiring = FetchDescriptor<HistoryEntry>(predicate: #Predicate { $0.audioExpires != nil })
        removeExpiredRecordings((try? context.fetch(expiring)) ?? [], in: context, now: now)
        return true
    }

    // MARK: Deleting

    /// Deletes one entry and its audio file, at once (no trash). The last entry takes the whole
    /// folder with it.
    func delete(_ id: UUID) {
        guard let context = openContext(), let entry = entry(id) else { return }
        let audioFile = entry.audioFile
        context.delete(entry)
        do {
            try context.save()
        } catch {
            lastError = report("The entry could not be deleted", error)
            return
        }
        removeAudio(named: audioFile)
        items.removeAll { $0.id == id }
        if entryCount() == 0 { deleteAll() }
    }

    /// Deletes one entry's audio file and keeps its text.
    func deleteAudio(_ id: UUID) {
        guard let context = openContext(), let entry = entry(id), let name = entry.audioFile else { return }
        entry.audioFile = nil
        entry.audioExpires = nil
        do {
            try context.save()
        } catch {
            lastError = report("The recording could not be deleted", error)
            return
        }
        removeAudio(named: name)
        refresh(entry)
    }

    /// Keeps one entry's recording until the user deletes it.
    func keepRecording(_ id: UUID) {
        guard let context = openContext(), let entry = entry(id), entry.audioExpires != nil else { return }
        entry.audioExpires = nil
        do {
            try context.save()
        } catch {
            context.rollback()
            lastError = report("The recording could not be marked to keep", error)
            return
        }
        refresh(entry)
    }

    /// Deletes every entry and recording: closes the store and removes the whole folder, so no
    /// database page or log file keeps old text. Works on a store that can't be opened too.
    /// History stays on or off as it was.
    func deleteAll() {
        if let context = container?.mainContext {
            try? context.delete(model: HistoryEntry.self)
            try? context.save()
        }
        container = nil
        items = []
        do {
            if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
            lastError = nil
        } catch {
            lastError = report("The history folder could not be deleted", error)
        }
        hasData = FileManager.default.fileExists(atPath: folder.path)
    }

    // MARK: Private

    /// The store's context, opening it (and creating the folder) if needed.
    private func openContext() -> ModelContext? {
        if let container { return container.mainContext }
        do {
            try prepareFolder()
            try HistoryUpgrade.run(in: folder, plan: migrationPlan)
            let container = try ModelContainer(
                for: Schema(versionedSchema: HistorySchemaV2.self), migrationPlan: migrationPlan,
                configurations: [Self.configuration(in: folder)])
            self.container = container
            lastError = nil
            return container.mainContext
        } catch {
            hasData = FileManager.default.fileExists(atPath: folder.path)
            lastError = report("History could not be opened", error)
            return nil
        }
    }

    /// Creates the folder and marks it: excluded from backup (Time Machine skips it and all it
    /// holds), and kept out of Spotlight (the `.noindex` name, plus a `.metadata_never_index`
    /// marker). Re-applied on every open.
    private func prepareFolder() throws {
        let manager = FileManager.default
        try manager.createDirectory(at: audioFolder, withIntermediateDirectories: true)
        hasData = true
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var url = folder
        try url.setResourceValues(values)
        let marker = folder.appending(path: ".metadata_never_index")
        if !manager.fileExists(atPath: marker.path) {
            _ = manager.createFile(atPath: marker.path, contents: Data())
        }
    }

    /// The number of saved entries, or nil when the store can't be read.
    private func entryCount() -> Int? {
        guard let context = openContext() else { return nil }
        return try? context.fetchCount(FetchDescriptor<HistoryEntry>())
    }

    private func entry(_ id: UUID) -> HistoryEntry? {
        guard let context = openContext() else { return nil }
        var descriptor = FetchDescriptor<HistoryEntry>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    /// Deletes the recordings among `entries` that have expired, and never their text. The files
    /// go only after the entries are saved without them.
    private func removeExpiredRecordings(_ entries: [HistoryEntry], in context: ModelContext, now: Date) {
        guard recordingsExpire else { return }
        let expired = entries.filter { $0.audioExpires.map { $0 <= now } ?? false }
        guard !expired.isEmpty else { return }
        let names = expired.compactMap(\.audioFile)
        for entry in expired {
            entry.audioFile = nil
            entry.audioExpires = nil
        }
        do {
            try context.save()
        } catch {
            context.rollback()
            lastError = report("Old recordings could not be deleted", error)
            return
        }
        for name in names { removeAudio(named: name) }
        for entry in expired { refresh(entry) }
    }

    /// Returns false when the dates could not be removed.
    private func removeExpiryDates() -> Bool {
        guard FileManager.default.fileExists(atPath: folder.path) else { return true }
        guard let context = openContext() else { return false }
        do {
            let expiring = FetchDescriptor<HistoryEntry>(predicate: #Predicate { $0.audioExpires != nil })
            let entries = try context.fetch(expiring)
            for entry in entries { entry.audioExpires = nil }
            try context.save()
            for entry in entries { refresh(entry) }
            return true
        } catch {
            context.rollback()
            lastError = report("The recordings could not be marked to keep", error)
            return false
        }
    }

    private func refresh(_ entry: HistoryEntry) {
        if let index = items.firstIndex(where: { $0.id == entry.id }) { items[index] = Self.item(entry) }
    }

    private func removeAudio(named name: String?) {
        guard let name else { return }
        try? FileManager.default.removeItem(at: audioFolder.appending(path: name))
    }

    private func removeStrayRecordings(keeping referenced: Set<String>) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: audioFolder.path)) ?? []
        // No entries at all but recordings: the history may have been lost, and then these are
        // all that is left of it.
        if items.isEmpty, !names.isEmpty { return setAside(names) }
        for name in names where !referenced.contains(name) { removeAudio(named: name) }
    }

    private func setAside(_ names: [String]) {
        let aside = folder.appending(path: Self.setAsideFolderName, directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(at: aside, withIntermediateDirectories: true)
            for name in names {
                try FileManager.default.moveItem(
                    at: audioFolder.appending(path: name), to: aside.appending(path: name))
            }
            lastError = "History has no entries, but there were recordings. They are kept in the history "
                + "folder, in “\(Self.setAsideFolderName)”."
        } catch {
            lastError = report("Recordings without an entry could not be set aside", error)
        }
    }

    /// Logs the failure, and returns a fixed message with the error's domain and code, e.g.
    /// "… (NSCocoaErrorDomain 516)."
    private func report(_ what: String, _ error: any Error) -> String {
        log.record(error, at: .history)
        let error = error as NSError
        return "\(what) (\(error.domain) \(error.code))."
    }

    private static func item(_ entry: HistoryEntry) -> HistoryItem {
        HistoryItem(
            id: entry.id, date: entry.date, text: entry.text, outcome: Outcome(rawValue: entry.outcome) ?? .pasted,
            duration: entry.duration, refined: entry.refined, aiCleanup: entry.aiCleanup,
            hasAudio: entry.audioFile != nil, audioExpires: entry.audioExpires, audioCut: entry.audioCut)
    }
}
