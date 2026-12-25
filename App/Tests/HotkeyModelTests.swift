import Carbon.HIToolbox
import Testing
import ZclackCore
@testable import Zclack

/// `HotkeyModel` (ADR-014), as part of the app model.
extension AppModelTests {
    @Test func hotkeyModeDefaultsToHoldToTalkAndPersists() {
        let model = makeModel()
        #expect(model.hotkey.mode == .holdToTalk)
        model.hotkey.mode = .toggle
        #expect(makeModel().hotkey.mode == .toggle)
    }

    typealias Shortcut = HotkeyCenter.Shortcut

    /// Shortcuts nothing else uses, so tests never clash with real apps. Each test uses its own
    /// keys, since tests run in parallel. HotkeyCenterTests use F18 and F19.
    static func rare(_ keyCode: Int) -> Shortcut {
        Shortcut(keyCode: UInt32(keyCode), modifiers: UInt32(cmdKey | controlKey | optionKey | shiftKey))
    }

    /// Whether `shortcut` is free, that is, not registered by the model under test.
    func isFree(_ shortcut: Shortcut) -> Bool {
        let probe = HotkeyCenter()
        defer { probe.invalidate() }
        return (try? probe.register(shortcut)) != nil
    }

    @Test func shortcutDefaultsToControlOptionSpaceAndPersists() {
        let model = makeModel()
        #expect(model.hotkey.shortcut == .defaultDictation)
        #expect(model.hotkey.shortcutDisplay == "⌃⌥Space")
        let new = Self.rare(kVK_F20)
        #expect(model.hotkey.changeShortcut(new))
        #expect(model.hotkey.shortcutDisplay == "⌃⌥⇧⌘F20")
        #expect(makeModel().hotkey.shortcut == new)
        model.hotkey.resetShortcut()
        #expect(model.hotkey.shortcut == .defaultDictation)
        #expect(makeModel().hotkey.shortcut == .defaultDictation)
    }

    @Test func anUnusableStoredShortcutFallsBackToTheDefault() {
        store.set(kVK_ANSI_K, forKey: "hotkeyKeyCode")
        store.set(0, forKey: "hotkeyModifiers")
        #expect(makeModel().hotkey.shortcut == .defaultDictation)
    }

    @Test func anUnusableShortcutIsRefusedAndExplained() {
        let model = makeModel()
        #expect(!model.hotkey.changeShortcut(Shortcut(keyCode: UInt32(kVK_ANSI_K), modifiers: UInt32(shiftKey))))
        #expect(model.hotkey.shortcut == .defaultDictation)
        #expect(model.hotkey.shortcutMessage == Shortcut.Problem.needsModifier.message)
        #expect(model.hotkey.changeShortcut(Self.rare(kVK_F20)))
        #expect(model.hotkey.shortcutMessage == nil)
    }

    @Test func changingTheShortcutMovesTheRegisteredHotkey() {
        let model = makeModel()
        model.hotkey.changeShortcut(Self.rare(kVK_F13)) // before launch: stored only
        #expect(isFree(Self.rare(kVK_F13)))
        model.hotkey.activate() // launch
        defer { model.hotkey.deactivate() }
        #expect(model.hotkey.error == nil)
        #expect(!isFree(Self.rare(kVK_F13)))
        #expect(model.hotkey.changeShortcut(Self.rare(kVK_F14)))
        #expect(isFree(Self.rare(kVK_F13)))
        #expect(!isFree(Self.rare(kVK_F14)))
    }

    @Test func aShortcutInUseKeepsTheWorkingHotkey() throws {
        let other = HotkeyCenter()
        defer { other.invalidate() }
        try other.register(Self.rare(kVK_F15))
        let model = makeModel()
        model.hotkey.changeShortcut(Self.rare(kVK_F16))
        model.hotkey.activate()
        defer { model.hotkey.deactivate() }
        #expect(!model.hotkey.changeShortcut(Self.rare(kVK_F15)))
        #expect(model.hotkey.shortcut == Self.rare(kVK_F16))
        #expect(model.hotkey.shortcutMessage?.contains("already in use") == true)
        #expect(model.hotkey.shortcutMessage?.contains("⌃⌥⇧⌘F16") == true)
        #expect(model.hotkey.error == nil)
        #expect(!isFree(Self.rare(kVK_F16))) // still zclack's
        #expect(makeModel().hotkey.shortcut == Self.rare(kVK_F16)) // the refused one is not stored
    }

    @Test func recordingTurnsTheHotkeyOffUntilItEnds() {
        let shortcut = Self.rare(kVK_F17)
        let model = makeModel()
        model.hotkey.changeShortcut(shortcut)
        model.hotkey.activate()
        defer { model.hotkey.deactivate() }
        model.hotkey.beginRecording()
        #expect(model.hotkey.isRecording)
        // Pressing the current shortcut now records it instead of starting a dictation.
        #expect(isFree(shortcut))
        model.hotkey.record(.rejected("Try another."))
        #expect(model.hotkey.isRecording)
        #expect(model.hotkey.shortcutMessage == "Try another.")
        model.hotkey.record(.cancel) // Escape
        #expect(!model.hotkey.isRecording)
        #expect(model.hotkey.shortcutMessage == nil)
        #expect(!isFree(shortcut))

        model.hotkey.beginRecording()
        model.hotkey.record(.record(shortcut)) // the same one again
        #expect(!model.hotkey.isRecording)
        #expect(model.hotkey.shortcut == shortcut)
        #expect(!isFree(shortcut))

        model.hotkey.beginRecording()
        model.hotkey.cancelRecording() // the window closed, or zclack lost focus
        #expect(!model.hotkey.isRecording)
        #expect(!isFree(shortcut))
    }

