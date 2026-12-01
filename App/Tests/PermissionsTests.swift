import Testing
@testable import Zclack

@MainActor
@Suite struct PermissionsTests {
    @Test func allowAccessibilityRequestsPostEventAccessThenRereadsTheStatus() {
        var granted = false
        var requests = 0
        let permissions = Permissions(
            probe: { Permissions.Status(microphone: .granted, accessibility: granted) },
            requestPostEventAccess: {
                requests += 1
                granted = true // what the user does in the prompt
            })
        permissions.refresh()
        #expect(!permissions.accessibility)
        permissions.requestAccessibility()
        #expect(requests == 1)
        #expect(permissions.accessibility)
    }

    @Test func settingsLinkOpensTheAccessibilityPane() {
        #expect(Permissions.settingsURL(Permissions.accessibilityPane)?.absoluteString
            == "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }
}
