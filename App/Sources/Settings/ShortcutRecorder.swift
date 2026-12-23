import AppKit
import SwiftUI

/// Shows the hotkey; click to record a new one (ADR-014). The key is read from zclack's own
/// window with a local event monitor: no Input Monitoring, no global event tap. While it
/// records, AppModel turns the hotkey off, so the current shortcut can be recorded too.
struct ShortcutRecorder: View {
    let model: AppModel
    @State private var monitor = ShortcutKeyMonitor()
    /// The modifiers held so far while recording ("⌃⌥").
    @State private var held = ""

    var body: some View {
        HStack {
            Button {
                if model.isRecordingShortcut {
                    model.cancelRecordingShortcut()
                } else {
                    model.beginRecordingShortcut()
                }
            } label: {
                Text(label)
                    .monospacedDigit()
                    .frame(minWidth: 120)
            }
            .disabled(!model.isRecordingShortcut && model.session.phase != .idle)
            .help(model.isRecordingShortcut ? "Click to cancel" : "Click, then press the new shortcut")
            .accessibilityLabel("Dictation hotkey")
            .accessibilityValue(label)
            Button("Reset to \(HotkeyCenter.Shortcut.defaultDictation.display)") { model.resetShortcut() }
                .disabled((model.shortcut == .defaultDictation && !model.isRecordingShortcut)
                    || model.session.phase != .idle)
        }
        .onChange(of: model.isRecordingShortcut, initial: true) { _, recording in
            held = ""
            if recording {
                monitor.start(model: model) { held = $0 }
            } else {
                monitor.stop()
            }
        }
        .onDisappear {
            model.cancelRecordingShortcut()
            monitor.stop()
        }
    }

    private var label: String {
        guard model.isRecordingShortcut else { return model.shortcutDisplay }
        return held.isEmpty ? "Type shortcut…" : held + "…"
    }
}

/// Captures key-downs in zclack's own windows while recording. Recording ends (the hotkey is
/// off meanwhile) when zclack stops being the active app or is hidden, and when the window it
/// started in stops being key or is minimized.
@MainActor
final class ShortcutKeyMonitor {
    private var monitor: Any?
    private var observers: [any NSObjectProtocol] = []

    isolated deinit {
        stop()
    }

    func start(model: AppModel, onModifiers: @escaping @MainActor (String) -> Void) {
        stop()
        // The keyboard layout's ⌘V, ⌘C… keys, read once per recording (TIS calls are not free).
        let reserved = HotkeyCenter.Shortcut.ReservedKeys.current()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak model] event in
            let isKeyDown = event.type == .keyDown
            let keyCode = event.keyCode
            let flags = event.modifierFlags
            let swallow = MainActor.assumeIsolated { () -> Bool in
                guard let model, model.isRecordingShortcut else { return false }
                guard isKeyDown else {
                    onModifiers(ShortcutRecording.modifierSymbols(for: flags))
                    return false
                }
                model.recordShortcut(ShortcutRecording.outcome(keyCode: keyCode, flags: flags, reserved: reserved))
                return true
            }
            return swallow ? nil : event
        }
        let cancel: @Sendable (Notification) -> Void = { [weak model] _ in
            MainActor.assumeIsolated { model?.cancelRecordingShortcut() }
        }
        let center = NotificationCenter.default
        for name in [NSApplication.didResignActiveNotification, NSApplication.didHideNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main, using: cancel))
        }
        if let window = NSApplication.shared.keyWindow {
            for name in [NSWindow.didResignKeyNotification, NSWindow.willMiniaturizeNotification] {
                observers.append(center.addObserver(forName: name, object: window, queue: .main, using: cancel))
            }
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
    }
}
