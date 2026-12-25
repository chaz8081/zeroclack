import ZclackCore

/// What the dictation panel shows. It is a small pill until there is text, or a problem to
/// explain, and a card after that. Pure, so every state is tested without a window.
struct PanelContent: Equatable {
    enum Shape: Equatable { case pill, card }
    enum Symbol: Equatable { case meter, spinner, checkmark, none }

    var shape: Shape
    var symbol: Symbol
    var message: String?
    var showsTranscript = false
    /// "Basic accuracy", while Parakeet should refine the text but can't yet.
    var accuracyNote: String?
    var stopHint: String?
    var showsStop = false
    var showsCopy = false
    /// The button that has macOS ask about the app the text was meant for.
    var showsAllow = false

    /// nil while the panel is hidden.
    init?(state: PanelModel.State, hasText: Bool, stopHint: String, accuracyNote: String?, asksMacOS: Bool = false) {
        switch state {
        case .hidden:
            return nil
        case .listening where hasText:
            self.init(shape: .card, symbol: .meter, showsTranscript: true, accuracyNote: accuracyNote,
                      stopHint: stopHint, showsStop: true)
        case .listening:
            self.init(shape: .pill, symbol: .meter, message: "Listening", showsStop: true)
        case .finishing:
            self.init(shape: .pill, symbol: .spinner, message: "Finishing")
        case .pasted:
            self.init(shape: .pill, symbol: .checkmark, message: "Pasted")
        case .nothingHeard:
            self.init(shape: .pill, symbol: .none, message: "Didn't catch that")
        case .notice(let message):
            self.init(shape: .card, symbol: .none, message: message)
        case .kept(let message):
            self.init(shape: .card, symbol: .none, message: message, showsTranscript: hasText, showsCopy: true)
            showsAllow = asksMacOS
        }
    }

    private init(
        shape: Shape, symbol: Symbol, message: String? = nil, showsTranscript: Bool = false,
        accuracyNote: String? = nil, stopHint: String? = nil, showsStop: Bool = false, showsCopy: Bool = false
    ) {
        self.shape = shape
        self.symbol = symbol
        self.message = message
        self.showsTranscript = showsTranscript
        self.accuracyNote = accuracyNote
        self.stopHint = stopHint
        self.showsStop = showsStop
        self.showsCopy = showsCopy
    }
}

/// How a finished dictation is reported: the panel state, and when it hides by itself (nil: it
/// stays until Copy or Dismiss).
struct PanelReport: Equatable {
    var state: PanelModel.State
    var hideAfter: Duration?
    /// macOS can be asked about this app, which may be why the text did not arrive.
    var askableApp: PasteTarget?
    /// The text is on the clipboard, and `PanelModel.textWasTaken` may still follow.
    var mayStillBeTaken = false

    /// The text arrived. All that may need saying is what became of the old clipboard.
    static func pasted(clipboardLoss: ClipboardLoss?) -> PanelReport {
        guard let clipboardLoss else { return PanelReport(state: .pasted, hideAfter: .milliseconds(800)) }
        return PanelReport(state: .notice("Pasted. " + reason(clipboardLoss)), hideAfter: .seconds(4))
    }

    static func reason(_ interruption: CaptureInterruption) -> String {
        switch interruption {
        case .inputChanged: "The microphone changed, so dictation stopped."
        case .inputLost: "The microphone was disconnected, so dictation stopped."
        }
    }

    /// Why the old clipboard does not come back after the paste.
    static func reason(_ loss: ClipboardLoss) -> String {
        if loss.isPartial { return "Only part of what you had copied comes back." }
        return switch loss.reason {
        case .tooSlow: "What you had copied is gone: its app was too slow to hand it over."
        case .tooBig: "What you had copied is gone: it was too big to keep."
        case .notAllowed: "What you had copied is gone: macOS doesn't let zclack read the clipboard."
        }
    }

