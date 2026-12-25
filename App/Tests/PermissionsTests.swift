import Testing
import ZclackCore
@testable import Zclack

@MainActor
@Suite struct PermissionsTests {
    @Test func refreshMicrophoneReadsOnlyTheMicrophone() {
        var status = Permissions.Status(microphone: .notDetermined, accessibility: false)
        let permissions = Permissions(probe: { status }, requestPostEventAccess: {}, showManualGrant: {})
        status = Permissions.Status(microphone: .granted, accessibility: true)
        permissions.refreshMicrophone()
        #expect(permissions.microphone == .granted)
        #expect(!permissions.accessibility) // read later, off the hotkey path
        permissions.refresh()
        #expect(permissions.accessibility)
    }

    @Test func allowAccessibilityRequestsPostEventAccessThenRereadsTheStatus() {
        var granted = false
        var requests = 0
        let permissions = Permissions(
            probe: { Permissions.Status(microphone: .granted, accessibility: granted) },
            requestPostEventAccess: {
                requests += 1
                granted = true // what the user does in the prompt
            },
            showManualGrant: {})
        permissions.refresh()
        #expect(!permissions.accessibility)
        permissions.requestAccessibility()
        #expect(requests == 1)
        #expect(permissions.accessibility)
    }

    @Test func allowShowsTheManualRouteWhenMacOSGrantsNothing() {
        var manualRoutes = 0
        let permissions = Permissions(
            probe: { Permissions.Status(microphone: .granted, accessibility: false) },
            requestPostEventAccess: {},
            showManualGrant: { manualRoutes += 1 })
        permissions.requestAccessibility()
        #expect(manualRoutes == 1)
        #expect(!permissions.accessibility)
    }

    @Test func allowSkipsTheManualRouteOnceGranted() {
        var granted = false
        var manualRoutes = 0
        let permissions = Permissions(
            probe: { Permissions.Status(microphone: .granted, accessibility: granted) },
            requestPostEventAccess: { granted = true },
            showManualGrant: { manualRoutes += 1 })
        permissions.requestAccessibility()
        #expect(manualRoutes == 0)
    }

    @Test(arguments: [true, false]) func refreshSaysWhetherOnlyChosenAppsAreAllowed(chosen: Bool) {
        let permissions = Permissions(
            probe: { Permissions.Status(microphone: .granted, accessibility: true, onlyChosenApps: chosen) },
            requestPostEventAccess: {}, showManualGrant: {})
        #expect(!permissions.onlyChosenApps)
        permissions.refresh()
        #expect(permissions.onlyChosenApps == chosen)
    }

    /// The setting itself is only shown by a macOS that has no question about one app.
    @Test(arguments: [true, false]) func aButtonCanAskAboutOneApp(macOSAsks: Bool) {
        var asked: [String] = []
        var manualRoutes = 0
        let permissions = Permissions(
            probe: { Permissions.Status(microphone: .granted, accessibility: true) },
            requestPostEventAccess: {}, showManualGrant: { manualRoutes += 1 },
            askAboutApp: { asked.append($0); return macOSAsks })
        permissions.requestPaste(into: PasteTarget(name: "TextEdit", bundleIdentifier: "com.apple.TextEdit"))
        #expect(asked == ["com.apple.TextEdit"])
        #expect(manualRoutes == (macOSAsks ? 0 : 1))
    }

    @Test func openingThePaneWorksWithOnlyChosenApps() {
        var opened = 0
        let permissions = Permissions(
            probe: { .init(microphone: .granted, accessibility: true, onlyChosenApps: true) },
            requestPostEventAccess: {}, showManualGrant: { opened += 1 })
        permissions.requestAccessibility()
        #expect(opened == 1)
    }

    @Test func settingsLinkOpensTheAccessibilityPane() {
        #expect(Permissions.settingsURL(Permissions.accessibilityPane)?.absoluteString
            == "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }
}
