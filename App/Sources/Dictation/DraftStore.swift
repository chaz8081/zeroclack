import Foundation
import Observation
import Synchronization
import ZclackCore

/// Opt-in draft of the text that a crash would lose (ADR-029). Off by default, and while it is off
/// nothing of it is on disk.
///
/// `DraftRules` decides what the file holds, `DraftDisk` writes it. Writes of text being spoken
/// happen off the main thread. Everything that takes text out has happened when the call returns.
@MainActor
@Observable
final class DraftStore {
    /// Settings › Privacy. Off by default.
    private(set) var isEnabled: Bool

    let folder: URL
    private let defaults: UserDefaults
    @ObservationIgnored private var rules = DraftRules()
    @ObservationIgnored private let disk: DraftDisk
    @ObservationIgnored private let queue = DispatchQueue(label: "dev.zclack.app.draft", qos: .utility)
    @ObservationIgnored private let failed = FailedWrite()
    /// Time since a fixed point, for the pause between writes; faked in tests.
    @ObservationIgnored private let now: @MainActor () -> Duration

    private static let enabledKey = "draftEnabled"
    /// How often `watch` looks. Writes are further apart (`DraftRules.interval`); the looks are
    /// for a password field, which may be active only briefly.
    static let lookInterval: Duration = .milliseconds(100)

    /// `Draft.noindex` in the app's Application Support, inside the sandbox container.
    static var defaultFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "Draft.noindex", directoryHint: .isDirectory)
    }

    init(defaults: UserDefaults, folder: URL = DraftStore.defaultFolder, now: (@MainActor () -> Duration)? = nil) {
        self.defaults = defaults
        self.folder = folder
        disk = DraftDisk(folder: folder)
        isEnabled = defaults.bool(forKey: Self.enabledKey)
        let start = ContinuousClock.now
        self.now = now ?? { start.duration(to: .now) }
    }

    /// On applies from the next dictation: whether a password field was active earlier in this one
    /// is not known. Off removes the draft at once.
    func setEnabled(_ on: Bool) {
        isEnabled = on
        defaults.set(on, forKey: Self.enabledKey)
        guard !on else { return }
        _ = rules.handle(.switchedOff, at: now(), date: Date())
        queue.sync { disk.wipe() }
    }

    /// Read from the preferences each time: another running copy may have turned it off.
    private var mayWrite: Bool { isEnabled && defaults.bool(forKey: Self.enabledKey) }

    /// At launch: the draft from before, which zclack offers in the panel. It stays on disk until
    /// `discard()`. Call before the first dictation.
    func previous() -> DraftRecord? {
        guard mayWrite else {
            queue.sync { disk.wipeIfFree() }
            return nil
        }
        guard let record = queue.sync(execute: { disk.read() }) else { return nil }
        _ = rules.handle(.restored(record), at: now(), date: record.date)
        return record
    }

    /// A dictation started.
    func begin(isSecureInputActive: Bool) {
        guard mayWrite else { return }
        send(.began(secure: isSecureInputActive))
    }

    /// The text so far. `text` is read only when it is about to be written.
    func update(isSecureInputActive: Bool, text: () -> String) {
        guard mayWrite, isSecureInputActive || rules.wantsText(at: now()) else { return }
        // Read before writing: a password field seen now takes this text with it.
        send(.heard(isSecureInputActive ? "" : text(), secure: isSecureInputActive), inBackground: !isSecureInputActive)
    }

    /// The dictation ended. After `.delivered` its text is gone from disk when this returns.
    func finish(_ outcome: DraftRules.Outcome, isSecureInputActive: Bool) {
        guard mayWrite else { return }
        send(.ended(outcome, secure: isSecureInputActive))
    }

    /// Copy or Dismiss of the text waiting in the panel.
    func discard() {
        guard mayWrite else { return }
        send(.discarded)
    }

    /// Something read a waiting text after all (ADR-027).
    func taken(_ text: String) {
        guard mayWrite else { return }
        send(.taken(text))
    }

    /// Whether quitting now loses nothing of what the panel and the dictation hold, apart from
    /// words still being recognized (`QuitWarning`).
    func keeps(dictation: Bool, unpasted: String?) -> Bool {
        guard mayWrite else { return false }
        flush()
        return !failed.isSet && rules.keeps(dictation: dictation, unpasted: unpasted)
    }

    /// Feeds the store while a dictation runs; cancel it once the dictation has ended, then call
    /// `finish`. `sleep` is faked in tests.
    func watch(
        sleep: @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        isSecureInputActive: @MainActor () -> Bool,
        text: @MainActor () -> String
    ) async {
        while !Task.isCancelled {
            update(isSecureInputActive: isSecureInputActive(), text: text)
            do { try await sleep(Self.lookInterval) } catch { return }
        }
    }

    /// Waits for writes still on their way (tests).
    func flush() {
        queue.sync {}
    }

    private func send(_ event: DraftRules.Event, inBackground: Bool = false) {
        if failed.take() { _ = rules.handle(.writeFailed, at: now(), date: Date()) }
        let effect = rules.handle(event, at: now(), date: Date())
        guard effect != .none else { return }
        let work: @Sendable () -> Void = { [disk, failed] in
            switch effect {
            case .none: break
            case .remove: disk.remove()
            case .write(let record):
                if !disk.write(record) { failed.set() }
            case .replace(let record):
                if !disk.write(record) {
                    disk.remove()
                    failed.set()
                }
            }
        }
        if inBackground { queue.async(execute: work) } else { queue.sync(execute: work) }
    }
}

/// Set on the writing queue, taken on the main actor.
private final class FailedWrite: Sendable {
    private let value = Mutex(false)
    func set() { value.withLock { $0 = true } }
    var isSet: Bool { value.withLock { $0 } }
    func take() -> Bool {
        value.withLock { failed in
            defer { failed = false }
            return failed
        }
    }
}

extension DraftRules.Outcome {
    /// As `PanelReport` shows it: text that stays in the panel is waiting.
    init(_ result: DictationResult) {
        switch result.outcome {
        case .pasted, .copiedOnly, .appNotAllowed: self = .delivered
        case .notTaken: self = .waiting(result.text)
        case .blockedBySecureInput: self = .blocked
        case nil: self = result.failure != nil && !result.text.isEmpty ? .waiting(result.text) : .nothing
        }
    }
}

/// What the interface says about the draft.
enum DraftText {
    static let switchName = "Keep a draft while you speak"
    static let switchNote = "Saves your words on this Mac while you dictate, so that a crash does not lose them. "
        + "The draft is one unencrypted file in zclack's own storage, left out of backups and Spotlight. "
        + "It is removed when the text is pasted or copied, or when you copy or dismiss it in the panel. "
        + "A dictation during which a password field is active leaves no draft. Off by default."

    /// The panel's message at launch.
    static func recovered(_ date: Date) -> String {
        "zclack stopped before this text was pasted. Saved \(date.formatted(date: .abbreviated, time: .shortened))."
    }
}
