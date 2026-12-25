import Foundation
import Observation
import ZclackCore

/// The dictation hotkey (ADR-014): the shortcut and what it is called, changing it in Settings,
/// keeping it registered with macOS, and what a press and a release mean. It starts and stops
/// nothing itself: it asks its owner (`onAction`).
@MainActor
@Observable
final class HotkeyModel {
    /// Change it with `changeShortcut(_:)`.
    private(set) var shortcut: HotkeyCenter.Shortcut
    /// `shortcut` as the current keyboard layout types it ("⌃⌥Space").
    private(set) var shortcutDisplay: String
    /// Settings is waiting for the new shortcut's key. The hotkey is off meanwhile, so pressing
    /// the current shortcut records it instead of starting a dictation.
    private(set) var isRecording = false
    /// Why the last shortcut change was refused (shown under the recorder in Settings).
    private(set) var shortcutMessage: String?
    /// The hotkey is not registered: zclack can't hear it.
    private(set) var error: String?
    /// The hotkey works for zclack, but macOS also uses it (spec §5, ADR-009).
    private(set) var warning: String?
    /// The hotkey works, but takes a character from typing (⌥E, say). Shown in Settings only.
    private(set) var note: String?
    /// The hotkey is down right now (for the panel's stop hint).
    private(set) var isHeld = false
    var mode: HotkeyMode {
        didSet {
            gesture.mode = mode
            defaults.set(mode.rawValue, forKey: Self.modeKey)
        }
    }

    /// The hotkey asks to start or stop a dictation; set by the owner.
    @ObservationIgnored var onAction: @MainActor (HotkeyGesture.Action) -> Void = { _ in }

    private let defaults: UserDefaults
    private let session: DictationSession
    private let system: SystemCalls
    private let center: HotkeyCenter
    @ObservationIgnored private var gesture: HotkeyGesture
    /// The hotkey is meant to be registered: after launch, never in tests unless they ask.
    @ObservationIgnored private(set) var isActive = false
    /// `warning` says the layout made the hotkey a reserved ⌘ shortcut (not a macOS clash).
    @ObservationIgnored private var warningIsReserved = false
    @ObservationIgnored private var inputSourceObserver: InputSourceObserver?
    private static let modeKey = "hotkeyMode"
    private static let keyCodeKey = "hotkeyKeyCode"
    private static let modifiersKey = "hotkeyModifiers"

    init(defaults: UserDefaults, session: DictationSession, system: SystemCalls, log: ErrorLog = .shared) {
        center = HotkeyCenter(log: log)
        self.defaults = defaults
        self.session = session
        self.system = system
        let mode = HotkeyMode(rawValue: defaults.string(forKey: Self.modeKey) ?? "") ?? .holdToTalk
        self.mode = mode
        gesture = HotkeyGesture(mode: mode)
        let shortcut = Self.storedShortcut(in: defaults)
        self.shortcut = shortcut
        shortcutDisplay = Self.display(shortcut)
    }

    /// For the menu's status line.
    var status: MenuStatus.Hotkey {
        error != nil ? .unavailable
            : warning == nil ? .working
            : warningIsReserved ? .reserved : .sharedWithMacOS
    }

    // MARK: Pressing it

    func pressed() {
        isHeld = true
        if let action = gesture.pressed(isDictating: session.phase == .listening) { onAction(action) }
    }

    func released() {
        isHeld = false
        if let action = gesture.released(isDictating: session.phase == .listening) { onAction(action) }
    }

    // MARK: Registering it

    /// Registers the hotkey (launch). Tests call it only with shortcuts no app uses.
    func activate() {
        center.onPress = { [weak self] in self?.pressed() }
        center.onRelease = { [weak self] in self?.released() }
        isActive = true
        registerCurrentShortcut()
        if error == nil { updateWarning() }
    }

    /// Releases the hotkey (restart, and tests).
    func deactivate() {
        isActive = false
        center.unregister()
    }

    /// Registers the hotkey again if it failed before (zclack became active): the app that held
    /// it may have let go.
    func retryIfNeeded() {
        guard isActive, error != nil, !isRecording else { return }
        registerCurrentShortcut()
        if error == nil { updateWarning() }
    }

    private func registerCurrentShortcut() {
        guard isActive else { return }
        do {
            try center.register(shortcut)
            error = nil
        } catch {
            self.error = String(describing: error)
        }
    }

    // MARK: Changing it

