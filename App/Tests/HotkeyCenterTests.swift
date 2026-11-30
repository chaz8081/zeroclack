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

    private static let allModifiers = UInt32(cmdKey | controlKey | optionKey | shiftKey)
    private static let f19 = HotkeyCenter.Shortcut(keyCode: UInt32(kVK_F19), modifiers: allModifiers, display: "⌃⌥⇧⌘F19")
    private static let f18 = HotkeyCenter.Shortcut(keyCode: UInt32(kVK_F18), modifiers: allModifiers, display: "⌃⌥⇧⌘F18")

    private func registrationStatus(_ body: () throws -> Void) -> OSStatus? {
        do {
            try body()
            return nil
        } catch let error as HotkeyCenter.RegistrationError {
            return error.status
        } catch {
            Issue.record("unexpected error \(error)")
            return nil
        }
    }

    @Test func secondIdenticalRegistrationOnAnotherCenterThrows() throws {
        let first = HotkeyCenter()
        let second = HotkeyCenter()
        defer {
            first.invalidate()
            second.invalidate()
        }
        try first.register(Self.f19)
        #expect(registrationStatus { try second.register(Self.f19) } == OSStatus(eventHotKeyExistsErr))
    }

    @Test func failedReRegisterKeepsTheWorkingHotkey() throws {
        let center = HotkeyCenter()
        let other = HotkeyCenter()
        let probe = HotkeyCenter()
        defer {
            center.invalidate()
            other.invalidate()
            probe.invalidate()
        }
        try center.register(Self.f19)
        try other.register(Self.f18)
        #expect(registrationStatus { try center.register(Self.f18) } == OSStatus(eventHotKeyExistsErr))
        // F19 is still registered by `center`.
        #expect(registrationStatus { try probe.register(Self.f19) } == OSStatus(eventHotKeyExistsErr))
    }

    @Test func reRegisterMovesTheHotkey() throws {
        let center = HotkeyCenter()
        let probe = HotkeyCenter()
        defer {
            center.invalidate()
            probe.invalidate()
        }
        try center.register(Self.f19)
        try center.register(Self.f19) // same shortcut again: no-op
        try center.register(Self.f18)
        try probe.register(Self.f19) // released by `center`
        #expect(registrationStatus { try probe.register(Self.f18) } == OSStatus(eventHotKeyExistsErr))
    }

    @Test func deinitReleasesTheHotkey() throws {
        do {
            let center = HotkeyCenter()
            try center.register(Self.f19)
        }
        let probe = HotkeyCenter()
        defer { probe.invalidate() }
        try probe.register(Self.f19)
    }

    @Test func errorWordingDependsOnTheStatus() {
        let inUse = HotkeyCenter.RegistrationError(status: OSStatus(eventHotKeyExistsErr)).description
        let other = HotkeyCenter.RegistrationError(status: OSStatus(eventInternalErr)).description
        #expect(inUse.contains("already in use"))
        #expect(!other.contains("in use"))
        #expect(other.contains("\(eventInternalErr)"))
    }

    @Test func systemShortcutConflictAnswersWithoutCrashing() {
        let conflict = HotkeyCenter.systemShortcutConflict(for: .defaultDictation)
        let space = HotkeyCenter.symbolicHotKeys().filter { $0.keyCode == UInt32(kVK_Space) }
        print("systemShortcutConflict(⌃⌥Space) = \(conflict); Space symbolic hot keys: \(space)")
        #expect(!HotkeyCenter.systemShortcutConflict(for: Self.f19))
    }
}
