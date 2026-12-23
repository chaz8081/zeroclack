import AppKit
import SwiftUI

/// The setup window as `AppModel` sees it; faked in tests.
@MainActor
protocol SetupWindowPresenting: AnyObject {
    var isVisible: Bool { get }
    func show()
    func close()
    /// While the user is in System Settings: at the side of the screen, above other apps.
    func setAside(_ aside: Bool)
}

/// Hosts guided setup (`SetupView`, one step at a time) in a normal window, opened at launch
/// until setup has been finished, or when the microphone or speech model is missing.
/// While the window is open it re-reads the permissions every second: macOS has no documented
/// notification for them.
@MainActor
final class SetupWindowController: NSObject, NSWindowDelegate, SetupWindowPresenting {
    private unowned let model: AppModel
    /// nil once closed, so what was dictated into "Try it" doesn't come back.
    private var window: NSWindow?
    /// Where the user left the window; kept in memory only.
    private var lastOrigin: NSPoint?
    private var pollTask: Task<Void, Never>?

    /// Puts the window in front; tests keep it all but invisible and never activate zclack.
    private let present: @MainActor (NSWindow) -> Void

    init(model: AppModel, present: (@MainActor (NSWindow) -> Void)? = nil) {
        self.model = model
        self.present = present ?? { window in
            NSApplication.shared.activate()
            window.makeKeyAndOrderFront(nil)
        }
    }

    var isPolling: Bool { pollTask != nil }

    var isVisible: Bool { window?.isVisible ?? false }

    func show() {
        if window == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SetupView(model: model)))
            window.title = "Set Up zclack"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.hidesOnDeactivate = false
            // Follow the user to the active Space (System Settings may open on another one).
            window.collectionBehavior = [.moveToActiveSpace]
            window.delegate = self
            if let lastOrigin { window.setFrameOrigin(lastOrigin) }
            // The first time, or the display it was on is gone.
            if lastOrigin == nil || !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(window.frame) }) {
                window.center()
            }
            self.window = window
        }
        if let window { present(window) }
        startPolling()
    }

    func close() { window?.close() }

    func setAside(_ aside: Bool) {
        guard let window else { return }
        window.level = aside ? .floating : .normal
        guard aside, let screen = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
        window.setFrameOrigin(NSPoint(
            x: (screen.maxX - window.frame.width - 16).rounded(), y: (screen.midY - window.frame.height / 2).rounded()))
    }

    func windowWillClose(_ notification: Notification) {
        pollTask?.cancel()
        pollTask = nil
        guard let closed = window else { return }
        lastOrigin = closed.frame.origin
        window = nil
        // AppKit is still closing it: the task holds the window until that is done.
        Task { closed.contentViewController = nil }
    }

    private func startPolling() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let before = (self.model.permissions.microphone, self.model.permissions.accessibility)
                self.model.permissions.refresh()
                self.model.updateSetup()
                let after = (self.model.permissions.microphone, self.model.permissions.accessibility)
                // A permission changed in System Settings: bring the window back into view
                // (without activating zclack) so the user sees the next step after closing Settings.
                if before != after { self.window?.orderFrontRegardless() }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}
