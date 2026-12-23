import AppKit

/// Puts zclack's windows in front of other apps. `NSApplication.activate()` is only a request:
/// macOS may refuse it or grant it late, and a window that an inactive app opens goes behind the
/// active app's window. So the window is also ordered to the front on its own.
@MainActor
enum WindowFront {
    /// Opens a SwiftUI `Window` scene in front. `open` calls `openWindow(id:)`, which creates the
    /// window before it returns and gives it the scene's id.
    static func open(
        _ id: String, activate: () -> Void = { NSApplication.shared.activate() }, open: (String) -> Void
    ) {
        activate()
        open(id)
        guard let window = NSApplication.shared.windows.first(where: { $0.identifier?.rawValue == id }) else { return }
        raise(window)
    }

    /// Without activation the window is in front but has no keyboard focus until it is clicked.
    static func raise(_ window: NSWindow) {
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }
}
