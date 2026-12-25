import Carbon.HIToolbox

/// A global hotkey through Carbon `RegisterEventHotKey` (spec §5): press and release events,
/// no Input Monitoring permission, allowed in the App Sandbox. Lives for the app's lifetime;
/// call `invalidate()` to tear down (deinit does it too).
@MainActor
final class HotkeyCenter {
    /// Display text, validation and recording are in Shortcut.swift (ADR-014).
    struct Shortcut: Equatable, Sendable {
        var keyCode: UInt32
        /// Carbon modifier mask (`controlKey`, `optionKey`, `cmdKey`, `shiftKey`).
        var modifiers: UInt32

        /// ADR-009 default.
        static let defaultDictation = Shortcut(keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey))
    }

    struct RegistrationError: Error, CustomStringConvertible, CustomNSError {
        let status: OSStatus
        /// The log keeps an error's domain and code: here, macOS's status.
        static var errorDomain: String { NSOSStatusErrorDomain }
        var errorCode: Int { Int(status) }
        var description: String {
            if status == OSStatus(eventHotKeyExistsErr) {
                return "The hotkey is already in use by another app."
            }
            return "The hotkey could not be registered."
        }
    }

    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?
    private var hotKeyRef: EventHotKeyRef?
    private var registered: Shortcut?
    private var handlerRef: EventHandlerRef?
    /// Every center installs its own handler on the application target; the ID tells each one
    /// which hotkey events are its own.
    private let hotKeyID: EventHotKeyID
    private static let signature: OSType = 0x7A63_6C6B // 'zclk'
    private static var nextID: UInt32 = 1
    private let log: ErrorLog

    init(log: ErrorLog = .shared) {
        self.log = log
        hotKeyID = EventHotKeyID(signature: Self.signature, id: Self.nextID)
        Self.nextID &+= 1
    }

    isolated deinit {
        invalidate()
    }

    /// Registers `shortcut`, replacing the current one only once the new one is registered: if
    /// it fails, the working hotkey stays.
    func register(_ shortcut: Shortcut) throws {
        if shortcut == registered, hotKeyRef != nil { return }
        let ref: EventHotKeyRef
        do {
            try installHandlerIfNeeded()
            ref = try Self.registerWithMacOS(shortcut, id: hotKeyID)
        } catch {
            log.record(error, at: .hotkey)
            throw error
        }
        unregister()
        hotKeyRef = ref
        registered = shortcut
    }

    private static func registerWithMacOS(_ shortcut: Shortcut, id: EventHotKeyID) throws -> EventHotKeyRef {
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            shortcut.keyCode, shortcut.modifiers, id, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { throw RegistrationError(status: status) }
        return ref
    }

    /// A hotkey is registered now.
    var isRegistered: Bool { hotKeyRef != nil }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        registered = nil
    }

    func invalidate() {
        unregister()
        if let handlerRef {
            RemoveEventHandler(handlerRef)
            self.handlerRef = nil
        }
    }

    private func installHandlerIfNeeded() throws {
        guard handlerRef == nil else { return }
        var types = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        let status = InstallEventHandler(
            GetApplicationEventTarget(), hotkeyEventHandler, types.count, &types,
            Unmanaged.passUnretained(self).toOpaque(), &handlerRef)
        guard status == noErr else { throw RegistrationError(status: status) }
    }

    /// Handles the event if `id` is this center's hotkey; returns whether it did.
    fileprivate func handle(kind: UInt32, id: EventHotKeyID) -> Bool {
        guard id.signature == hotKeyID.signature, id.id == hotKeyID.id, hotKeyRef != nil else { return false }
        switch Int(kind) {
        case kEventHotKeyPressed: onPress?()
        case kEventHotKeyReleased: onRelease?()
        default: return false
        }
        return true
    }

    /// Whether an enabled macOS keyboard shortcut (System Settings › Keyboard › Keyboard
    /// Shortcuts) uses the same key and modifiers. macOS takes such a key before zclack sees it.
    static func systemShortcutConflict(for shortcut: Shortcut) -> Bool {
        symbolicHotKeys().contains { hotKey in
            hotKey.enabled && hotKey.keyCode == shortcut.keyCode
                && hotKey.modifiers & relevantModifiers == shortcut.modifiers & relevantModifiers
        }
    }

    /// The modifiers a shortcut is made of. Symbolic hot keys use the same Carbon flags, plus
    /// others (such as the function-key flag for arrow keys) that do not matter here.
    static let relevantModifiers = UInt32(cmdKey | shiftKey | optionKey | controlKey)

    struct SymbolicHotKey: Equatable {
        var keyCode: UInt32
        var modifiers: UInt32
        var enabled: Bool
    }

    /// The system-wide symbolic hot keys from `CopySymbolicHotKeys`.
    static func symbolicHotKeys() -> [SymbolicHotKey] {
        var array: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&array) == noErr, let array = array?.takeRetainedValue() else { return [] }
        let entries = (array as NSArray).compactMap { $0 as? NSDictionary }
        return entries.compactMap { entry in
            // The kHISymbolicHotKey* keys are CFSTR macros, which Swift does not import.
            guard let code = (entry["kHISymbolicHotKeyCode"] as? NSNumber)?.uint32Value,
                  let modifiers = (entry["kHISymbolicHotKeyModifiers"] as? NSNumber)?.uint32Value
            else { return nil }
            let enabled = (entry["kHISymbolicHotKeyEnabled"] as? NSNumber)?.boolValue ?? false
            return SymbolicHotKey(keyCode: code, modifiers: modifiers, enabled: enabled)
        }
    }
}

/// Carbon calls this on the main thread.
private func hotkeyEventHandler(
    _ next: EventHandlerCallRef?, _ event: EventRef?, _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let event, let userData else { return OSStatus(eventNotHandledErr) }
    var id = EventHotKeyID()
    let status = GetEventParameter(
        event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
        nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
    guard status == noErr else { return OSStatus(eventNotHandledErr) }
    let kind = GetEventKind(event)
    let center = Unmanaged<HotkeyCenter>.fromOpaque(userData).takeUnretainedValue()
    let handled = MainActor.assumeIsolated { center.handle(kind: kind, id: id) }
    return handled ? noErr : OSStatus(eventNotHandledErr)
}
