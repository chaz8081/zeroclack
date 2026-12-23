import AppKit
import Testing
@testable import Zclack

/// The test host is never activated, as when macOS refuses zclack's activation.
@MainActor
@Suite(.serialized)
struct WindowFrontTests {
    /// All but invisible, and clicks go through it.
    private func makeWindow(id: String? = nil) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 80, height: 40), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0.01
        window.ignoresMouseEvents = true
        window.identifier = id.map { NSUserInterfaceItemIdentifier($0) }
        return window
    }

    /// Whether no other app's normal window is in front of `window`. nil: not on screen yet.
    private func isInFront(_ window: NSWindow) -> Bool? {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let normal = windows.filter { $0[kCGWindowLayer as String] as? Int == 0 }
        guard let index = normal.firstIndex(where: { $0[kCGWindowNumber as String] as? Int == window.windowNumber }) else { return nil }
        return normal[..<index].allSatisfy { $0[kCGWindowOwnerPID as String] as? Int32 == getpid() }
    }

    private func comesToFront(_ window: NSWindow) async -> Bool {
        for _ in 0..<100 {
            if isInFront(window) == true { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    @Test func aWindowIsRaisedAboveTheActiveAppWithoutActivation() async {
        let window = makeWindow()
        defer { window.close() }
        WindowFront.raise(window)
        #expect(await comesToFront(window))
    }

    @Test func openingASceneRaisesTheWindowWithItsID() async {
        var steps: [String] = []
        var opened: NSWindow?
        defer { opened?.close() }
        WindowFront.open("window-front-test", activate: { steps.append("activate") }) { id in
            steps.append("open \(id)")
            opened = makeWindow(id: id)
            opened?.orderFront(nil) // like openWindow: behind the active app
        }
        #expect(steps == ["activate", "open window-front-test"])
        if let opened { #expect(await comesToFront(opened)) }
    }

    @Test func aSceneWithoutAWindowIsNotAnError() {
        WindowFront.open("window-front-none", activate: {}) { _ in }
    }
}
