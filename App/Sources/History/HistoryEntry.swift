import Foundation
import SwiftData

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
}