    /// Makes `new` the hotkey: registers it (if the hotkey is active), stores it, and re-checks
    /// macOS's own shortcuts. A shortcut that can't be used, or that another app holds, is
    /// refused with `shortcutMessage`, and the working hotkey stays. Refused while dictating:
    /// the dictation's hotkey release would be lost.
    @discardableResult
    func changeShortcut(_ new: HotkeyCenter.Shortcut) -> Bool {
        isRecording = false
        guard session.phase == .idle else {
            shortcutMessage = "Finish the dictation first, then change the hotkey."
            registerCurrentShortcut()
            return false
        }
        if let problem = new.problem(reserved: system.reservedKeys()) {
            shortcutMessage = problem.message
            registerCurrentShortcut()
            return false
        }
        if isActive {
            do {
                try center.register(new)
            } catch {
                registerCurrentShortcut() // turned off while recording
                let current = center.isRegistered
                    ? "Still using \(shortcutDisplay)." : "No hotkey is active; choose another shortcut."
                shortcutMessage = "\(Self.display(new)): \(error) \(current)"
                return false
            }
            error = nil
        }
        shortcut = new
        shortcutDisplay = Self.display(new)
        shortcutMessage = nil
        defaults.set(Int(new.keyCode), forKey: Self.keyCodeKey)
        defaults.set(Int(new.modifiers), forKey: Self.modifiersKey)
        updateWarning()
        return true
    }

    func resetShortcut() {
        changeShortcut(.defaultDictation)
    }

    /// Settings' recorder starts listening for a key. Not while dictating: the hotkey's release
    /// would be lost.
    func beginRecording() {
        guard !isRecording, session.phase == .idle else { return }
        isRecording = true
        shortcutMessage = nil
        center.unregister()
    }

    /// Ends recording with the current hotkey kept (Escape, the window closed, zclack lost focus).
    func cancelRecording() {
        guard isRecording else { return }
        isRecording = false
        shortcutMessage = nil
        registerCurrentShortcut()
    }

    /// A key-down the recorder captured.
    func record(_ outcome: ShortcutRecording.Outcome) {
        guard isRecording else { return }
        switch outcome {
        case .cancel: cancelRecording()
        case .rejected(let message): shortcutMessage = message // keeps recording
        case .record(let new): changeShortcut(new)
        }
    }

    // MARK: The keyboard layout

    /// Follows the keyboard layout from now on (launch): the shortcut's name and the reserved ⌘
    /// keys depend on it.
    func followInputSource() {
        inputSourceObserver = InputSourceObserver { [weak self] in self?.inputSourceChanged() }
    }

    /// The keyboard input source changed (or zclack became active): rename the hotkey as the
    /// new layout types it, and warn if that made it a reserved ⌘ shortcut.
    func inputSourceChanged() {
        let display = Self.display(shortcut)
        if display != shortcutDisplay { shortcutDisplay = display }
        updateWarning()
    }

    /// Warns when the layout made the hotkey ⌘V (or ⌘C…), or when macOS also uses it. Never
    /// changes the hotkey itself.
    private func updateWarning() {
        note = system.takenCharacter(shortcut).map {
            "\(shortcutDisplay) normally types \($0). While zclack is open, you can't type it that way. Add ⌃ or ⌘ to keep it."
        }
        switch shortcut.problem(reserved: system.reservedKeys()) {
        case .pasteKey, .standardCommand:
            warningIsReserved = true
            warning = "Your hotkey now types \(shortcutDisplay) on this keyboard layout; pick another in Settings."
            return
        case .needsModifier, nil:
            warningIsReserved = false
        }
        guard system.shortcutConflict(shortcut) else {
            warning = nil
            return
        }
        if shortcut == .defaultDictation {
            warning = "\(shortcutDisplay) is also macOS's \"Select next source in Input menu\" shortcut. "
                + "Turn that off in System Settings → Keyboard → Keyboard Shortcuts → Input Sources."
        } else {
            warning = "\(shortcutDisplay) is also a macOS keyboard shortcut, and macOS takes it first. "
                + "Turn it off in System Settings → Keyboard → Keyboard Shortcuts, or choose another in zclack's Settings."
        }
    }

    /// `shortcut` as the current keyboard layout types it.
    private static func display(_ shortcut: HotkeyCenter.Shortcut) -> String {
        shortcut.display(characterName: HotkeyCenter.Shortcut.currentLayoutName(for:))
    }

    /// The stored hotkey, or ⌃⌥Space if none is stored or it lacks ⌃/⌥/⌘. One that the current
    /// layout makes ⌘V (or ⌘C…) is kept, with a warning: zclack never changes it by itself.
    private static func storedShortcut(in defaults: UserDefaults) -> HotkeyCenter.Shortcut {
        guard let keyCode = defaults.object(forKey: keyCodeKey) as? Int,
              let modifiers = defaults.object(forKey: modifiersKey) as? Int,
              let code = UInt32(exactly: keyCode), let mask = UInt32(exactly: modifiers)
        else { return .defaultDictation }
        let shortcut = HotkeyCenter.Shortcut(keyCode: code, modifiers: mask & HotkeyCenter.relevantModifiers)
        return shortcut.problem == .needsModifier ? .defaultDictation : shortcut
    }
}
