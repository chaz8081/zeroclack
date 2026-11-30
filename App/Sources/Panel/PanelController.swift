import AppKit
import SwiftUI

/// Borderless floating panel that never activates zclack, so the app you are typing in keeps
/// focus. It can become key only while it shows Copy and Dismiss (text was not pasted), and
/// only when you click it: zclack never makes it key itself.
final class DictationPanel: NSPanel {
    var allowsKey = false
    override var canBecomeKey: Bool { allowsKey }
    override var canBecomeMain: Bool { false }

    static func make(content: NSViewController) -> DictationPanel {
        let panel = DictationPanel(
            contentRect: NSRect(x: 0, y: 0, width: TranscriptView.width, height: 120),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: true
        )
        panel.contentViewController = content
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.becomesKeyOnlyIfNeeded = true
        return panel
    }
}

/// What `AppModel` needs from the panel; faked in tests.
@MainActor
protocol DictationPanelPresenting: AnyObject {
    func show(interactive: Bool)
    func hide()
}

/// Shows the panel near the bottom of the screen and keeps its bottom edge in place while the
/// transcript grows.
///
/// Sizing: the hosting controller publishes the SwiftUI content's ideal size as its
/// `preferredContentSize` (`sizingOptions = [.preferredContentSize]`), and AppKit resizes the
/// window of a `contentViewController` to that size. AppKit keeps the window's top edge where it
/// was, so the panel would grow downward, off the bottom of the screen (PanelControllerTests
/// checks both). Each resize is therefore followed by a move that puts the bottom edge back at
/// the pinned y: the panel grows upward. Dragging the panel moves the pin with it.
@MainActor
final class PanelController: DictationPanelPresenting {
    private(set) var panel: DictationPanel
    /// Where the bottom edge stays; set by `position()` or by dragging the panel.
    private var pinnedMinY: CGFloat?
    /// The size the pin was last applied to: a move at this size is the user dragging.
    private var pinnedSize: NSSize = .zero
    private var observers: [any NSObjectProtocol] = []

    convenience init(model: AppModel) {
        self.init(host: NSHostingController(rootView: TranscriptView(model: model)))
    }

    init<Content: View>(host: NSHostingController<Content>) {
        host.sizingOptions = [.preferredContentSize]
        panel = DictationPanel.make(content: host)
        let center = NotificationCenter.default
        // queue nil: handled synchronously inside AppKit's resize, before the frame is drawn.
        observers.append(center.addObserver(forName: NSWindow.didResizeNotification, object: panel, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.keepBottomPinned() }
        })
        observers.append(center.addObserver(forName: NSWindow.didMoveNotification, object: panel, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.panelMoved() }
        })
    }

    isolated deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    func show(interactive: Bool) {
        panel.allowsKey = interactive
        if !interactive { giveUpKeyFocus() }
        if !panel.isVisible { position() }
        panel.orderFrontRegardless()
    }

    func hide() {
        giveUpKeyFocus()
        panel.allowsKey = false
        panel.orderOut(nil)
    }

    /// Keeps the bottom edge at `y` from now on.
    func pinBottom(at y: CGFloat) {
        pinnedMinY = y
        keepBottomPinned()
    }

    /// The bottom edge at `y`, or nil if `frame` is already there.
    nonisolated static func frame(_ frame: NSRect, pinningBottomTo y: CGFloat) -> NSRect? {
        guard frame.minY != y else { return nil }
        var pinned = frame
        pinned.origin.y = y
        return pinned
    }

    /// If the user clicked the panel (Copy, Dismiss, selecting text), it is the key window and
    /// would receive the next ⌘V. Ordering it out hands keyboard focus back to the app the user
    /// was in; `show` orders it front again without making it key. (`resignKey()` would only
    /// post the notification: AppKit says never to call it, and the panel would stay key.)
    private func giveUpKeyFocus() {
        guard panel.isKeyWindow else { return }
        panel.orderOut(nil)
    }

    private func keepBottomPinned() {
        guard let y = pinnedMinY else { return }
        pinnedSize = panel.frame.size
        if let pinned = Self.frame(panel.frame, pinningBottomTo: y) {
            panel.setFrameOrigin(pinned.origin)
        }
    }

    private func panelMoved() {
        // A move without a resize is the user dragging the panel: keep the bottom edge there.
        // A move that comes with a resize is AppKit's top-anchored resize; the resize handler
        // pins it back.
        guard pinnedMinY != nil, panel.frame.size == pinnedSize else { return }
        pinnedMinY = panel.frame.minY
    }

    /// Bottom center of the screen under the mouse. The panel grows upward as text arrives.
    private func position() {
        panel.layoutIfNeeded() // sizes the window to its content before the first show
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let bottom = visible.minY + 96
        let width = panel.frame.width > 0 ? panel.frame.width : TranscriptView.width
        panel.setFrameOrigin(NSPoint(x: visible.midX - width / 2, y: bottom))
        pinBottom(at: bottom)
    }
}
