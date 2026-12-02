import AppKit
import ApplicationServices
import AVFoundation
import Observation
import ZclackAudio

/// Microphone and Accessibility status and requests.
///
/// "Accessibility" here is the right to post keyboard events (zclack sends ⌘V). macOS 27 lists
/// it under Privacy & Security → Device Control and Data Access (Accessibility on older macOS).
@MainActor
@Observable
final class Permissions {
    enum Microphone: Equatable { case notDetermined, granted, denied }

    static let microphonePane = "Privacy_Microphone"
    static let accessibilityPane = "Privacy_Accessibility"

    struct Status: Equatable {
        var microphone: Microphone
        var accessibility: Bool
    }

    private(set) var microphone: Microphone = .notDetermined
    private(set) var accessibility = false
    private let probe: @MainActor () -> Status
    private let microphoneProbe: @MainActor () -> Microphone
    private let requestPostEventAccess: @MainActor () -> Void
    private let showManualGrant: @MainActor () -> Void

    /// `probe` reads the current status, `requestPostEventAccess` asks macOS for the
    /// Accessibility right, and `showManualGrant` shows the user how to add zclack by hand:
    /// the system's by default, fakes in tests.
    init(
        probe: (@MainActor () -> Status)? = nil,
        requestPostEventAccess: (@MainActor () -> Void)? = nil,
        showManualGrant: (@MainActor () -> Void)? = nil
    ) {
        self.probe = probe ?? Self.systemStatus
        if let probe {
            microphoneProbe = { probe().microphone }
        } else {
            microphoneProbe = Self.systemMicrophone
        }
        self.requestPostEventAccess = requestPostEventAccess ?? Self.requestSystemPostEventAccess
        self.showManualGrant = showManualGrant ?? Self.showSystemManualGrant
    }

    /// zclack may post ⌘V. The post-event right is what pasting needs; an Accessibility grant
    /// (AX trust) from an older macOS also allows it.
    nonisolated static func canPostEvents() -> Bool {
        CGPreflightPostEventAccess() || AXIsProcessTrusted()
    }

    static func systemStatus() -> Status {
        Status(microphone: systemMicrophone(), accessibility: canPostEvents())
    }

    static func systemMicrophone() -> Microphone {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: .granted
        case .notDetermined: .notDetermined
        default: .denied
        }
    }

    /// Cheap enough to call before every decision. Assigns only changes, so polling does not
    /// redraw the views that read these values.
    func refresh() {
        let status = probe()
        if microphone != status.microphone { microphone = status.microphone }
        if accessibility != status.accessibility { accessibility = status.accessibility }
    }

    /// Re-reads the microphone status only: the hotkey path, where every millisecond before
    /// the microphone starts is audio lost (ADR-012). Each status read takes a few ms.
    func refreshMicrophone() {
        let status = microphoneProbe()
        if microphone != status { microphone = status }
    }

    func requestMicrophone() async {
        _ = await MicrophoneSource.requestPermission()
        refresh()
    }

    /// Asks macOS for the right to post keyboard events, which zclack needs only to send ⌘V,
    /// then re-reads the status. macOS 27 often neither prompts nor lists the app (seen with
    /// this sandboxed app after its entry was removed), so when the right is still missing,
    /// also open the settings pane and show Zclack.app in Finder to add with + or drag in.
    func requestAccessibility() {
        requestPostEventAccess()
        refresh()
        if !accessibility { showManualGrant() }
    }

    static func showSystemManualGrant() {
        if let url = settingsURL(accessibilityPane) { NSWorkspace.shared.open(url) }
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    /// Adds zclack to Device Control and Data Access (Accessibility) and shows macOS's prompt,
    /// which sends the user to System Settings. `AXIsProcessTrustedWithOptions` with its prompt
    /// did not list the sandboxed app on macOS 27; it is not called as well, because a second
    /// system prompt for the same switch would only confuse.
    static func requestSystemPostEventAccess() {
        _ = CGRequestPostEventAccess()
    }

    static func settingsURL(_ pane: String) -> URL? {
        URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")
    }

    func openSettings(_ pane: String) {
        if let url = Self.settingsURL(pane) {
            NSWorkspace.shared.open(url)
        }
    }
}
