import AppKit
import Observation
import SwiftUI
import Testing
import ZclackCore
@testable import Zclack

/// What `AppModel` gives the panel, set by the test.
@MainActor
@Observable
private final class Screen {
    var content: PanelContent?
    var snapshot = TranscriptSnapshot.empty
}

private struct ScreenView: View {
    let screen: Screen

    var body: some View {
        PanelRoot(content: screen.content, snapshot: screen.snapshot, level: { 0.7 })
    }
}

@MainActor
private final class Count {
    var resizes = 0
    var size = NSSize.zero
}

/// Shows the real panel, all but invisible, with the real content, and takes it through every
/// state. Only a shown window in a running app lays itself out the way the app's does: a size
/// that is not a whole number of points, or no size at all, made AppKit resize it without end
/// until the app crashed.
@MainActor
@Suite struct PanelSizingTests {
    @Test func everyChangeResizesTheShownPanelAtMostTwice() async throws {
        let screen = Screen()
        let host = NSHostingController(rootView: ScreenView(screen: screen))
        let controller = PanelController(host: host)
        let panel = controller.panel
        panel.alphaValue = 0.01
        panel.ignoresMouseEvents = true

        // The content view's size changes with each window resize, and says so while the resize
        // is under way: a loop that never returns to the run loop is still seen, and stopped.
        let content = try #require(panel.contentView)
        content.postsFrameChangedNotifications = true
        let count = Count()
        let observer = NotificationCenter.default.addObserver(
            forName: NSView.frameDidChangeNotification, object: content, queue: nil
        ) { _ in
            MainActor.assumeIsolated {
                guard content.frame.size != count.size else { return }
                count.size = content.frame.size
                count.resizes += 1
                if count.resizes == 6 {
                    // Takes the SwiftUI view out of the window, which ends the loop at once.
                    panel.orderOut(nil)
                    panel.contentViewController = nil
                    panel.contentView = NSView()
                }
            }
        }
        defer {
            NotificationCenter.default.removeObserver(observer)
            controller.hide()
            panel.contentViewController = nil
            panel.close()
        }

        let listening = AppModel.PanelState.listening
        func words(_ lines: Int) -> String {
            String(repeating: "We should look at the numbers again before the meeting. ", count: lines)
        }
        var changes: [(String, AppModel.PanelState, String)] = [("listening", listening, "")]
        changes += (1...9).map { ("\($0) sentences", listening, words($0)) }
        changes += [
            ("finishing", .finishing, words(9)), ("pasted", .pasted, words(9)),
            ("hidden", .hidden, ""), ("listening again", listening, ""), ("a word", listening, "Hello"),
            ("nothing heard", .nothingHeard, ""),
            ("a short notice", .notice("No microphone."), ""),
            ("a long notice", .notice("The microphone was disconnected, so dictation stopped. "
                + "Your text was pasted, but the end may be missing."), ""),
            ("kept", .kept("Copied. Press ⌘V to paste."), words(2)),
            ("kept without text", .kept("Couldn't start: No microphone."), ""),
            ("hidden again", .hidden, ""), ("finishing after hidden", .finishing, ""),
            ("hidden at last", .hidden, ""), ("a card after hidden", listening, words(3)),
        ]
        for (name, state, text) in changes {
            count.resizes = 0
            screen.snapshot = text.isEmpty ? .empty
                : TranscriptSnapshot(runs: [.init(text: text, style: .confirmed)])
            screen.content = PanelContent(state: state, hasText: !text.isEmpty, stopHint: "Release to paste",
                                          accuracyNote: "Basic accuracy")
            if state == .hidden {
                controller.hide()
            } else {
                if case .kept = state { controller.show(interactive: true) } else { controller.show(interactive: false) }
            }
            try await Task.sleep(for: .milliseconds(250))
            try #require(count.resizes <= 2, "\(name): the panel resized \(count.resizes) times")
            #expect(!panel.isKeyWindow)
        }
    }
}
