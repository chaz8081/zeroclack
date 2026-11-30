import SwiftUI

struct MenuContent: View {
    var body: some View {
        Button("Quit zclack") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }
}
