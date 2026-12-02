import SwiftUI
import ZclackCore

/// The Settings window (spec §5, ADR-014): hotkey, cleanup, speech and privacy (with history,
/// ADR-015). The cleanup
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
            PrivacySettings(history: model.history)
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

/// Privacy: opt-in history (ADR-015) and the privacy documents.
private struct PrivacySettings: View {
    let history: HistoryStore
    @Environment(\.openWindow) private var openWindow
    @State private var askingToTurnOff = false
    @State private var confirmingDeleteAll = false

    var body: some View {
        Form {
            Section {
                Note("Your audio and text never leave this Mac. zclack has no network access.")
            }
            Section("History") {
                Toggle("Save history", isOn: Binding(
                    get: { history.isEnabled },
                    set: { on in
                        if on || !history.hasEntries {
                            history.setEnabled(on)
                        } else {
                            askingToTurnOff = true // keep or delete what is saved
                        }
                    }))
                Toggle("Also save audio", isOn: Binding(
                    get: { history.savesAudio }, set: { history.setSavesAudio($0) }))
                    .disabled(!history.isEnabled)
                    .padding(.leading, 18)
                Note(historyNote)
                HStack {
                    Button("Show History…") { openWindow(id: WindowID.history) }
                        .disabled(!history.isEnabled && !history.hasData)
                    // Enabled whenever a history folder exists, even one that can't be read.
                    Button("Delete All History…", role: .destructive) { confirmingDeleteAll = true }
                        .disabled(!history.hasData)
                }
                if let error = history.lastError {
                    Note(error, warning: true)
                }
            }
            Section {
                HStack {
                    Button("Privacy…") { openWindow(id: WindowID.privacy) }
                    Button("Acknowledgements…") { openWindow(id: WindowID.acknowledgements) }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { history.load() }
        .confirmationDialog("Turn off history?", isPresented: $askingToTurnOff) {
            Button("Keep History") { history.setEnabled(false) }
            Button("Delete History", role: .destructive) { history.setEnabled(false, deletingExisting: true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("No new dictations will be saved. Keep the \(history.items.count) saved on this Mac, "
                + "or delete them and their recordings now? Deleting can't be undone.")
        }
        .confirmationDialog("Delete all history?", isPresented: $confirmingDeleteAll) {
            Button("Delete All", role: .destructive) { history.deleteAll() }
        } message: {
            Text("Every saved dictation and recording is removed from this Mac at once. This can't be undone.")
        }
    }

    private var historyNote: String {
        if !history.isEnabled {
            return history.hasEntries
                ? "History is off: new dictations are not saved. Earlier entries are kept until you delete them."
                : "History is off: zclack does not save your dictations or audio."
        }
        return "Each dictation's text, date and length are saved on this Mac"
            + (history.savesAudio ? ", with its audio" : "")
            + ". Never synced or backed up, and never the app you dictated into."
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
