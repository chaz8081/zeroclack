import SwiftUI
import ZclackCore

struct GeneralSettings: View {
    let model: AppModel

    var body: some View {
        Form {
            Section {
                LabeledContent("Dictation hotkey") {
                    ShortcutRecorder(model: model)
                }
                if model.hotkey.isRecording {
                    SettingsNote("Press the new shortcut, with at least one of ⌃, ⌥ or ⌘ (or a function key). Esc cancels.")
                }
                if let message = model.hotkey.shortcutMessage {
                    SettingsNote(message, warning: true)
                }
                if let error = model.hotkey.error {
                    SettingsNote(error, warning: true)
                }
                if let warning = model.hotkey.warning {
                    SettingsNote(warning, warning: true)
                }
                if let note = model.hotkey.note {
                    SettingsNote(note, warning: true)
                }
            }
            Section {
                Picker("Hotkey mode", selection: Bindable(model.hotkey).mode) {
                    Text("Hold to Talk").tag(HotkeyMode.holdToTalk)
                    Text("Press to Toggle").tag(HotkeyMode.toggle)
                }
                .pickerStyle(.radioGroup)
                SettingsNote(model.hotkey.mode == .holdToTalk
                    ? "Hold the hotkey while you speak; release it to insert the text."
                    : "Press the hotkey to start; press it again to insert the text.")
            }
            Section {
                OpenAtLogin(loginItem: model.loginItem)
            }
            Section("Permissions") {
                PermissionRow(title: "Microphone", granted: model.permissions.microphone == .granted,
                              off: "Off: zclack can't hear you", action: "Allow microphone") { model.setup.runAgain() }
                PermissionRow(title: "Paste into apps", granted: model.permissions.accessibility,
                              limit: model.permissions.onlyChosenApps ? "for the apps you chose" : nil,
                              off: "Off: zclack copies, you press ⌘V", action: "Allow pasting into apps") {
                    model.setup.runAgain()
                }
                Button("Run Setup Again…") { model.setup.runAgain() }
            }
        }
        .formStyle(.grouped)
        .onAppear { model.permissions.refresh() }
    }
}

/// One permission: its name and state, read as one sentence, and the button that fixes it.
private struct PermissionRow: View {
    let title: String
    let granted: Bool
    /// What the permission is granted for, if not for everything.
    var limit: String?
    let off: String
    /// VoiceOver's name for the button: both rows' buttons read "Allow…".
    let action: String
    let fix: () -> Void

    var body: some View {
        HStack {
            HStack {
                Text(title)
                Spacer()
                if granted {
                    Label {
                        Text(limit.map { "Allowed \($0)" } ?? "Allowed")
                    } icon: {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                } else {
                    Text(off).foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(granted ? "\(title): allowed\(limit.map { " \($0)" } ?? "")" : "\(title): \(off)")
            if !granted {
                Button("Allow…", action: fix).accessibilityLabel(action)
            } else if limit != nil {
                Button("Change…", action: fix).accessibilityLabel(action)
            }
        }
    }
}
