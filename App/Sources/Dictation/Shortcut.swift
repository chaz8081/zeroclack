import AppKit
import Carbon.HIToolbox

/// Display text and validation for a hotkey (ADR-014). Pure: unit-tested without a keyboard.
extension HotkeyCenter.Shortcut {
    enum Problem: Equatable {
        /// No ⌃, ⌥ or ⌘ on a key that types something: the hotkey would take that key from every app.
        case needsModifier

        var message: String {
            switch self {
            case .needsModifier: "Use at least one of ⌃, ⌥ or ⌘, or a function key (F1–F20)."
            }
        }
    }

    /// The Carbon modifier mask for the ⌃ ⌥ ⇧ ⌘ keys in `flags`. Caps Lock, fn and the
    /// numeric-pad flag are not part of a shortcut.
    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var modifiers: UInt32 = 0
        if flags.contains(.control) { modifiers |= UInt32(controlKey) }
        if flags.contains(.option) { modifiers |= UInt32(optionKey) }
        if flags.contains(.shift) { modifiers |= UInt32(shiftKey) }
        if flags.contains(.command) { modifiers |= UInt32(cmdKey) }
        return modifiers
    }

    /// Why this can't be zclack's hotkey, or nil if it can.
    var problem: Problem? {
        let required = UInt32(controlKey | optionKey | cmdKey)
        if modifiers & required == 0, !Self.functionKeys.contains(Int(keyCode)) { return .needsModifier }
        return nil
    }

    /// "⌃⌥Space", with US key names for character keys. The app shows `display(characterName:)`
    /// with the current keyboard layout's names.
    var display: String { display(characterName: { _ in nil }) }

    /// Modifiers in Apple's order (⌃⌥⇧⌘), then the key. `characterName` names a character key
    /// (letters, digits, punctuation) as the current layout types it; nil falls back to the US
    /// name. Named keys (Space, arrows, F-keys, keypad) ignore it.
    func display(characterName: (UInt32) -> String?) -> String {
        Self.modifierSymbols(modifiers) + keyName(characterName: characterName)
    }

    static func modifierSymbols(_ modifiers: UInt32) -> String {
        var text = ""
        if modifiers & UInt32(controlKey) != 0 { text += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { text += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { text += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { text += "⌘" }
        return text
    }

    private func keyName(characterName: (UInt32) -> String?) -> String {
        let code = Int(keyCode)
        if let name = Self.namedKeys[code] { return name }
        if let name = characterName(keyCode)?.trimmingCharacters(in: .whitespacesAndNewlines),
           name.count == 1, !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
            return name.uppercased()
        }
        return Self.usCharacterKeys[code] ?? "Key \(code)"
    }

    /// The name of `keyCode`'s character under the current keyboard layout, or nil. TIS calls
    /// belong on the main thread.
    @MainActor
    static func currentLayoutName(for keyCode: UInt32) -> String? {
        guard let layout = PasteKey.currentLayoutData() else { return nil }
        return PasteKey.translate(keyCode: CGKeyCode(keyCode), modifiers: 0, layoutData: layout)
    }

    /// F1–F20: a hotkey on its own is fine, nobody types with them.
    static let functionKeys: Set<Int> = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
    ]

    /// Keys whose name doesn't depend on the keyboard layout.
    private static let namedKeys: [Int: String] = {
        var names: [Int: String] = [
            kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
            kVK_Escape: "⎋", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
            kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟", kVK_Help: "Help",
            kVK_ANSI_KeypadEnter: "⌤", kVK_ANSI_KeypadClear: "⌧",
            kVK_ANSI_KeypadDecimal: "Keypad .", kVK_ANSI_KeypadMultiply: "Keypad *", kVK_ANSI_KeypadPlus: "Keypad +",
            kVK_ANSI_KeypadDivide: "Keypad /", kVK_ANSI_KeypadMinus: "Keypad -", kVK_ANSI_KeypadEquals: "Keypad =",
        ]
        let fKeys = [
            kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
            kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
        ]
        for (index, code) in fKeys.enumerated() { names[code] = "F\(index + 1)" }
        let keypad = [
            kVK_ANSI_Keypad0, kVK_ANSI_Keypad1, kVK_ANSI_Keypad2, kVK_ANSI_Keypad3, kVK_ANSI_Keypad4,
            kVK_ANSI_Keypad5, kVK_ANSI_Keypad6, kVK_ANSI_Keypad7, kVK_ANSI_Keypad8, kVK_ANSI_Keypad9,
        ]
        for (digit, code) in keypad.enumerated() { names[code] = "Keypad \(digit)" }
        return names
    }()

    /// What each character key types on a US keyboard (the `kVK_ANSI_*` names).
    private static let usCharacterKeys: [Int: String] = [
        kVK_ANSI_A: "A", kVK_ANSI_B: "B", kVK_ANSI_C: "C", kVK_ANSI_D: "D", kVK_ANSI_E: "E", kVK_ANSI_F: "F",
        kVK_ANSI_G: "G", kVK_ANSI_H: "H", kVK_ANSI_I: "I", kVK_ANSI_J: "J", kVK_ANSI_K: "K", kVK_ANSI_L: "L",
        kVK_ANSI_M: "M", kVK_ANSI_N: "N", kVK_ANSI_O: "O", kVK_ANSI_P: "P", kVK_ANSI_Q: "Q", kVK_ANSI_R: "R",
        kVK_ANSI_S: "S", kVK_ANSI_T: "T", kVK_ANSI_U: "U", kVK_ANSI_V: "V", kVK_ANSI_W: "W", kVK_ANSI_X: "X",
        kVK_ANSI_Y: "Y", kVK_ANSI_Z: "Z",
        kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3", kVK_ANSI_4: "4",
        kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7", kVK_ANSI_8: "8", kVK_ANSI_9: "9",
        kVK_ANSI_Minus: "-", kVK_ANSI_Equal: "=", kVK_ANSI_LeftBracket: "[", kVK_ANSI_RightBracket: "]",
        kVK_ANSI_Semicolon: ";", kVK_ANSI_Quote: "'", kVK_ANSI_Comma: ",", kVK_ANSI_Period: ".",
        kVK_ANSI_Slash: "/", kVK_ANSI_Backslash: "\\", kVK_ANSI_Grave: "`", kVK_ISO_Section: "§",
    ]
}

/// What the Settings recorder does with a key-down it captured in zclack's own window (ADR-014).
enum ShortcutRecording {
    enum Outcome: Equatable {
        /// Escape on its own: stop recording, keep the current hotkey.
        case cancel
        case record(HotkeyCenter.Shortcut)
        /// Not usable; keep recording so the user can try another.
        case rejected(String)
    }

    static func outcome(keyCode: UInt16, flags: NSEvent.ModifierFlags) -> Outcome {
        let shortcut = HotkeyCenter.Shortcut(
            keyCode: UInt32(keyCode), modifiers: HotkeyCenter.Shortcut.carbonModifiers(from: flags))
        if Int(keyCode) == kVK_Escape, shortcut.modifiers == 0 { return .cancel }
        if let problem = shortcut.problem { return .rejected(problem.message) }
        return .record(shortcut)
    }

    /// The modifiers held so far, shown while recording.
    static func modifierSymbols(for flags: NSEvent.ModifierFlags) -> String {
        HotkeyCenter.Shortcut.modifierSymbols(HotkeyCenter.Shortcut.carbonModifiers(from: flags))
    }
}
