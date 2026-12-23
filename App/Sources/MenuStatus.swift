import ZclackCore

/// The menu's first line and, when something needs the user, the one item that fixes it.
struct MenuStatus: Equatable {
    enum Hotkey: Equatable {
        case working
        /// Not registered: another app has it.
        case unavailable
        /// The keyboard layout turned it into ⌘V, ⌘C or similar.
        case reserved
        /// macOS uses the same shortcut.
        case sharedWithMacOS
    }

    enum Problem: Equatable {
        case setup, chooseHotkey, hotkeyConflict

        var title: String {
            switch self {
            case .setup: "Finish Setup…"
            case .chooseHotkey: "Choose Another Hotkey…"
            case .hotkeyConflict: "Fix Hotkey Conflict…"
            }
        }
    }

    var line: String
    var problem: Problem?
    /// The hotkey can't start a dictation at all: the menu-bar icon shows a warning.
    var blocksDictation: Bool { problem == .setup || problem == .chooseHotkey }

    init(phase: DictationSession.Phase, needsSetup: Bool, speechModelReady: Bool, downloadingSpeechModel: Bool = false, canPaste: Bool, hotkey: Hotkey) {
        if needsSetup {
            problem = .setup
        } else {
            problem = switch hotkey {
            case .working: nil
            case .unavailable, .reserved: .chooseHotkey
            case .sharedWithMacOS: .hotkeyConflict
            }
        }
        line = switch (phase, problem) {
        case (.listening, _): "Listening"
        case (.finishing, _), (.draining, _): "Finishing…"
        case (.idle, .setup): "Setup needed"
        case (.idle, .chooseHotkey): "Hotkey not working"
        case (.idle, .hotkeyConflict): "Hotkey also used by macOS"
        case (.idle, nil):
            if speechModelReady {
                canPaste ? "Ready" : "Ready (copies only)"
            } else {
                downloadingSpeechModel ? "Downloading speech model…" : "Loading speech model…"
            }
        }
    }
}
