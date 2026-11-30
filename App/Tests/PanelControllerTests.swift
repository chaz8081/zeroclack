import AppKit
import Observation
import SwiftUI
import Testing
@testable import Zclack

@MainActor
@Observable
private final class Lines {
    var count = 1
}

private struct LinesView: View {
    let lines: Lines

    var body: some View {
        VStack {
            ForEach(0..<lines.count, id: \.self) { Text("Line \($0)") }
        }
        .padding(16)
        .frame(width: TranscriptView.width)
    }
}

/// Never shows the panel: AppKit sizes an off-screen window the same way.
@MainActor
@Suite struct PanelControllerTests {
    @Test func pinningMovesOnlyTheBottomEdge() {
        let frame = NSRect(x: 40, y: -60, width: 560, height: 200)
        #expect(PanelController.frame(frame, pinningBottomTo: 96) == NSRect(x: 40, y: 96, width: 560, height: 200))
        #expect(PanelController.frame(NSRect(x: 40, y: 96, width: 560, height: 200), pinningBottomTo: 96) == nil)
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
        controller.pinBottom(at: 96)
        let small = controller.panel.frame
        #expect(small.minY == 96)
        #expect(small.width == TranscriptView.width)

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
        controller.pinBottom(at: 96)
        controller.panel.setFrameOrigin(NSPoint(x: 10, y: 300)) // what a drag does

        lines.count = 5
        await settle(controller)
        #expect(controller.panel.frame.minY == 300)
        #expect(controller.panel.frame.minX == 10)
    }
}