    /// After a stop, or after the microphone ended the dictation. `canPaste` is whether zclack
    /// has the permission to paste: copied text means something else went wrong if it does.
    /// `clipboardLoss` is what the paste could not keep of the old clipboard. `textLeftClipboard` is
    /// whether something replaced text that nothing had taken.
    init(result: DictationResult, canPaste: Bool, clipboardLoss: ClipboardLoss? = nil, textLeftClipboard: Bool = false) {
        let reason = result.interruption.map(Self.reason)
        let lead = reason.map { $0 + " " } ?? ""
        // Recognition failed at the end, or was too far behind to wait for, after the text so far
        // was delivered.
        let isCutOff = result.failure != nil || result.endMayBeMissing
        let cutOff = isCutOff ? " The end may be missing." : ""
        switch result.outcome {
        case .pasted:
            let loss = clipboardLoss.map { " " + Self.reason($0) } ?? ""
            if isCutOff {
                self.init(state: .notice(lead + "Your text was pasted, but the end may be missing." + loss),
                          hideAfter: .seconds(5))
            } else if reason != nil {
                self.init(state: .notice(lead + "Your text was pasted." + loss), hideAfter: .seconds(4))
            } else {
                self = .pasted(clipboardLoss: clipboardLoss)
            }
        case .copiedOnly:
            // With the permission, zclack copies only when the hotkey was still held at the
            // paste. If the microphone ended the dictation, holding it was no mistake.
            let advice = canPaste && reason == nil ? " To paste automatically, release the hotkey sooner." : ""
            self.init(state: .kept(lead + "Copied. Press ⌘V to paste." + advice + cutOff), hideAfter: .seconds(10))
        case .appNotAllowed(let app):
            // Longer than other copied text: there is a button to think about.
            self.init(state: .kept(lead + "macOS doesn't let zclack paste into \(app.name). Your text is copied: press ⌘V to paste it."
                                   + cutOff), hideAfter: .seconds(20))
            askableApp = app
        case .notTaken(let app):
            // Stays: the user believes that it was pasted. A read that comes late takes it away.
            let hint = app.map { " macOS may first want you to allow zclack in \($0.name)." } ?? ""
            let next = textLeftClipboard
                ? "Something else is on the clipboard now: press Copy, then ⌘V where the text should go."
                : "It is on the clipboard: press ⌘V where it should go."
            self.init(state: .kept(lead + "Nothing took the text. " + next + hint + cutOff), hideAfter: nil)
            askableApp = app
            mayStillBeTaken = !textLeftClipboard
        case .blockedBySecureInput:
            self.init(state: .kept(lead + "Not pasted: a password field is active." + cutOff), hideAfter: nil)
        case nil:
            if let failure = result.failure {
                self.init(state: .notice(Self.sentence(failure)), hideAfter: .seconds(5))
            } else if result.endMayBeMissing {
                self.init(state: .notice(lead + "Speech recognition couldn't keep up, and your words were lost. Try again."),
                          hideAfter: .seconds(5))
            } else if let reason {
                self.init(state: .notice(reason), hideAfter: .seconds(4))
            } else {
                self.init(state: .nothingHeard, hideAfter: .milliseconds(1500))
            }
        }
    }

    /// The engine failed while listening: nothing was inserted.
    init(failed result: DictationResult) {
        let failure = Self.sentence(result.failure ?? "unknown error")
        if result.text.isEmpty {
            self.init(state: .notice(failure), hideAfter: .seconds(5))
        } else {
            let blocked = result.outcome == .blockedBySecureInput
            self.init(state: .kept(failure + (blocked ? " Not pasted: a password field is active." : " Your text was not pasted.")),
                      hideAfter: nil)
        }
    }

    init(state: PanelModel.State, hideAfter: Duration?) {
        self.state = state
        self.hideAfter = hideAfter
    }

    private static func sentence(_ text: String) -> String {
        text.hasSuffix(".") ? text : text + "."
    }
}

extension PanelModel.State {
    /// What VoiceOver says. Nothing while listening: the microphone would hear it.
    var announcement: String? {
        switch self {
        case .hidden, .listening, .finishing: nil
        case .pasted: "Pasted"
        case .nothingHeard: "Didn't catch that"
        case .notice(let message), .kept(let message): message
        }
    }
}
