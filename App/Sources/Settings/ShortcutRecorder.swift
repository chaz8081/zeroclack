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
            Button("Reset to \(HotkeyCenter.Shortcut.defaultDictation.display)") { model.resetShortcut() }
                .disabled(model.shortcut == .defaultDictation && !model.isRecordingShortcut)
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

/// Captures key-downs in zclack's own windows while recording, and cancels recording when
/// zclack stops being the active app (the hotkey is off meanwhile).
@MainActor
final class ShortcutKeyMonitor {
    private var monitor: Any?
    private var resignObserver: (any NSObjectProtocol)?

    func start(model: AppModel, onModifiers: @escaping @MainActor (String) -> Void) {
        stop()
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
                model.recordShortcut(ShortcutRecording.outcome(keyCode: keyCode, flags: flags))
                return true
            }
            return swallow ? nil : event
        }
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
        ) { [weak model] _ in
            MainActor.assumeIsolated { model?.cancelRecordingShortcut() }
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        resignObserver = nil
    }
}
