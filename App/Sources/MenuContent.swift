import SwiftUI

struct MenuContent: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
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
