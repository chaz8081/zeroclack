import Foundation
import SwiftData

/// The history store's first schema (ADR-015). A later change to `HistoryEntry` adds a
/// `HistorySchemaV2` and a stage to `HistoryMigrationPlan`, so saved history survives updates.
enum HistorySchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
    static var models: [any PersistentModel.Type] { [HistoryEntry.self] }

    /// One saved dictation (opt-in history, ADR-015). Deliberately minimal: no app name, window
    /// title or anything else about where the text went.
    @Model
    final class HistoryEntry {
        @Attribute(.unique) var id: UUID
        var date: Date
        /// The final text: what was inserted, copied or kept in the panel.
        var text: String
        /// `HistoryStore.Outcome`'s raw value.
        var outcome: String
        /// Seconds the microphone was on.
        var duration: Double
        /// Parakeet refined the dictation.
        var refined: Bool
        /// AI cleanup (Apple Intelligence) was on for the dictation.
        var aiCleanup: Bool
        /// The audio file's name in the store's Audio folder, when audio was saved.
        var audioFile: String?

        init(
            id: UUID, date: Date, text: String, outcome: String, duration: Double, refined: Bool,
            aiCleanup: Bool, audioFile: String?
        ) {
            self.id = id
            self.date = date
            self.text = text
            self.outcome = outcome
            self.duration = duration
            self.refined = refined
            self.aiCleanup = aiCleanup
            self.audioFile = audioFile
        }
    }
}

/// Adds what is needed to limit saved recordings (ADR-030): when a recording expires, and
/// whether it was cut.
enum HistorySchemaV2: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(2, 0, 0) }
    static var models: [any PersistentModel.Type] { [HistoryEntry.self] }

    /// One saved dictation (opt-in history, ADR-015). Deliberately minimal: no app name, window
    /// title or anything else about where the text went.
    @Model
    final class HistoryEntry {
        @Attribute(.unique) var id: UUID
        var date: Date
        /// The final text: what was inserted, copied or kept in the panel.
        var text: String
        /// `HistoryStore.Outcome`'s raw value.
        var outcome: String
        /// Seconds the microphone was on.
        var duration: Double
        /// Parakeet refined the dictation.
        var refined: Bool
        /// AI cleanup (Apple Intelligence) was on for the dictation.
        var aiCleanup: Bool
        /// The audio file's name in the store's Audio folder, when audio was saved.
        var audioFile: String?
        /// When the recording is deleted; nil: only when the user deletes it. Always nil for
        /// recordings saved before this schema.
        var audioExpires: Date?
        /// The recording holds only the beginning of the dictation.
        var audioCut: Bool = false

        init(
            id: UUID, date: Date, text: String, outcome: String, duration: Double, refined: Bool,
            aiCleanup: Bool, audioFile: String?, audioExpires: Date? = nil, audioCut: Bool = false
        ) {
            self.id = id
            self.date = date
            self.text = text
            self.outcome = outcome
            self.duration = duration
            self.refined = refined
            self.aiCleanup = aiCleanup
            self.audioFile = audioFile
            self.audioExpires = audioExpires
            self.audioCut = audioCut
        }
    }
}

/// The current entry type.
typealias HistoryEntry = HistorySchemaV2.HistoryEntry

/// How older history stores are brought up to date (by `HistoryUpgrade`, on a copy).
enum HistoryMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [HistorySchemaV1.self, HistorySchemaV2.self] }
    static var stages: [MigrationStage] {
        [.lightweight(fromVersion: HistorySchemaV1.self, toVersion: HistorySchemaV2.self)]
    }
}

/// A saved dictation as the UI shows it: a value, so a deleted entry can't be touched later.
struct HistoryItem: Identifiable, Equatable, Sendable {
    let id: UUID
    let date: Date
    let text: String
    let outcome: HistoryStore.Outcome
    let duration: TimeInterval
    let refined: Bool
    let aiCleanup: Bool
    let hasAudio: Bool
    /// When the recording is deleted; nil: it stays until the user deletes it.
    var audioExpires: Date?
    var audioCut = false
}
