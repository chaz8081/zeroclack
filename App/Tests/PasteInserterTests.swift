import AppKit
import Testing
import ZclackCore
@testable import Zclack

@MainActor
private final class FakeEnvironment: InsertionEnvironment {
    var isSecureInputActive = false
    var canPostEvents = true
    var pastes = 0
    var onPaste: (() -> Void)?
    func waitForModifierRelease(timeout: Duration) async {}
    func postCommandV() {
        pastes += 1
        onPaste?()
    }
}

@MainActor
@Suite struct PasteInserterTests {
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("dev.zclack.tests.\(UUID().uuidString)"))
    private let environment = FakeEnvironment()
    private let custom = NSPasteboard.PasteboardType("dev.zclack.tests.custom")

    private func inserter() -> PasteInserter {
        PasteInserter(pasteboard: pasteboard, environment: environment, restoreDelay: .zero)
    }

    private func putOldContents() {
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString("old", forType: .string)
        item.setData(Data([1, 2, 3]), forType: custom)
        pasteboard.writeObjects([item])
    }

    @Test func pastesThenRestoresEveryPreviousType() async {
        putOldContents()
        var duringPaste: (String?, Bool)?
        environment.onPaste = {
            let transient = self.pasteboard.pasteboardItems?.first?.types.contains(.init("org.nspasteboard.TransientType")) ?? false
            duringPaste = (self.pasteboard.string(forType: .string), transient)
        }
        let outcome = await inserter().insert("new text")
        #expect(outcome == .pasted)
        #expect(environment.pastes == 1)
        #expect(duringPaste?.0 == "new text")
        #expect(duringPaste?.1 == true)
        #expect(pasteboard.string(forType: .string) == "old")
        #expect(pasteboard.data(forType: custom) == Data([1, 2, 3]))
        pasteboard.releaseGlobally()
    }

    @Test func leavesClipboardAloneIfSomethingElseChangedIt() async {
        putOldContents()
        environment.onPaste = {
            self.pasteboard.clearContents()
            self.pasteboard.setString("other", forType: .string)
        }
        _ = await inserter().insert("new text")
        #expect(pasteboard.string(forType: .string) == "other")
        pasteboard.releaseGlobally()
    }

    @Test func secureInputBlocksInsertionAndLeavesClipboardUntouched() async {
        putOldContents()
        environment.isSecureInputActive = true
        #expect(await inserter().insert("secret") == .blockedBySecureInput)
        #expect(environment.pastes == 0)
        #expect(pasteboard.string(forType: .string) == "old")
        pasteboard.releaseGlobally()
    }

    @Test func withoutAccessibilityTheTextIsLeftOnTheClipboard() async {
        putOldContents()
        environment.canPostEvents = false
        #expect(await inserter().insert("new text") == .copiedOnly)
        #expect(environment.pastes == 0)
        #expect(pasteboard.string(forType: .string) == "new text")
        pasteboard.releaseGlobally()
    }

    @Test func emptyClipboardIsRestoredAsEmpty() async {
        pasteboard.clearContents()
        _ = await inserter().insert("new text")
        #expect(pasteboard.string(forType: .string) == nil)
        pasteboard.releaseGlobally()
    }
}
