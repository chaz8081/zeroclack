import SwiftUI
import ZclackCore

/// The Settings window (spec §5, ADR-014): hotkey, cleanup, speech and privacy. The cleanup
/// and hotkey-mode controls share their storage with the menu's.
struct SettingsView: View {
    let model: AppModel

    var body: some View {
        TabView {
            GeneralSettings(model: model)
                .tabItem { Label("General", systemImage: "keyboard") }
            CleanupSettings(model: model)
                .tabItem { Label("Cleanup", systemImage: "wand.and.stars") }
            SpeechSettings(model: model)
                .tabItem { Label("Speech", systemImage: "waveform") }
            PrivacySettings()
                .tabItem { Label("Privacy", systemImage: "hand.raised") }
        }
        .frame(width: 520, height: 360)
    }
}

private struct GeneralSettings: View {
    let model: AppModel

    var body: some View {
        Form {
            Section {
                LabeledContent("Dictation hotkey") {
                    ShortcutRecorder(model: model)
                }
                if model.isRecordingShortcut {
                    Note("Press the new shortcut, with at least one of ⌃, ⌥ or ⌘ (or a function key). Esc cancels.")
                }
                if let message = model.shortcutMessage {
                    Note(message, warning: true)
                }
                if let error = model.hotkeyError {
                    Note(error, warning: true)
                }
                if let warning = model.hotkeyWarning {
                    Note(warning, warning: true)
                }
            }
            Section {
                Picker("Hotkey mode", selection: Bindable(model).hotkeyMode) {
                    Text("Hold to Talk").tag(HotkeyMode.holdToTalk)
                    Text("Press to Toggle").tag(HotkeyMode.toggle)
                }
                .pickerStyle(.radioGroup)
                Note(model.hotkeyMode == .holdToTalk
                    ? "Hold the hotkey while you speak; release it to insert the text."
                    : "Press the hotkey to start; press it again to insert the text.")
            }
        }
        .formStyle(.grouped)
    }
}

private struct CleanupSettings: View {
    let model: AppModel

    var body: some View {
        Form {
            Section {
                Toggle("Clean Up Text", isOn: Bindable(model).cleanupRules)
                Note("Removes fillers such as \"um\", fixes spacing and capitals, and turns a spoken \"new line\" "
                    + "or \"new paragraph\" into a line break.")
            }
            Section {
                Toggle("AI Cleanup (Apple Intelligence)", isOn: Bindable(model).aiCleanup)
                    .disabled(!model.engines.aiCleanup.isAvailable)
                Note(aiDetail)
                if model.speechMode == .appleOnly {
                    Note("AI cleanup works on Parakeet's sentences, so it is not used while Speech is set to Apple only.")
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { model.engines.checkAICleanup(prewarm: false) }
    }

    private var aiDetail: String {
        switch model.engines.aiCleanup {
        case .available:
            "Apple Intelligence's on-device model removes false starts and restarts. The text stays on this Mac."
        case .unavailable(let reason):
            "\(reason) Dictation still works" + (model.cleanupRules ? "; zclack uses its cleanup rules." : ".")
        case .unknown:
            "Checking whether Apple Intelligence is available…"
        }
    }
}

private struct SpeechSettings: View {
    let model: AppModel

    var body: some View {
        Form {
            Section {
                Picker("Recognition", selection: Bindable(model).speechMode) {
                    Text("Parakeet (best accuracy)").tag(AppModel.SpeechMode.parakeet)
                    Text("Apple only (fastest)").tag(AppModel.SpeechMode.appleOnly)
                }
                .pickerStyle(.radioGroup)
                switch model.speechMode {
                case .parakeet:
                    Note("Apple's recognizer shows live text, then Parakeet re-transcribes each sentence for "
                        + "better accuracy. \(model.engines.refinement.setupDetail)")
                case .appleOnly:
                    Note("Apple's recognizer alone: nothing is refined and Parakeet is not loaded at launch. "
                        + "Fewer words come out right, and AI cleanup is not used.")
                }
                Note("Applies from the next dictation. Both run on this Mac.")
            }
            ModelsSection(models: model.models)
        }
        .formStyle(.grouped)
    }
}

private struct PrivacySettings: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Form {
            Section {
                Note("Your audio and text never leave this Mac. zclack has no network access.")
                Note("History is off: zclack does not save your dictations or audio. A history option, "
                    + "off by default, will come later.")
            }
            Section {
                HStack {
                    Button("Privacy…") { openWindow(id: WindowID.privacy) }
                    Button("Acknowledgements…") { openWindow(id: WindowID.acknowledgements) }
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// Secondary text under a setting.
private struct Note: View {
    let text: String
    var warning = false

    init(_ text: String, warning: Bool = false) {
        self.text = text
        self.warning = warning
    }

    var body: some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(warning ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
            .fixedSize(horizontal: false, vertical: true)
    }
}
