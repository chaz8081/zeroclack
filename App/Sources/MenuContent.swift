import SwiftUI
import ZclackCore

struct MenuContent: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(model.statusLine)
        switch model.session.phase {
        case .listening:
            Button("Stop Dictation") { model.toggleFromMenu() }
        case .finishing, .draining:
            Button("Finishing…") {}
                .disabled(true)
        case .idle:
            Button("Start Dictation (\(model.shortcutDisplay))") { model.toggleFromMenu() }
                .disabled(!model.engines.canDictate)
        }
        Picker("Hotkey", selection: Bindable(model).hotkeyMode) {
            Text("Hold to Talk").tag(HotkeyMode.holdToTalk)
            Text("Press to Toggle").tag(HotkeyMode.toggle)
        }
        Divider()
        Toggle("Clean Up Text", isOn: Bindable(model).cleanupRules)
        Toggle("AI Cleanup (Apple Intelligence)", isOn: Bindable(model).aiCleanup)
            .disabled(!model.engines.aiCleanup.isAvailable)
        if model.aiCleanup, case .unavailable(let reason) = model.engines.aiCleanup {
            Text(reason)
        }
        if let error = model.hotkeyError {
            Text(error)
        }
        if let warning = model.hotkeyWarning {
            Text(warning)
        }
        Divider()
        Button("Settings…") { show(WindowID.settings) }
            .keyboardShortcut(",")
        if model.showsHistory {
            Button("History…") { show(WindowID.history) }
        }
        Button("Setup…") { model.showSetup() }
        Button("Privacy…") { show(WindowID.privacy) }
        Button("Acknowledgements…") { show(WindowID.acknowledgements) }
        Divider()
        Button("Quit zclack") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }

    /// A menu-bar-only app must activate itself, or the window opens behind other apps.
    private func show(_ id: String) {
        NSApplication.shared.activate()
        openWindow(id: id)
    }
}
