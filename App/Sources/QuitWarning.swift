import AppKit

/// What would be lost by quitting now, asked about before zclack quits. The installer and a
/// crash end zclack without this.
enum QuitWarning: Equatable {
    case dictating
    case unpastedText
    /// As the two above, but the draft holds the text (ADR-029), so it comes back.
    case dictatingWithDraft
    case unpastedTextInDraft

    var keepsText: Bool { self == .dictatingWithDraft || self == .unpastedTextInDraft }

    var title: String {
        switch self {
        case .dictating, .dictatingWithDraft: "Quit during a dictation?"
        case .unpastedText: "Quit without the text in the panel?"
        case .unpastedTextInDraft: "Quit with text in the panel?"
        }
    }

    var message: String {
        switch self {
        case .dictating: "What you have said so far is not pasted yet and will be lost."
        case .unpastedText: "It was neither pasted nor copied."
        case .dictatingWithDraft:
            "zclack offers what it has written down so far the next time it opens. The last words may be missing."
        case .unpastedTextInDraft:
            "It was neither pasted nor copied. zclack offers it again the next time it opens."
        }
    }

    /// The default button: Return keeps zclack open.
    var stayButton: String {
        switch self {
        case .dictating, .dictatingWithDraft: "Keep Dictating"
        case .unpastedText, .unpastedTextInDraft: "Keep zclack Open"
        }
    }

    /// Asks, and returns whether to quit. Asking takes the keyboard from the app being dictated
    /// into; if zclack stays, that app gets it back, so the text still lands there.
    @MainActor
    func confirm() -> Bool {
        let previous = NSWorkspace.shared.frontmostApplication
        let alert = makeAlert()
        NSApplication.shared.activate()
        let quits = alert.runModal() == .alertSecondButtonReturn
        if !quits, previous != .current { previous?.activate() }
        return quits
    }

    @MainActor
    func makeAlert() -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        let stay = alert.addButton(withTitle: stayButton)
        stay.keyEquivalent = "\r"
        let quit = alert.addButton(withTitle: "Quit")
        quit.hasDestructiveAction = !keepsText
        quit.keyEquivalent = ""
        return alert
    }
}
