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
            contentRect: NSRect(x: 0, y: 0, width: 160, height: 40),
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

/// What `PanelModel` needs from the panel's window; faked in tests.
@MainActor
protocol DictationPanelPresenting: AnyObject {
    func show(interactive: Bool)
    func hide()
}

/// Shows the panel near the bottom of the screen and keeps its bottom center in place while it
/// changes size.
///
/// Sizing: the hosting controller publishes the SwiftUI content's ideal size as its
/// `preferredContentSize` (`sizingOptions = [.preferredContentSize]`), and AppKit resizes the
/// window of a `contentViewController` to that size. AppKit keeps the window's top and left edges
/// where they were, so the panel would grow downward, off the bottom of the screen, and to the
/// right (PanelControllerTests checks both). Each resize is therefore followed by a move that puts
/// the bottom center back at the pin: the panel grows upward and both ways. Dragging the panel
/// moves the pin with it.
@MainActor
final class PanelController: DictationPanelPresenting {
    private(set) var panel: DictationPanel
    /// The bottom center stays here; set by `position()` or by dragging the panel.
    private var pin: NSPoint?
    /// The controller itself is moving the panel: not a drag.
    private var isRepositioning = false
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
            MainActor.assumeIsolated { self?.keepPinned() }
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

    /// Keeps the bottom center at `point` from now on.
    func pinBottomCenter(at point: NSPoint) {
        pin = point
        keepPinned()
    }

    /// `frame` moved so its bottom center is at `pin`, or nil if it is already there. It is moved
    /// from there only as far as needed to be inside `visible`, so its buttons can be reached.
    nonisolated static func frame(_ frame: NSRect, pinnedTo pin: NSPoint, within visible: NSRect? = nil) -> NSRect? {
        var origin = NSPoint(x: (pin.x - frame.width / 2).rounded(), y: pin.y)
        if let visible {
            origin.x = max(visible.minX, min(origin.x, visible.maxX - frame.width))
            origin.y = max(visible.minY, min(origin.y, visible.maxY - frame.height))
        }
        guard frame.origin != origin else { return nil }
        return NSRect(origin: origin, size: frame.size)
    }

    /// The visible part of the screen that `point` is on, or else of the nearest one: a pin
    /// dragged off every screen must still bring the panel back onto one.
    nonisolated static func visibleFrame(nearest point: NSPoint, of screens: [(frame: NSRect, visible: NSRect)]) -> NSRect? {
        func distance(_ frame: NSRect) -> CGFloat {
            hypot(max(frame.minX - point.x, 0, point.x - frame.maxX), max(frame.minY - point.y, 0, point.y - frame.maxY))
        }
        return screens.min { distance($0.frame) < distance($1.frame) }?.visible
    }

    /// If the user clicked the panel (Copy, Dismiss, selecting text), it is the key window and
    /// would receive the next ⌘V. Ordering it out hands keyboard focus back to the app the user
    /// was in; `show` orders it front again without making it key. (`resignKey()` would only
    /// post the notification: AppKit says never to call it, and the panel would stay key.)
    private func giveUpKeyFocus() {
        guard panel.isKeyWindow else { return }
        panel.orderOut(nil)
    }

    private func keepPinned() {
        guard let pin else { return }
        pinnedSize = panel.frame.size
        let visible = Self.visibleFrame(nearest: pin, of: NSScreen.screens.map { ($0.frame, $0.visibleFrame) })
        if let pinned = Self.frame(panel.frame, pinnedTo: pin, within: visible) {
            isRepositioning = true
            panel.setFrameOrigin(pinned.origin)
            isRepositioning = false
        }
        panel.invalidateShadow() // the pill and the card have different outlines
    }

    private func panelMoved() {
        // A move without a resize is the user dragging the panel: keep the bottom center there.
        // A move that comes with a resize is AppKit's top-anchored resize; the resize handler
        // pins it back.
        guard pin != nil, !isRepositioning, panel.frame.size == pinnedSize else { return }
        pin = NSPoint(x: panel.frame.midX, y: panel.frame.minY)
    }

    /// Bottom center of the screen under the mouse. The panel grows upward as text arrives.
    func position() {
        panel.layoutIfNeeded() // sizes the window to its content before the first show
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        pinBottomCenter(at: NSPoint(x: visible.midX, y: visible.minY + 96))
    }
}
