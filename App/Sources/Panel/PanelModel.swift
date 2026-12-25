import Observation
import ZclackCore

/// What the dictation panel shows and for how long. It also keeps the text that was not pasted,
/// until Copy or Dismiss (ADR-025), and tells VoiceOver how a dictation went.
@MainActor
@Observable
final class PanelModel {
    enum State: Equatable {
        case hidden
        case listening
        case finishing
        /// Something read the text after ⌘V (ADR-027).
        case pasted
        /// The dictation ended without any words.
        case nothingHeard
        /// A short message; hides by itself.
        case notice(String)
        /// Text was not pasted: it stays in the panel with Copy and Dismiss.
        case kept(String)
    }

    private(set) var state: State = .hidden
    /// Texts that were neither pasted nor copied, oldest first. Each may be nowhere else, so it stays
    /// until Copy or Dismiss: a new dictation only covers it, and the panel shows it again afterwards.
    private var unpasted: [(text: String, mayStillBeTaken: Bool)] = []
    /// All of them.
    var unpastedText: String? { unpasted.isEmpty ? nil : unpasted.map(\.text).joined(separator: "\n\n") }
    /// The panel offers to have macOS ask about this app, because it may be why the text did not
    /// arrive.
    private(set) var askableApp: PasteTarget?
    static let earlierTextMessage = "Your earlier text is still here. It was not pasted."
    /// How long the current message stays before hiding by itself; nil if it stays.
    @ObservationIgnored private(set) var autoHideDelay: Duration?

    /// Builds the panel's window; set by the owner.
    @ObservationIgnored var makeWindow: @MainActor () -> (any DictationPanelPresenting)? = { nil }
    /// Copy or Dismiss cleared the unpasted text; set by the owner.
    @ObservationIgnored var onUnpastedTextDiscarded: @MainActor () -> Void = {}

    private let session: DictationSession
    private let system: SystemCalls
    @ObservationIgnored private var window: (any DictationPanelPresenting)?
    @ObservationIgnored private var hideTask: Task<Void, Never>?

    init(session: DictationSession, system: SystemCalls) {
        self.session = session
        self.system = system
    }

    /// The text in the panel: the unpasted text, or else the current or latest dictation.
    var snapshot: TranscriptSnapshot {
        guard showsUnpastedText, let unpastedText else { return session.snapshot }
        return TranscriptSnapshot(runs: [.init(text: unpastedText, style: .confirmed)])
    }

    var hasUnpastedText: Bool { !unpasted.isEmpty }

    /// The panel shows the unpasted text now, not text zclack copied (that hides by itself).
    private var showsUnpastedText: Bool {
        if case .kept = state { return hasUnpastedText && autoHideDelay == nil }
        return false
    }

    /// True while a message is waiting to hide itself.
    var hasPendingAutoHide: Bool { hideTask != nil }

    // MARK: Showing

    /// Builds the window, if there is none yet.
    func prepareWindow() {
        if window == nil { window = makeWindow() }
    }

    func present(_ state: State, hideAfter delay: Duration? = nil) {
        hideTask?.cancel()
        hideTask = nil
        autoHideDelay = state == .hidden ? nil : delay
        askableApp = nil
        self.state = state
        if let text = state.announcement { system.announce(text) }
        prepareWindow()
        guard state != .hidden else {
            window?.hide()
            return
        }
        var interactive = false
        if case .kept = state { interactive = true }
        window?.show(interactive: interactive)
        if let delay {
            hideTask = Task { [weak self] in
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
                self?.leaveMessage()
            }
        }
    }

    /// Shows the report. Text that was neither pasted nor copied joins what is still waiting.
    func present(_ report: PanelReport, text: String) {
        if case .kept = report.state, report.hideAfter == nil {
            unpasted.append((text, report.mayStillBeTaken))
        }
        present(report.state, hideAfter: report.hideAfter)
        askableApp = report.askableApp
    }

    /// Something read the text after all: the last one that nothing had taken. Returns that text. A
    /// dictation that is running keeps the panel.
    func textWasTaken(clipboardLoss: @autoclosure () -> ClipboardLoss?) -> String? {
        guard let index = unpasted.lastIndex(where: \.mayStillBeTaken) else { return nil }
        let isShown = showsUnpastedText
        let taken = unpasted.remove(at: index)
        if isShown {
            let report = PanelReport.pasted(clipboardLoss: clipboardLoss())
            present(report.state, hideAfter: report.hideAfter)
        }
        return taken.text
    }

    /// Says why a dictation couldn't start. Unpasted text is not replaced: it keeps Copy and
    /// Dismiss, and the reason joins its message.
    func presentStartFailure(_ reason: String) {
        if hasUnpastedText {
            present(.kept("Couldn't start: \(reason) Your earlier text is still here."))
        } else {
            present(.notice(reason), hideAfter: .seconds(4))
        }
    }

    /// The message is over: back to the unpasted text, or hidden if there is none.
    func leaveMessage() {
        present(hasUnpastedText ? .kept(Self.earlierTextMessage) : .hidden)
    }

    // MARK: Its buttons

    /// Copy.
    func copyText() {
        // Not `lastResult`: after a failed start it is empty, while the panel still shows the text.
        system.copy(snapshot.text)
        dismiss()
    }

    func dismiss() {
        if showsUnpastedText {
            unpasted = []
            onUnpastedTextDiscarded()
        }
        leaveMessage()
    }
}
