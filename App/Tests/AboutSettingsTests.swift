import Foundation
import Testing
@testable import Zclack

@MainActor
@Suite struct AboutSettingsTests {
    @Test func versionShowsTheBuild() {
        #expect(AboutSettings.version(["CFBundleShortVersionString": "0.2.0", "CFBundleVersion": "214"])
            == "0.2.0 (214)")
    }

    /// Noon UTC on a day, seen from a time zone.
    private func line(_ source: String?, on today: String, in zone: TimeZone = .gmt) throws -> String? {
        let now = try Date("\(today)T12:00:00Z", strategy: .iso8601)
        let info: [String: Any] = source.map { ["ZclackSourceDate": $0] } ?? [:]
        return AboutSettings.sourceDate(info, now: now, timeZone: zone)
    }

    @Test func noDateSaysNothing() throws {
        #expect(try line(nil, on: "2026-12-24") == nil)
        // What Info.plist holds in a build from Xcode.
        #expect(try line("", on: "2026-12-24") == nil)
        #expect(try line("yesterday", on: "2026-12-24") == nil)
    }

    @Test(arguments: [
        ("2026-12-24", "2026-12-24", "December 24, 2026, from today"),
        ("2026-12-23", "2026-12-24", "December 23, 2026, 1 day old"),
        ("2026-12-01", "2026-12-24", "December 1, 2026, 23 days old"),
        ("2026-12-24", "2027-01-23", "December 24, 2026, 30 days old"),
        ("2026-12-24", "2027-01-24", "December 24, 2026, 1 month old"),
        ("2026-12-24", "2027-08-30", "December 24, 2026, 8 months old"),
        ("2026-12-24", "2027-12-24", "December 24, 2026, 1 year old"),
        ("2026-12-24", "2029-03-01", "December 24, 2026, 2 years old"),
    ])
    func dateAndAge(source: String, today: String, expected: String) throws {
        #expect(try line(source, on: today) == "Source code of \(expected)")
    }

    @Test func aDateInTheFutureGetsNoAge() throws {
        #expect(try line("2026-12-25", on: "2026-12-24") == "Source code of December 25, 2026")
    }

    /// Today is the day on this Mac, which at noon UTC is already the next one far to the east.
    @Test func todayIsTheMacsOwnDay() throws {
        let east = try #require(TimeZone(secondsFromGMT: 13 * 3600))
        #expect(try line("2026-12-24", on: "2026-12-24", in: east)
            == "Source code of December 24, 2026, 1 day old")
    }

    @Test func whatsNewOpensTheChangelog() {
        #expect(AboutSettings.changelog.absoluteString
            == "https://github.com/chaz8081/zeroclack/blob/main/CHANGELOG.md")
    }
}
