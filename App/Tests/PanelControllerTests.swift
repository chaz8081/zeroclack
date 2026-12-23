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
        // Dragged down over the Dock: it stays where the user put it.
        #expect(PanelController.frame(card, pinnedTo: NSPoint(x: 500, y: -20),
                                      within: visible)?.origin == NSPoint(x: 240, y: -20))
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

    /// The pill is small and its Stop button sits at its right end: a dictation started from
    /// the menu must stop on the first click there too.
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
