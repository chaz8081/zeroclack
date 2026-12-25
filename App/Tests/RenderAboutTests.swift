import SwiftUI
import Testing
@testable import Zclack

extension RenderTests {
    /// Settings → About as Tools/ci/build-app.sh leaves it, with a date, at the size of the tab.
    /// The test host has none, so `settings-about` shows the tab without it.
    @Test func aboutWithDate() throws {
        let about = AboutSettings(info: [
            "CFBundleShortVersionString": "0.2.0", "CFBundleVersion": "313", "ZclackSourceDate": "2026-09-01",
        ])
        try Self.attach("about-with-date", about.frame(width: 540, height: 410), margin: 0)
    }
}
