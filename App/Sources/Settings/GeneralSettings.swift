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
                if model.isRecordingShortcut {
                    SettingsNote("Press the new shortcut, with at least one of ⌃, ⌥ or ⌘ (or a function key). Esc cancels.")
                }
                if let message = model.shortcutMessage {
                    SettingsNote(message, warning: true)
                }
                if let error = model.hotkeyError {
                    SettingsNote(error, warning: true)
                }
                if let warning = model.hotkeyWarning {
                    SettingsNote(warning, warning: true)
                }
            }
            Section {
                Picker("Hotkey mode", selection: Bindable(model).hotkeyMode) {
                    Text("Hold to Talk").tag(HotkeyMode.holdToTalk)
                    Text("Press to Toggle").tag(HotkeyMode.toggle)
                }
                .pickerStyle(.radioGroup)
                SettingsNote(model.hotkeyMode == .holdToTalk
                    ? "Hold the hotkey while you speak; release it to insert the text."
                    : "Press the hotkey to start; press it again to insert the text.")
            }
        }
        .formStyle(.grouped)
    }
}
