import Foundation

/// Calls `onChange` when the keyboard input source changes (ADR-014), even while zclack is
/// not the active app: the block-based observer API coalesces distributed notifications for an
/// inactive app, so this registers with `.deliverImmediately`. Stops observing when released.
@MainActor
final class InputSourceObserver: NSObject {
    /// Posted by macOS when the selected keyboard input source changes.
    static let name = Notification.Name("com.apple.Carbon.TISNotifySelectedKeyboardInputSourceChanged")
    private let onChange: @MainActor () -> Void

    init(onChange: @escaping @MainActor () -> Void) {
        self.onChange = onChange
        super.init()
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(inputSourceChanged(_:)), name: Self.name, object: nil,
            suspensionBehavior: .deliverImmediately)
    }

    isolated deinit {
        DistributedNotificationCenter.default().removeObserver(self)
    }

    /// Distributed notifications arrive on the main thread.
    @objc private func inputSourceChanged(_ notification: Notification) {
        onChange()
    }
}
