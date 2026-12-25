import Accessibility
import AppKit
import Carbon.HIToolbox

/// What the app's models ask of macOS directly. The defaults are the real calls; tests pass
/// fakes, so nothing reaches VoiceOver, the clipboard or the running app.
struct SystemCalls {
    /// Whether macOS itself uses the shortcut.
    var shortcutConflict: @MainActor (HotkeyCenter.Shortcut) -> Bool = {
        HotkeyCenter.systemShortcutConflict(for: $0)
    }
    /// The keys ⌘ alone must not take under the current layout.
    var reservedKeys: @MainActor () -> HotkeyCenter.Shortcut.ReservedKeys = { .current() }
    /// The character a shortcut takes from typing under the current layout.
    var takenCharacter: @MainActor (HotkeyCenter.Shortcut) -> String? = {
        $0.takenCharacter(layoutData: PasteKey.currentLayoutData())
    }
    /// Speaks an outcome through VoiceOver.
    var announce: @MainActor (String) -> Void = {
        AccessibilityNotification.Announcement(SystemCalls.speech($0)).post()
    }
    /// Writes Copy's text to the pasteboard. This Mac only, like every zclack write.
    var copy: @MainActor (String) -> Void = { NSPasteboard.general.writeLocal(string: $0) }
    /// Starts another copy of zclack; false if macOS couldn't.
    var startNewInstance: @MainActor () async -> Bool = { await SystemCalls.openNewInstance() }
    var quit: @MainActor () -> Void = { NSApplication.shared.terminate(nil) }
    /// A password field is active (secure input). The draft asks while a dictation runs.
    var isSecureInputActive: @MainActor () -> Bool = { IsSecureEventInputEnabled() }

    /// An outcome as VoiceOver gets it: ahead of other speech, so it isn't still waiting when the
    /// next dictation starts.
    static func speech(_ text: String) -> AttributedString {
        var speech = AttributedString(text)
        speech.accessibilitySpeechAnnouncementPriority = .high
        return speech
    }

    @MainActor
    private static func openNewInstance() async -> Bool {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        do {
            _ = try await NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration)
            return true
        } catch {
            ErrorLog.shared.record(error, at: .restart)
            return false
        }
    }
}
