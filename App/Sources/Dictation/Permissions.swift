import AppKit
import ApplicationServices
import AVFoundation
import Observation
import ZclackAudio

/// Microphone and Accessibility status and requests.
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

    /// `probe` reads the current status: macOS's by default, a fixed one in tests.
    init(probe: (@MainActor () -> Status)? = nil) {
        self.probe = probe ?? Self.systemStatus
    }

    static func systemStatus() -> Status {
        let microphone: Microphone = switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: .granted
        case .notDetermined: .notDetermined
        default: .denied
        }
        return Status(microphone: microphone, accessibility: AXIsProcessTrusted())
    }

    /// Cheap enough to call before every decision. Assigns only changes, so polling does not
    /// redraw the views that read these values.
    func refresh() {
        let status = probe()
        if microphone != status.microphone { microphone = status.microphone }
        if accessibility != status.accessibility { accessibility = status.accessibility }
    }

    func requestMicrophone() async {
        _ = await MicrophoneSource.requestPermission()
        refresh()
    }

    /// Shows macOS's Accessibility prompt, which sends the user to System Settings. zclack needs
    /// it only to send ⌘V.
    func requestAccessibility() {
        // The literal value of kAXTrustedCheckOptionPrompt (a global var, not concurrency-safe in Swift 6).
        accessibility = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    func openSettings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
}
