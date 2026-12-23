import AppKit
import Observation
import SwiftUI
import Testing
import ZclackCore
@testable import Zclack

@MainActor
@Observable
private final class Lines {
    var count = 1
    var width: CGFloat = 200
    /// False while the panel is hidden: the real panel's content is empty then.
    var visible = true
}

private struct LinesView: View {
    let lines: Lines

    var body: some View {
        if lines.visible {
            VStack {
                ForEach(0..<lines.count, id: \.self) { Text("Line \($0)") }
            }
            .padding(16)
            .frame(width: lines.width)
        }
    }
}

/// Never shows the panel: AppKit sizes an off-screen window the same way.
@MainActor
@Suite struct PanelControllerTests {
    @Test func pinningKeepsTheBottomCenter() {
        let frame = NSRect(x: 40, y: -60, width: 520, height: 200)
        #expect(PanelController.frame(frame, pinnedTo: NSPoint(x: 400, y: 96))
            == NSRect(x: 140, y: 96, width: 520, height: 200))
        #expect(PanelController.frame(NSRect(x: 140, y: 96, width: 520, height: 200),
                                      pinnedTo: NSPoint(x: 400, y: 96)) == nil)
    }

    /// A panel dragged near a screen edge must not grow past it.
    @Test func aPinnedFrameStaysOnTheScreen() {
        let visible = NSRect(x: 0, y: 0, width: 1000, height: 800)
        let card = NSRect(x: 0, y: 0, width: 520, height: 200)
        func pinned(_ x: CGFloat, _ y: CGFloat) -> NSPoint? {
            PanelController.frame(card, pinnedTo: NSPoint(x: x, y: y), within: visible)?.origin
        }
        #expect(pinned(100, 96) == NSPoint(x: 0, y: 96)) // left edge
        #expect(pinned(950, 96) == NSPoint(x: 480, y: 96)) // right edge
        #expect(pinned(500, 700) == NSPoint(x: 240, y: 600)) // top edge
        #expect(pinned(500, 96) == NSPoint(x: 240, y: 96)) // room to spare

        let screens = [(frame: visible, visible: visible),
                       (frame: NSRect(x: 1000, y: 0, width: 500, height: 500),
                        visible: NSRect(x: 1000, y: 40, width: 500, height: 460))]
        func chosen(_ x: CGFloat, _ y: CGFloat) -> NSRect? {
            PanelController.visibleFrame(nearest: NSPoint(x: x, y: y), of: screens)
        }
        #expect(chosen(1200, 100) == screens[1].visible) // on it
        #expect(chosen(2000, 100) == screens[1].visible) // off its right side
        #expect(chosen(-300, 100) == screens[0].visible)
        #expect(PanelController.visibleFrame(nearest: .zero, of: []) == nil)
        #expect(pinned(500, -20) == NSPoint(x: 240, y: 0)) // below: Stop must stay reachable
    }

    /// Waits for SwiftUI to apply a model change and AppKit to resize the window.
    private func settle(_ controller: PanelController) async {
        for _ in 0..<10 {
            try? await Task.sleep(for: .milliseconds(20))
            controller.panel.layoutIfNeeded()
        }
    }

    @Test func panelFollowsContentAndGrowsUpward() async {
        let lines = Lines()
        let controller = PanelController(host: NSHostingController(rootView: LinesView(lines: lines)))
        controller.panel.layoutIfNeeded()
        controller.pinBottomCenter(at: NSPoint(x: 700, y: 96))
        let small = controller.panel.frame
        #expect(small.minY == 96)
        #expect(small.width == lines.width)

        lines.count = 6
        await settle(controller)
        let large = controller.panel.frame
        #expect(large.height > small.height)
        #expect(large.minY == 96)

        lines.count = 2
        await settle(controller)
        #expect(controller.panel.frame.height < large.height)
        #expect(controller.panel.frame.minY == 96)
    }

    @Test func draggingMovesThePin() async {
        let lines = Lines()
        let controller = PanelController(host: NSHostingController(rootView: LinesView(lines: lines)))
        controller.panel.layoutIfNeeded()
        controller.pinBottomCenter(at: NSPoint(x: 700, y: 96))
        controller.panel.setFrameOrigin(NSPoint(x: 10, y: 300)) // what a drag does

        let midX = controller.panel.frame.midX
        lines.count = 5
        await settle(controller)
        #expect(controller.panel.frame.minY == 300)
        #expect(controller.panel.frame.minX == 10)
        #expect(controller.panel.frame.midX == midX)
    }

    /// The pill becomes a card when words arrive, and a pill again: always around one center.
    @Test func changingWidthKeepsTheCenter() async {
        let lines = Lines()
        let controller = PanelController(host: NSHostingController(rootView: LinesView(lines: lines)))
        controller.panel.layoutIfNeeded()
        controller.pinBottomCenter(at: NSPoint(x: 700, y: 96))
        for width in [CGFloat(520), 200, 401, 200] {
            lines.width = width
            await settle(controller)
            #expect(controller.panel.frame.width == width)
            #expect(abs(controller.panel.frame.midX - 700) <= 0.5)
            #expect(controller.panel.frame.minY == 96)
        }
    }

    /// The panel is built while hidden, with empty content, and `show` follows the state change
    /// in the same turn of the run loop. It must have its size and place before it is ordered
    /// front: the first time, and again after it was hidden.
    @Test func theContentIsSizedAndPlacedAsSoonAsItAppears() async throws {
        let lines = Lines()
        lines.visible = false
        let controller = PanelController(host: NSHostingController(rootView: LinesView(lines: lines)))
        for width in [CGFloat(200), 520, 200] {
            lines.visible = false
            await settle(controller)
            lines.width = width
            lines.visible = true
            controller.position()
            let shown = controller.panel.frame
            #expect(shown.width == width)
            let screen = try #require(NSScreen.screens.first { $0.frame.contains(NSPoint(x: shown.midX, y: shown.minY)) })
            #expect(abs(shown.midX - screen.visibleFrame.midX) <= 0.5)
            #expect(shown.minY == screen.visibleFrame.minY + 96)
            await settle(controller)
            #expect(controller.panel.frame == shown)
        }
    }

    /// The card stops growing at five lines of transcript.
    @Test func theCardGrowsToFiveLinesOfTranscript() throws {
        func height(sentences: Int) throws -> CGFloat {
            let text = String(repeating: "We should look at the numbers again before the meeting. ", count: sentences)
            let content = try #require(PanelContent(
                state: .listening, hasText: true, stopHint: "Release to paste", accuracyNote: nil))
            let snapshot = TranscriptSnapshot(runs: [.init(text: text, style: .confirmed)])
            return NSHostingController(rootView: PanelBody(content: content, snapshot: snapshot)).view.fittingSize.height
        }
        let one = try height(sentences: 1)
        let eight = try height(sentences: 8)
        #expect(eight > one)
        #expect(eight - one < 5 * 26)
        #expect(try height(sentences: 30) == eight)
    }

    /// `keepPinned` applies the clamp: at a screen's right edge, and when a drag left the pin
    /// on no screen at all.
    @Test func aResizedPanelIsBroughtBackOntoTheScreen() async throws {
        let screen = try #require(NSScreen.screens.first)
        let visible = screen.visibleFrame
        let pins = [
            NSPoint(x: visible.maxX - 5, y: visible.minY + 96), // at the right edge
            NSPoint(x: -20_000, y: visible.minY + 96), NSPoint(x: 20_000, y: 20_000), // off every screen
            NSPoint(x: visible.midX, y: -20_000), // below: the buttons are at the bottom
        ]
        for pin in pins {
            let lines = Lines()
            let controller = PanelController(host: NSHostingController(rootView: LinesView(lines: lines)))
            controller.panel.layoutIfNeeded()
            controller.pinBottomCenter(at: pin)
            lines.width = 520
            await settle(controller)
            let frame = controller.panel.frame
            #expect(NSScreen.screens.contains { $0.visibleFrame.contains(frame) }, "pin \(pin), frame \(frame)")
        }
    }

    /// Clicks Stop with real events in a shown, all but invisible panel: the action runs, and
    /// neither does the panel become key nor zclack active.
    @Test(arguments: [false, true])
    func aClickOnStopRunsTheAction(hasText: Bool) async throws {
        let content = try #require(PanelContent(
            state: .listening, hasText: hasText, stopHint: "Release to paste", accuracyNote: nil))
        var stops = 0
        let body = PanelBody(content: content, snapshot: TranscriptSnapshot(
            runs: hasText ? [.init(text: "Hello", style: .confirmed)] : []), stop: { stops += 1 })
        let controller = PanelController(host: NSHostingController(rootView: body))
        let panel = controller.panel
        panel.alphaValue = 0.01
        panel.ignoresMouseEvents = true // the owner's clicks pass through; the test sends its own
        let loopGuard = try ResizeLoopGuard(panel)
        defer {
            loopGuard.invalidate()
            controller.hide()
            panel.contentViewController = nil
            panel.close()
        }
        controller.show(interactive: false)
        await settle(controller)
        let wasActive = NSApplication.shared.isActive
        // The button is at the right end of the pill, and of the card's bottom row.
        let size = panel.frame.size
        let point = hasText ? NSPoint(x: size.width - 27, y: 27) : NSPoint(x: size.width - 25, y: size.height / 2)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            panel.sendEvent(event)
        }
        await settle(controller)
        #expect(stops == 1)
        #expect(!panel.isKeyWindow)
        #expect(NSApplication.shared.isActive == wasActive)
    }

    /// Only the newest five lines of a long transcript are drawn: a change in the first line
    /// changes nothing on screen, and a change in the last line does.
    @Test func theCardShowsTheNewestLines() throws {
        func drawn(first: String, last: String) throws -> Data {
            let text = ([first] + (2...9).map { "line \($0)" } + [last]).joined(separator: "\n")
            let content = try #require(PanelContent(
                state: .kept("Copied."), hasText: true, stopHint: "", accuracyNote: nil))
            return try RenderTests.png(PanelBody(content: content, snapshot: TranscriptSnapshot(
                runs: [.init(text: text, style: .confirmed)])), dark: false)
        }
        let original = try drawn(first: "the start", last: "the end")
        #expect(try drawn(first: "something else", last: "the end") == original)
        #expect(try drawn(first: "the start", last: "something else") != original)
    }

    /// VoiceOver gets the whole transcript, in an element no larger than the panel.
    @Test func theTranscriptsAccessibilityElementFitsThePanel() async throws {
        let text = String(repeating: "We should look at the numbers again before the meeting. ", count: 100)
        let content = try #require(PanelContent(
            state: .listening, hasText: true, stopHint: "Release to paste", accuracyNote: nil))
        let body = PanelBody(content: content,
                             snapshot: TranscriptSnapshot(runs: [.init(text: text, style: .confirmed)]))
        let controller = PanelController(host: NSHostingController(rootView: body))
        let panel = controller.panel
        panel.alphaValue = 0.01
        panel.ignoresMouseEvents = true
        let loopGuard = try ResizeLoopGuard(panel)
        defer {
            loopGuard.invalidate()
            controller.hide()
            panel.contentViewController = nil
            panel.close()
        }
        controller.show(interactive: false)
        await settle(controller)
        // SwiftUI builds its accessibility tree only for an assistive app; this says there is one.
        let assistive = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        NSApplication.shared.accessibilitySetValue(true, forAttribute: assistive)
        defer { NSApplication.shared.accessibilitySetValue(false, forAttribute: assistive) }

        // SwiftUI's own elements don't formally adopt `NSAccessibilityProtocol`, so ask by name.
        func read(_ name: String, of element: NSObject) -> Any? {
            element.responds(to: NSSelectorFromString(name)) ? element.value(forKey: name) : nil
        }
        func elements(_ element: Any, depth: Int = 0) -> [NSObject] {
            guard depth < 12, let element = element as? NSObject else { return [] }
            let children = read("accessibilityChildren", of: element) as? [Any] ?? []
            return [element] + children.flatMap { elements($0, depth: depth + 1) }
        }
        func spoken(_ element: NSObject) -> String? {
            ["accessibilityLabel", "accessibilityValue"].lazy
                .compactMap { read($0, of: element) as? String }.first { !$0.isEmpty }
        }
        let root = try #require(panel.contentView)
        _ = elements(root)
        await settle(controller) // the tree is built on the next turn of the run loop
        let transcripts = elements(root).filter { spoken($0)?.contains("numbers again") == true }
        #expect(transcripts.count == 1)
        let transcript = try #require(transcripts.first)
        #expect(spoken(transcript) == text)
        let frame = try #require(read("accessibilityFrame", of: transcript) as? NSValue).rectValue
        #expect(frame.height > 0 && frame.height <= panel.frame.height)
    }

    /// The pill's Stop button, at its right end, takes the first click too.
    @Test func thePillsStopButtonTakesTheFirstClick() throws {
        let content = try #require(PanelContent(
            state: .listening, hasText: false, stopHint: "Release to paste", accuracyNote: nil))
        let host = NSHostingController(rootView: PanelBody(content: content, snapshot: .empty))
        let controller = PanelController(host: host)
        #expect(!controller.panel.canBecomeKey)
        let size = host.view.fittingSize
        #expect(size.height == 38)
        host.view.frame = NSRect(origin: .zero, size: size)
        host.view.layoutSubtreeIfNeeded()
        let point = host.view.convert(NSPoint(x: size.width - 26, y: size.height / 2), to: nil)
        let click = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0,
            windowNumber: controller.panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        let hit = try #require(host.view.hitTest(host.view.superview?.convert(point, from: nil) ?? point))
        #expect(hit.acceptsFirstMouse(for: click))
    }

    /// The spinner is taller than a line of text: it must not make the pill taller.
    @Test func everyPillIsTheSameHeight() throws {
        for state in [AppModel.PanelState.listening, .finishing, .pasted, .nothingHeard] {
            let content = try #require(PanelContent(
                state: state, hasText: false, stopHint: "", accuracyNote: nil))
            let host = NSHostingController(rootView: PanelBody(content: content, snapshot: .empty))
            #expect(host.view.fittingSize.height == 38)
        }
    }

    /// The panel never becomes key while listening, so Stop must act on the click that would
    /// otherwise only activate the window (first mouse).
    @Test func stopButtonTakesTheFirstClickInANonKeyPanel() throws {
        let host = NSHostingController(rootView: PanelStopButton {}.frame(width: 200, height: 100))
        let controller = PanelController(host: host)
        #expect(!controller.panel.canBecomeKey)
        host.view.frame = NSRect(x: 0, y: 0, width: 200, height: 100)
        host.view.layoutSubtreeIfNeeded()
        let center = host.view.convert(NSPoint(x: 100, y: 50), to: nil)
        let click = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown, location: center, modifierFlags: [], timestamp: 0,
            windowNumber: controller.panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        let hit = try #require(host.view.hitTest(host.view.superview?.convert(center, from: nil) ?? center))
        #expect(hit.acceptsFirstMouse(for: click))
    }
}
