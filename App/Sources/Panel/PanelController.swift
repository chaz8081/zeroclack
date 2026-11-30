import AppKit
import SwiftUI

/// Borderless floating panel that never activates zclack, so the app you are typing in keeps
/// focus. It can become key only while it shows Copy and Dismiss (text was not pasted).
final class DictationPanel: NSPanel {
    var allowsKey = false
    override var canBecomeKey: Bool { allowsKey }
    override var canBecomeMain: Bool { false }

    static func make(content: NSViewController) -> DictationPanel {
        let panel = DictationPanel(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 120),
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

@MainActor
final class PanelController {
    private let panel: DictationPanel

    init(model: AppModel) {
        let host = NSHostingController(rootView: TranscriptView(model: model))
        host.sizingOptions = [.preferredContentSize]
        panel = DictationPanel.make(content: host)
    }

    func show(interactive: Bool) {
        panel.allowsKey = interactive
        if !panel.isVisible { position() }
        panel.orderFrontRegardless()
        if interactive { panel.makeKey() }
    }

    func hide() {
        panel.allowsKey = false
        panel.orderOut(nil)
    }

    /// Bottom center of the screen under the mouse. The panel grows upward as text arrives.
    private func position() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(x: visible.midX - size.width / 2, y: visible.minY + 96))
    }
}
