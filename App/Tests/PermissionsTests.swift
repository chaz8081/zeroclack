import Testing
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

    @Test func settingsLinkOpensTheAccessibilityPane() {
        #expect(Permissions.settingsURL(Permissions.accessibilityPane)?.absoluteString
            == "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }
}
