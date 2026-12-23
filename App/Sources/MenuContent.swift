import SwiftUI

struct MenuContent: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let status = model.menuStatus
        Text(status.line)
        if let problem = status.problem {
            Button(problem.title) { fix(problem) }
        }
        switch model.session.phase {
        case .listening:
            Button("Stop Dictation") { model.toggleFromMenu() }
        case .finishing, .draining:
            Button("Start Dictation") {}
                .disabled(true)
        case .idle:
            // The hotkey is part of the title: as a menu shortcut it could fire twice, once
            // here and once as the global hotkey.
            Button("Start Dictation (\(model.shortcutDisplay))") { model.toggleFromMenu() }
                .disabled(!model.engines.canDictate)
        }
        Button("Copy Last Dictation") { model.copyLastDictation() }
            .disabled(!model.canCopyLastDictation)
        Divider()
        if model.showsHistory {
            Button("History…") { show(WindowID.history) }
        }
        Button("Settings…") { show(WindowID.settings) }
            .keyboardShortcut(",")
        Button("About zclack \(AboutSettings.version())") {
            model.settingsTab = .about
            show(WindowID.settings)
        }
        Divider()
        Button("Quit zclack") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }

    private func fix(_ problem: MenuStatus.Problem) {
        switch problem {
        case .setup:
            model.showSetup()
        case .chooseHotkey, .hotkeyConflict:
            model.settingsTab = .general // says what is wrong, next to the hotkey
            show(WindowID.settings)
        }
    }

    /// A menu-bar-only app must activate itself, or the window opens behind other apps.
    private func show(_ id: String) {
        NSApplication.shared.activate()
        openWindow(id: id)
    }
}
