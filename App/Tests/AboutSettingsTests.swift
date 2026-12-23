import Testing
@testable import Zclack

@MainActor
@Suite struct AboutSettingsTests {
    @Test func versionShowsTheBuild() {
        #expect(AboutSettings.version(["CFBundleShortVersionString": "0.2.0", "CFBundleVersion": "214"])
            == "Version 0.2.0 (214)")
    }
}
