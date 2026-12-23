import AppKit
import SwiftUI

/// The setup window as `AppModel` sees it; faked in tests.
@MainActor
protocol SetupWindowPresenting: AnyObject {
    var isVisible: Bool { get }
    func show()
    func close()
}

/// Hosts guided setup (`SetupView`, one step at a time) in a normal window, opened at launch
/// until setup has been finished, or when the microphone or speech model is missing.
/// While the window is open it re-reads the permissions every second: macOS sends no
/// notification when Accessibility is granted.
@MainActor
final class SetupWindowController: NSObject, NSWindowDelegate, SetupWindowPresenting {
    private unowned let model: AppModel
    private var window: NSWindow?
    private var pollTask: Task<Void, Never>?

    init(model: AppModel) {
        self.model = model
    }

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
            window.center() // once: later shows keep wherever the user moved it
            self.window = window
        }
        NSApplication.shared.activate()
        window?.makeKeyAndOrderFront(nil)
        startPolling()
    }

    func close() { window?.close() }

    func windowWillClose(_ notification: Notification) {
        pollTask?.cancel()
        pollTask = nil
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
