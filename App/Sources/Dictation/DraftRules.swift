import Foundation

/// What the draft should hold, as pure logic (ADR-029).
///
/// The draft holds everything that a crash would lose and that may be written: the unpasted text
/// waiting in the panel, then the dictation being spoken, in one text. So one file is enough. Each
/// part goes on its own: the dictation when it is pasted or copied, the waiting text on Copy or
/// Dismiss. A dictation during which a password field was active is never part of it.
struct DraftRules {
    /// The least time between two writes of text being spoken. Everything else is written at once.
    static let interval: Duration = .seconds(2)

    /// How a dictation ended.
    enum Outcome: Equatable {
        /// Pasted, or copied for the user to paste.
        case delivered
        /// Not pasted: its text waits in the panel (ADR-025).
        case waiting(String)
        /// A password field blocked it.
        case blocked
        /// No words, or ended without inserting anything.
        case nothing
    }

    enum Event: Equatable {
        case began(secure: Bool)
        /// The text so far. `secure` is whether a password field is active now.
        case heard(String, secure: Bool)
        case ended(Outcome, secure: Bool)
        /// Copy or Dismiss of the waiting text.
        case discarded
        /// One of the waiting texts was pasted after all (ADR-027).
        case taken(String)
        /// A draft from before is offered in the panel again.
        case restored(DraftRecord)
        case switchedOff
        /// The last write did not happen, so the file may hold something older.
        case writeFailed
    }

    enum Effect: Equatable {
        case none
        case write(DraftRecord)
        /// A write that takes text out: if it fails, the file must go instead.
        case replace(DraftRecord)
        case remove
    }

    private struct Dictation {
        var text = ""
        /// A password field was active at some time: this dictation is never written.
        var isBlocked: Bool
    }

    private var waiting: DraftRecord?
    private var current: Dictation?
    private var written: String?
    private var lastWrite: Duration?
    private var isUnsure = false

    /// Whether the draft has what quitting now would lose: the dictation being spoken, if there
    /// is one, and all of the panel's unpasted text.
    func keeps(dictation: Bool, unpasted: String?) -> Bool {
        if dictation, current?.isBlocked != false { return false }
        return unpasted == nil || unpasted == waiting?.text
    }

    /// Whether text being spoken would be written now; if not, there is no need to read it.
    func wantsText(at now: Duration) -> Bool {
        guard let current, !current.isBlocked else { return false }
        guard let lastWrite else { return true }
        return now - lastWrite >= Self.interval
    }

    mutating func handle(_ event: Event, at now: Duration, date: Date) -> Effect {
        switch event {
        case .began(let secure):
            current = Dictation(isBlocked: secure)
            return .none
        case .heard(let text, let secure):
            guard current != nil else { return .none }
            if secure {
                current = Dictation(isBlocked: true)
                return update(at: now, date: date, takingOut: true)
            }
            guard wantsText(at: now) else { return .none }
            current?.text = text
            return update(at: now, date: date, takingOut: false)
        case .ended(let outcome, let secure):
            guard let ended = current else { return .none }
            current = nil
            var takesOut = true
            if case .waiting(let text) = outcome, !secure, !ended.isBlocked, let text = Self.words(text) {
                waiting = DraftRecord(text: Self.joined(waiting?.text, text), date: date)
                takesOut = false
            }
            return update(at: now, date: date, takingOut: takesOut)
        case .discarded:
            waiting = nil
            return update(at: now, date: date, takingOut: true)
        case .taken(let text):
            // The panel's other texts are not asked for: one may come from a password field.
            waiting = waiting.flatMap { record in
                Self.without(text, in: record.text).map { DraftRecord(text: $0, date: record.date) }
            }
            return update(at: now, date: date, takingOut: true)
        case .restored(let record):
            waiting = record
            written = record.text
            return .none
        case .switchedOff:
            self = DraftRules()
            return .remove
        case .writeFailed:
            isUnsure = true
            return .none
        }
    }

    private mutating func update(at now: Duration, date: Date, takingOut: Bool) -> Effect {
        let spoken = current.flatMap { Self.words($0.text) }
        let text = spoken.map { Self.joined(waiting?.text, $0) } ?? waiting?.text
        guard isUnsure || text != written else { return .none }
        isUnsure = false
        written = text
        guard let text else { return .remove }
        lastWrite = now
        // Without spoken words the draft is the waiting text, and keeps that text's time.
        let record = DraftRecord(text: text, date: spoken == nil ? waiting?.date ?? date : date)
        return takingOut ? .replace(record) : .write(record)
    }

    private static func words(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// As the panel joins unpasted texts (`AppModel.present`).
    private static func joined(_ earlier: String?, _ later: String) -> String {
        [earlier, later].compactMap(\.self).joined(separator: "\n\n")
    }

    /// `text` without its last part that is `part`, as `joined` put them together; nil if nothing is
    /// left. Unchanged if `part` is not in it.
    private static func without(_ part: String, in text: String) -> String? {
        let framed = "\n\n" + text + "\n\n"
        guard let range = framed.range(of: "\n\n" + part + "\n\n", options: .backwards) else { return text }
        return words(framed.replacingCharacters(in: range, with: "\n\n"))
    }
}
