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

    /// nil while the panel is hidden.
    init?(state: PanelModel.State, hasText: Bool, stopHint: String, accuracyNote: String?) {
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

    static func reason(_ interruption: CaptureInterruption) -> String {
        switch interruption {
        case .inputChanged: "The microphone changed, so dictation stopped."
        case .inputLost: "The microphone was disconnected, so dictation stopped."
        }
    }

    /// After a stop, or after the microphone ended the dictation. `canPaste` is whether zclack
    /// has the permission to paste: copied text means something else went wrong if it does.
    init(result: DictationResult, canPaste: Bool) {
        let reason = result.interruption.map(Self.reason)
        let lead = reason.map { $0 + " " } ?? ""
        // Recognition failed at the end, or was too far behind to wait for, after the text so far
        // was delivered.
        let isCutOff = result.failure != nil || result.endMayBeMissing
        let cutOff = isCutOff ? " The end may be missing." : ""
        switch result.outcome {
        case .pasted:
            if isCutOff {
                self.init(state: .notice(lead + "Your text was pasted, but the end may be missing."),
                          hideAfter: .seconds(5))
            } else if reason != nil {
                self.init(state: .notice(lead + "Your text was pasted."), hideAfter: .seconds(4))
            } else {
                self.init(state: .pasted, hideAfter: .milliseconds(800))
            }
        case .copiedOnly:
            // With the permission, zclack copies only when the hotkey was still held at the
            // paste. If the microphone ended the dictation, holding it was no mistake.
            let advice = canPaste && reason == nil ? " To paste automatically, release the hotkey sooner." : ""
            self.init(state: .kept(lead + "Copied. Press ⌘V to paste." + advice + cutOff), hideAfter: .seconds(10))
        case .appNotAllowed(let app): // phase 2
            self.init(state: .kept(lead + "Copied. macOS doesn't let zclack paste into \(app.name). Press ⌘V to paste." + cutOff),
                      hideAfter: .seconds(10))
        case .notTaken: // phase 2
            self.init(state: .kept(lead + "Nothing took the text. It is on the clipboard: press ⌘V to paste it." + cutOff),
                      hideAfter: .seconds(10))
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
