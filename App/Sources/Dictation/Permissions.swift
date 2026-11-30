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

    private(set) var microphone: Microphone = .notDetermined
    private(set) var accessibility = false

    func refresh() {
        microphone = switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: .granted
        case .notDetermined: .notDetermined
        default: .denied
        }
        accessibility = AXIsProcessTrusted()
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
