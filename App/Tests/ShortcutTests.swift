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

    @Test func commandWithThePasteKeyOrAnEditingKeyIsRefused() {
        let command = UInt32(cmdKey)
        // zclack's own ⌘V would press the hotkey.
        #expect(Shortcut(keyCode: UInt32(kVK_ANSI_V), modifiers: command).problem == .pasteKey)
        for code in [kVK_ANSI_C, kVK_ANSI_X, kVK_ANSI_Z, kVK_ANSI_A, kVK_ANSI_Q, kVK_ANSI_W] {
            #expect(Shortcut(keyCode: UInt32(code), modifiers: command).problem == .standardCommand, "key \(code)")
        }
        // With another modifier they are not every app's shortcuts.
        #expect(Shortcut(keyCode: UInt32(kVK_ANSI_V), modifiers: command | UInt32(shiftKey)).problem == nil)
        #expect(Shortcut(keyCode: UInt32(kVK_ANSI_C), modifiers: command | UInt32(controlKey)).problem == nil)
        #expect(Shortcut(keyCode: UInt32(kVK_ANSI_K), modifiers: command).problem == nil)
        #expect(Shortcut.Problem.pasteKey.message.contains("⌘V"))
        #expect(Shortcut.Problem.standardCommand.message.contains("⌘C"))
    }

    @Test func reservedKeysFollowTheLayout() {
        // Dvorak: "v" is typed by QWERTY's period key, "c" by QWERTY's I.
        let dvorak = Shortcut.ReservedKeys(paste: UInt32(kVK_ANSI_Period), standard: [UInt32(kVK_ANSI_I)])
        let command = UInt32(cmdKey)
        #expect(Shortcut(keyCode: UInt32(kVK_ANSI_Period), modifiers: command).problem(reserved: dvorak) == .pasteKey)
        #expect(Shortcut(keyCode: UInt32(kVK_ANSI_I), modifiers: command).problem(reserved: dvorak) == .standardCommand)
        #expect(Shortcut(keyCode: UInt32(kVK_ANSI_V), modifiers: command).problem(reserved: dvorak) == nil)
        #expect(Shortcut.ReservedKeys(layoutData: nil) == .us)
        #expect(ShortcutRecording.outcome(keyCode: UInt16(kVK_ANSI_Period), flags: .command, reserved: dvorak)
            == .rejected(Shortcut.Problem.pasteKey.message))
        #expect(ShortcutRecording.outcome(keyCode: UInt16(kVK_ANSI_V), flags: .command)
            == .rejected(Shortcut.Problem.pasteKey.message))
    }

    @Test func optionWithACharacterKeyTakesItsCharacter() throws {
        let filter = [kTISPropertyInputSourceID as String: "com.apple.keylayout.US"] as CFDictionary
        let sources = TISCreateInputSourceList(filter, true).takeRetainedValue() as? [TISInputSource]
        let raw = try #require(sources?.first.flatMap { TISGetInputSourceProperty($0, kTISPropertyUnicodeKeyLayoutData) })
        let us = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        func taken(_ key: Int, _ modifiers: Int) -> String? {
            Shortcut(keyCode: UInt32(key), modifiers: UInt32(modifiers)).takenCharacter(layoutData: us)
        }
        #expect(taken(kVK_ANSI_E, optionKey) == "´") // starts é, á and so on
        #expect(taken(kVK_ANSI_O, optionKey) == "ø")
        #expect(taken(kVK_ANSI_O, optionKey | shiftKey) == "Ø")
        // These type nothing in other apps.
        #expect(taken(kVK_ANSI_E, optionKey | controlKey) == nil)
        #expect(taken(kVK_ANSI_E, optionKey | cmdKey) == nil)
        #expect(taken(kVK_ANSI_E, controlKey) == nil)
        #expect(taken(kVK_Space, optionKey) == nil)
        #expect(taken(kVK_F5, optionKey) == nil)
        #expect(taken(kVK_LeftArrow, optionKey) == nil)
        #expect(Shortcut(keyCode: UInt32(kVK_ANSI_E), modifiers: UInt32(optionKey)).takenCharacter(layoutData: nil) == nil)
    }

    @Test func modifiersHeldSoFarReadLikeTheShortcut() {
        #expect(ShortcutRecording.modifierSymbols(for: [.command, .control]) == "⌃⌘")
        #expect(ShortcutRecording.modifierSymbols(for: []) == "")
    }
}
