import AppKit
import Carbon.HIToolbox
import Testing
@testable import Zclack

/// The recorder's pure parts: modifier mapping, display text, validation, key-down outcome.
@Suite struct ShortcutTests {
    private typealias Shortcut = HotkeyCenter.Shortcut

    @Test func eventFlagsMapToCarbonModifiers() {
        #expect(Shortcut.carbonModifiers(from: []) == 0)
        #expect(Shortcut.carbonModifiers(from: .control) == UInt32(controlKey))
        #expect(Shortcut.carbonModifiers(from: .option) == UInt32(optionKey))
        #expect(Shortcut.carbonModifiers(from: .shift) == UInt32(shiftKey))
        #expect(Shortcut.carbonModifiers(from: .command) == UInt32(cmdKey))
        #expect(Shortcut.carbonModifiers(from: [.control, .option, .shift, .command])
            == UInt32(controlKey | optionKey | shiftKey | cmdKey))
        // Caps Lock, fn and the numeric-pad flag are not part of a shortcut.
        #expect(Shortcut.carbonModifiers(from: [.capsLock, .function, .numericPad, .option]) == UInt32(optionKey))
    }

    @Test func displayListsModifiersInApplesOrder() {
        let all = Shortcut(keyCode: UInt32(kVK_ANSI_K), modifiers: UInt32(cmdKey | shiftKey | optionKey | controlKey))
        #expect(all.display == "⌃⌥⇧⌘K")
        #expect(Shortcut.defaultDictation.display == "⌃⌥Space")
        #expect(Shortcut(keyCode: UInt32(kVK_F5), modifiers: 0).display == "F5")
        #expect(Shortcut(keyCode: UInt32(kVK_ANSI_1), modifiers: UInt32(cmdKey)).display == "⌘1")
    }

    @Test func commonKeysHaveNames() {
        let names: [Int: String] = [
            kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
            kVK_Escape: "⎋", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
            kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟", kVK_F1: "F1", kVK_F12: "F12",
            kVK_F19: "F19", kVK_F20: "F20", kVK_ANSI_KeypadEnter: "⌤", kVK_ANSI_Keypad7: "Keypad 7",
            kVK_ANSI_Z: "Z", kVK_ANSI_0: "0", kVK_ANSI_Slash: "/", kVK_ANSI_Grave: "`",
        ]
        for (code, name) in names {
            #expect(Shortcut(keyCode: UInt32(code), modifiers: 0).display == name, "key \(code)")
        }
        #expect(Shortcut(keyCode: 0x7F, modifiers: UInt32(controlKey)).display == "⌃Key 127")
    }

    @Test func characterKeysUseTheLayoutsNameWhenGiven() {
        // On Dvorak the key at QWERTY's "S" types "o": the shortcut is shown as it is typed.
        let shortcut = Shortcut(keyCode: UInt32(kVK_ANSI_S), modifiers: UInt32(controlKey | optionKey))
        #expect(shortcut.display(characterName: { $0 == UInt32(kVK_ANSI_S) ? "o" : nil }) == "⌃⌥O")
        #expect(shortcut.display(characterName: { _ in nil }) == "⌃⌥S")
        // Named keys keep their names whatever the layout says.
        #expect(Shortcut.defaultDictation.display(characterName: { _ in " " }) == "⌃⌥Space")
        #expect(Shortcut(keyCode: UInt32(kVK_ANSI_Keypad1), modifiers: 0).display(characterName: { _ in "1" }) == "Keypad 1")
    }

    @Test func aShortcutNeedsControlOptionOrCommandUnlessItIsAFunctionKey() {
        #expect(Shortcut.defaultDictation.problem == nil)
        #expect(Shortcut(keyCode: UInt32(kVK_ANSI_K), modifiers: UInt32(cmdKey)).problem == nil)
        #expect(Shortcut(keyCode: UInt32(kVK_ANSI_K), modifiers: UInt32(optionKey | shiftKey)).problem == nil)
        #expect(Shortcut(keyCode: UInt32(kVK_ANSI_K), modifiers: 0).problem == .needsModifier)
        #expect(Shortcut(keyCode: UInt32(kVK_Space), modifiers: UInt32(shiftKey)).problem == .needsModifier)
        #expect(Shortcut(keyCode: UInt32(kVK_F13), modifiers: 0).problem == nil)
        #expect(Shortcut(keyCode: UInt32(kVK_F1), modifiers: UInt32(shiftKey)).problem == nil)
        #expect(Shortcut.Problem.needsModifier.message.contains("⌃"))
    }

    @Test func keyDownOutcome() {
        typealias Recording = ShortcutRecording
        #expect(Recording.outcome(keyCode: UInt16(kVK_Escape), flags: []) == .cancel)
        // Caps Lock on does not turn Escape into a shortcut.
        #expect(Recording.outcome(keyCode: UInt16(kVK_Escape), flags: .capsLock) == .cancel)
        #expect(Recording.outcome(keyCode: UInt16(kVK_Escape), flags: [.control, .option])
            == .record(Shortcut(keyCode: UInt32(kVK_Escape), modifiers: UInt32(controlKey | optionKey))))
        #expect(Recording.outcome(keyCode: UInt16(kVK_Space), flags: [.control, .option]) == .record(.defaultDictation))
        #expect(Recording.outcome(keyCode: UInt16(kVK_ANSI_A), flags: .shift)
            == .rejected(Shortcut.Problem.needsModifier.message))
        #expect(Recording.outcome(keyCode: UInt16(kVK_F6), flags: .function)
            == .record(Shortcut(keyCode: UInt32(kVK_F6), modifiers: 0)))
    }

    @Test func modifiersHeldSoFarReadLikeTheShortcut() {
        #expect(ShortcutRecording.modifierSymbols(for: [.command, .control]) == "⌃⌘")
        #expect(ShortcutRecording.modifierSymbols(for: []) == "")
    }
}
