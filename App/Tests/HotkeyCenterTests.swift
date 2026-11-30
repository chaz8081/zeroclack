import Carbon.HIToolbox
import Testing
@testable import Zclack

@MainActor
@Suite struct HotkeyCenterTests {
    @Test func registersAndInvalidatesAnUnusedShortcut() throws {
        let center = HotkeyCenter()
        let rare = HotkeyCenter.Shortcut(
            keyCode: UInt32(kVK_F19), modifiers: UInt32(cmdKey | controlKey | optionKey | shiftKey), display: "⌃⌥⇧⌘F19")
        try center.register(rare)
        center.invalidate()
    }

    @Test func defaultShortcutIsControlOptionSpace() {
        let shortcut = HotkeyCenter.Shortcut.defaultDictation
        #expect(shortcut.keyCode == UInt32(kVK_Space))
        #expect(shortcut.modifiers == UInt32(controlKey | optionKey))
        #expect(shortcut.display == "⌃⌥Space")
    }
}
