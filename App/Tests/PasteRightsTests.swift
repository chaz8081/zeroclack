import Foundation
import Testing
import ZclackCore
@testable import Zclack

@MainActor
@Suite struct PasteRightsTests {
    private nonisolated static let app = PasteTarget(name: "TextEdit", bundleIdentifier: "com.apple.TextEdit")

    /// `everyApp`: CGPreflightPostEventAccess. `someApp`: AXIsProcessTrusted. `answer`: macOS 27.3
    /// about the app in front.
    nonisolated struct Case: Sendable {
        var name: String
        var everyApp: Bool
        var someApp: Bool
        var frontApp: PasteTarget? = PasteRightsTests.app
        var answer: Bool?
        var decision: PasteDecision
    }

    private nonisolated static let cases: [Case] = [
        // Before macOS 27.3 there is no answer: either right is enough, as before.
        Case(name: "27.2, granted before launch", everyApp: true, someApp: true, decision: .paste),
        Case(name: "27.2, granted while running", everyApp: false, someApp: true, decision: .paste),
        Case(name: "27.2, only the right to post events", everyApp: true, someApp: false, decision: .paste),
        Case(name: "27.2, not granted", everyApp: false, someApp: false, decision: .copy),
        // macOS 27.3 with some apps chosen.
        Case(name: "27.3, a chosen app", everyApp: false, someApp: true, answer: true, decision: .paste),
        Case(name: "27.3, another app", everyApp: false, someApp: true, answer: false, decision: .appNotAllowed(app)),
        Case(name: "27.3, no app chosen", everyApp: false, someApp: false, answer: false, decision: .copy),
        Case(name: "27.3, an app without an identifier", everyApp: false, someApp: true, frontApp: nil, answer: false,
             decision: .paste),
        // Answers that contradict each other: never a wrong stop, because a wrong ⌘V is noticed.
        Case(name: "every app, but not this one", everyApp: true, someApp: true, answer: false, decision: .paste),
        Case(name: "no app, but this one", everyApp: false, someApp: false, answer: true, decision: .paste),
    ]

    @Test(arguments: cases) func decides(_ test: Case) {
        #expect(PasteDecision.make(
            everyApp: test.everyApp, someApp: test.someApp, frontApp: test.frontApp, answer: { _ in test.answer }
        ) == test.decision, "\(test.name)")
    }

    @Test func macOSIsAskedOnlyWhenItMatters() {
        let rights = FakePasteRights()
        rights.chosenApps = []
        _ = PasteDecision.make(
            everyApp: true, someApp: { Issue.record("not needed"); return true }(), frontApp: Self.app, answer: rights.cover)
        #expect(rights.asked.isEmpty)
        rights.choose(["com.apple.TextEdit"])
        _ = PasteDecision.make(everyApp: false, someApp: true, frontApp: Self.app, answer: rights.cover)
        #expect(rights.asked == ["com.apple.TextEdit"])
    }

    @Test func onlyMacOSWithAnAnswerMayWantPermissionForOneApp() {
        let cases: [(everyApp: Bool, answer: Bool?, may: Bool)] = [
            (true, nil, false), (false, nil, false), // before macOS 27.3
            (true, true, false), // every app is allowed
            (false, true, true), // a chosen app, perhaps on "Ask First"
            (true, false, true), // the right to every app is out of date, or the answer is wrong
            (false, false, true),
        ]
        for test in cases {
            #expect(PasteDecision.mayNeedPermission(everyApp: test.everyApp, answer: test.answer) == test.may, "\(test)")
        }
    }

    @Test func theScopeNeedsMacOSToSayNoAboutAllApps() {
        let rights = FakePasteRights()
        #expect(rights.scope == .everyApp)
        rights.choose(["com.apple.TextEdit"])
        #expect(rights.scope == .chosenApps)
        rights.chosenApps = nil // an older macOS, with the permission granted while zclack was running
        #expect(rights.scope == .everyApp)
        rights.isOn = false
        #expect(rights.scope == .nowhere)
    }

    /// The constants themselves are looked up by name, so a typing mistake wouldn't show when building.
    @Test func constantsAreFoundByName() {
        #expect(SystemPasteRights.constant("kAXTrustedCheckOptionPrompt") as String? == "AXTrustedCheckOptionPrompt")
        #expect(SystemPasteRights.constant("kAXTrustedCheckNoSuchThing") == nil)
        let is273 = ProcessInfo.processInfo.isOperatingSystemAtLeast(.init(majorVersion: 27, minorVersion: 3, patchVersion: 0))
        for name in ["kAXTrustedCheckOptionTargetBundleIdentifier", "kAXTrustedCheckTargetAllApplications"] {
            #expect((SystemPasteRights.constant(name) != nil) == is273, "\(name)")
        }
    }
}
