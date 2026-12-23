import AppKit
import ZclackCore

/// How often keys were released and mouse buttons pressed since login. Numbers only: macOS never
/// says which keys, and zclack doesn't ask.
struct InputCounts: Equatable {
    var keyReleases: UInt32 = 0
    var clicks: UInt32 = 0

    static func current() -> InputCounts {
        func count(_ type: CGEventType) -> UInt32 {
            CGEventSource.counterForEventType(.combinedSessionState, eventType: type)
        }
        return InputCounts(
            keyReleases: count(.keyUp),
            clicks: count(.leftMouseDown) &+ count(.rightMouseDown) &+ count(.otherMouseDown))
    }
}

/// Decides whether a dictation starts at the cursor the last one left behind, and joins it if so
/// (ADR-019, a trial, off by default). That is when the same app is in front and nothing was typed
/// or clicked since the last paste. zclack can't read the text around the cursor, so any doubt
/// means: paste as without this.
///
/// Key releases are counted, not presses, so that zclack's own keys are not mistaken for typing:
/// - the hotkey: when it is pressed, its own release has not happened yet;
/// - ⌘V: the count is read `settleTime` after sending it, with its release already in it (or not,
///   if macOS doesn't count it; both work).
@MainActor
final class DictationJoiner {
    /// Off: nothing is counted or remembered.
    var isEnabled = false {
        didSet { if !isEnabled { forget() } }
    }

    static let settleTime: Duration = .milliseconds(150)
    /// After this long the user has probably moved on, even without a key or click.
    static let maxAge: Duration = .seconds(300)

    private struct Paste {
        /// All that is kept of the pasted text.
        var ending: DictationJoin.Ending
        var app: pid_t
        var counts: InputCounts
        var time: ContinuousClock.Instant
    }

    /// The last paste, once settled.
    private var last: Paste?
    /// The paste the current dictation follows directly, and how many key releases since then
    /// belong to its hotkey presses.
    private var following: (paste: Paste, hotkeyReleases: UInt32)?
    private var settling: Task<Void, Never>?

    private let counts: @MainActor () -> InputCounts
    private let frontApp: @MainActor () -> pid_t?
    private let now: @MainActor () -> ContinuousClock.Instant
    private let settle: @MainActor () async -> Void

    init(
        counts: @escaping @MainActor () -> InputCounts = InputCounts.current,
        frontApp: @escaping @MainActor () -> pid_t? = { NSWorkspace.shared.frontmostApplication?.processIdentifier },
        now: @escaping @MainActor () -> ContinuousClock.Instant = { ContinuousClock.now },
        settle: @escaping @MainActor () async -> Void = { try? await Task.sleep(for: DictationJoiner.settleTime) }
    ) {
        self.counts = counts
        self.frontApp = frontApp
        self.now = now
        self.settle = settle
    }

    /// The counts right now, to read as soon as the hotkey is pressed; nil while this is off.
    func currentCounts() -> InputCounts? { isEnabled ? counts() : nil }

    /// A dictation started; `counts` were read when it was asked for. `hotkeyPresses`: how many
    /// presses start and stop it (1 for hold to talk, 2 for press to toggle). When it is started
    /// from the menu, the click there counts like any other, so it is not joined.
    func dictationStarted(at counts: InputCounts?, hotkeyPresses: UInt32) {
        settling?.cancel() // too soon after the paste to tell its keys from the user's
        settling = nil
        following = nil
        guard isEnabled, let last, counts == last.counts, frontApp() == last.app, now() - last.time < Self.maxAge
        else { return }
        following = (last, hotkeyPresses)
    }

    /// `text` as it should be pasted now.
    func joined(_ text: String) -> String {
        guard isEnabled, let (paste, hotkeyReleases) = following, frontApp() == paste.app else { return text }
        let now = counts()
        guard now.clicks == paste.counts.clicks, now.keyReleases &- paste.counts.keyReleases <= hotkeyReleases
        else { return text }
        return DictationJoin.joined(text, after: paste.ending)
    }

    /// Sends the paste of `text` and remembers how it ended, for the next dictation.
    func paste(_ text: String, send: () -> Void) {
        forget()
        guard isEnabled, let app = frontApp() else { return send() }
        let before = counts()
        send()
        let ending = DictationJoin.ending(of: text)
        settling = Task {
            await settle()
            guard !Task.isCancelled else { return }
            settling = nil
            let after = counts()
            // More than the one release of ⌘V, or a click: the user was quicker.
            guard after.clicks == before.clicks, after.keyReleases &- before.keyReleases <= 1, frontApp() == app
            else { return }
            last = Paste(ending: ending, app: app, counts: after, time: now())
        }
    }

    /// The text went somewhere else than the cursor, or the feature was turned off.
    func forget() {
        settling?.cancel()
        settling = nil
        last = nil
        following = nil
    }

    /// Waits until the last paste is settled (for tests).
    func waitUntilSettled() async { await settling?.value }
}
