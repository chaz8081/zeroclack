import Carbon.HIToolbox

/// A global hotkey through Carbon `RegisterEventHotKey` (spec §5): press and release events,
/// no Input Monitoring permission, allowed in the App Sandbox. Lives for the app's lifetime;
/// call `invalidate()` to tear down.
@MainActor
final class HotkeyCenter {
    struct Shortcut: Equatable, Sendable {
        var keyCode: UInt32
        /// Carbon modifier mask (`controlKey`, `optionKey`, `cmdKey`, `shiftKey`).
        var modifiers: UInt32
        var display: String

        /// ADR-009 default.
        static let defaultDictation = Shortcut(
            keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey), display: "⌃⌥Space")
    }

    struct RegistrationError: Error, CustomStringConvertible {
        let status: OSStatus
        var description: String { "The hotkey is unavailable (error \(status)). Another app may be using it." }
    }

    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private static let signature: OSType = 0x7A63_6C6B // 'zclk'

    func register(_ shortcut: Shortcut) throws {
        unregister()
        if handlerRef == nil {
            var types = [
                EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
            ]
            let status = InstallEventHandler(
                GetApplicationEventTarget(), hotkeyEventHandler, types.count, &types,
                Unmanaged.passUnretained(self).toOpaque(), &handlerRef)
            guard status == noErr else { throw RegistrationError(status: status) }
        }
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            shortcut.keyCode, shortcut.modifiers, EventHotKeyID(signature: Self.signature, id: 1),
            GetApplicationEventTarget(), 0, &ref)
        guard status == noErr else { throw RegistrationError(status: status) }
        hotKeyRef = ref
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
    }

    func invalidate() {
        unregister()
        if let handlerRef {
            RemoveEventHandler(handlerRef)
            self.handlerRef = nil
        }
    }

    fileprivate func handle(kind: UInt32) {
        switch Int(kind) {
        case kEventHotKeyPressed: onPress?()
        case kEventHotKeyReleased: onRelease?()
        default: break
        }
    }
}

/// Carbon calls this on the main thread.
private func hotkeyEventHandler(
    _ next: EventHandlerCallRef?, _ event: EventRef?, _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let event, let userData else { return OSStatus(eventNotHandledErr) }
    let kind = GetEventKind(event)
    let center = Unmanaged<HotkeyCenter>.fromOpaque(userData).takeUnretainedValue()
    MainActor.assumeIsolated { center.handle(kind: kind) }
    return noErr
}
