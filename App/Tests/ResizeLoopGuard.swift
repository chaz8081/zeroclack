import AppKit
import Testing

/// Stops a resize loop in a shown panel or window. A size AppKit and SwiftUI can't agree on makes them
/// resize the window without end, which would crash the test host instead of failing the test.
///
/// The content view's size changes with each window resize, and says so while the resize is
/// under way: a loop that never returns to the run loop is still seen, and stopped. Create it
/// before the panel is shown, and call `invalidate()` when the test is done.
@MainActor
final class ResizeLoopGuard {
    /// Resizes since the guard was made or last `reset()`.
    private(set) var resizes = 0
    private var size = NSSize.zero
    private var observer: (any NSObjectProtocol)?

    init(_ panel: NSWindow, limit: Int = 6) throws {
        let content = try #require(panel.contentView)
        content.postsFrameChangedNotifications = true
        observer = NotificationCenter.default.addObserver(
            forName: NSView.frameDidChangeNotification, object: content, queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, content.frame.size != self.size else { return }
                self.size = content.frame.size
                self.resizes += 1
                if self.resizes == limit {
                    // Takes the SwiftUI view out of the window, which ends the loop at once.
                    panel.orderOut(nil)
                    panel.contentViewController = nil
                    panel.contentView = NSView()
                }
            }
        }
    }

    func reset() { resizes = 0 }

    func invalidate() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }
}