    @Test func noRecordingWhileDictating() async {
        let model = makeModel()
        await startAndHear(model)
        model.hotkey.beginRecording()
        #expect(!model.hotkey.isRecording)
        await model.stopDictation()
        model.hotkey.beginRecording()
        #expect(model.hotkey.isRecording)
        model.hotkey.cancelRecording()
    }

    @Test func aSystemShortcutClashIsCheckedForTheNewShortcut() {
        let taken = Self.rare(kVK_F20)
        let model = makeModel(systemConflict: { $0 == taken || $0 == .defaultDictation })
        model.hotkey.changeShortcut(taken)
        #expect(model.hotkey.warning?.contains("⌃⌥⇧⌘F20") == true)
        #expect(model.hotkey.warning?.contains("Keyboard Shortcuts") == true)
        model.hotkey.changeShortcut(Self.rare(kVK_F13))
        #expect(model.hotkey.warning == nil)
        model.hotkey.resetShortcut()
        #expect(model.hotkey.warning?.contains("Input Sources") == true)
    }

    @Test func commandWithThePasteKeyIsRefused() {
        let model = makeModel()
        let paste = Shortcut(keyCode: UInt32(PasteKey.current()), modifiers: UInt32(cmdKey))
        #expect(!model.hotkey.changeShortcut(paste))
        #expect(model.hotkey.shortcutMessage == Shortcut.Problem.pasteKey.message)
        #expect(model.hotkey.shortcut == .defaultDictation)
    }

    @Test func startingADictationEndsRecording() async {
        let shortcut = Shortcut(keyCode: UInt32(kVK_F15), modifiers: UInt32(cmdKey | controlKey | optionKey))
        let model = makeModel()
        model.hotkey.changeShortcut(shortcut)
        model.hotkey.activate()
        defer { model.hotkey.deactivate() }
        model.hotkey.beginRecording()
        #expect(isFree(shortcut))
        model.toggleFromMenu() // the menu's Start Dictation
        #expect(!model.hotkey.isRecording)
        #expect(!isFree(shortcut)) // the hotkey works again, so it can stop this dictation
        #expect(model.panel.state == .listening)
        await model.stopDictation()
    }

    @Test func noShortcutChangeWhileDictating() async {
        let model = makeModel()
        await startAndHear(model)
        #expect(!model.hotkey.changeShortcut(Self.rare(kVK_F20)))
        #expect(model.hotkey.shortcut == .defaultDictation)
        #expect(model.hotkey.shortcutMessage != nil)
        await model.stopDictation()
        #expect(model.hotkey.changeShortcut(Self.rare(kVK_F20)))
    }

    @Test func refusedChangeSaysWhenNoHotkeyIsActiveAndRetriesLater() throws {
        let modifiers = UInt32(cmdKey | controlKey | optionKey) // no ⇧: apart from the other tests' keys
        let held = Shortcut(keyCode: UInt32(kVK_F13), modifiers: modifiers)
        let alsoHeld = Shortcut(keyCode: UInt32(kVK_F14), modifiers: modifiers)
        let other = HotkeyCenter()
        defer { other.invalidate() }
        try other.register(held)
        let another = HotkeyCenter()
        defer { another.invalidate() }
        try another.register(alsoHeld)
        let model = makeModel()
        model.hotkey.changeShortcut(held)
        model.hotkey.activate() // another app holds it at launch
        defer { model.hotkey.deactivate() }
        #expect(model.hotkey.error != nil)
        #expect(!model.hotkey.changeShortcut(alsoHeld))
        #expect(model.hotkey.shortcutMessage?.contains("Still using") == false)
        #expect(model.hotkey.shortcutMessage?.contains("No hotkey is active") == true)

        other.invalidate() // the other app let go
        model.hotkey.retryIfNeeded() // zclack became active
        #expect(model.hotkey.error == nil)
        #expect(!isFree(held))
    }

    @Test func aHotkeyThatTakesACharacterFromTypingSaysSoButIsNoProblem() {
        let optionE = HotkeyCenter.Shortcut(keyCode: UInt32(kVK_ANSI_E), modifiers: UInt32(optionKey))
        let model = makeModel(takenCharacter: { $0 == optionE ? "´" : nil })
        #expect(model.hotkey.note == nil)
        let problem = model.menuStatus.problem
        #expect(model.hotkey.changeShortcut(optionE))
        #expect(model.hotkey.note?.contains("normally types ´") == true)
        #expect(model.hotkey.warning == nil)
        #expect(model.menuStatus.problem == problem)
        model.hotkey.resetShortcut()
        #expect(model.hotkey.note == nil)
    }

    @Test func aLayoutChangeThatMakesTheHotkeyReservedWarns() {
        let dvorak = HotkeyCenter.Shortcut.ReservedKeys(paste: UInt32(kVK_ANSI_Period), standard: [])
        /// The current layout's reserved keys, switched by the test.
        @MainActor final class Layout { var keys = HotkeyCenter.Shortcut.ReservedKeys.us }
        let layout = Layout()
        let model = makeModel(reservedKeys: { layout.keys })
        let commandPeriod = HotkeyCenter.Shortcut(keyCode: UInt32(kVK_ANSI_Period), modifiers: UInt32(cmdKey))
        #expect(model.hotkey.changeShortcut(commandPeriod)) // ⌘. on a US layout
        #expect(model.hotkey.warning == nil)

        layout.keys = dvorak // that key now types "v": the hotkey is ⌘V
        model.hotkey.inputSourceChanged()
        #expect(model.hotkey.shortcut == commandPeriod) // never changed behind the user's back
        #expect(model.hotkey.warning?.contains("pick another in Settings") == true)

        layout.keys = .us
        model.hotkey.inputSourceChanged()
        #expect(model.hotkey.warning == nil)
    }
}
