import AppKit
import Testing
import ZclackCore
@testable import Zclack

/// The user's keys, clicks and front app, as macOS would count them.
@MainActor
final class FakeDesk: InsertionEnvironment {
    var counts = InputCounts()
    var app: pid_t? = 1
    var time = ContinuousClock.now
    var countsRead = 0
    /// Whether macOS counts the release of zclack's own ⌘V.
    var countsOwnPaste = true
    /// Runs between ⌘V and the moment the counts are read.
    var beforeSettling: (() async -> Void)?

    let pasteboard = NSPasteboard(name: NSPasteboard.Name("dev.zclack.tests.\(UUID().uuidString)"))
    private(set) var pasted: [String] = []
    /// Whether the app in front reads the text when it gets ⌘V.
    var takesText = true
    var isSecureInputActive = false
    let fakeRights = FakePasteRights()
    var rights: any PasteRights { fakeRights }
    var frontApp: PasteTarget? { app.map { PasteTarget(name: "App \($0)", bundleIdentifier: "dev.zclack.tests.app\($0)") } }
    func waitForModifierRelease(timeout: Duration) async -> Bool { true }
    func mayRead(_ pasteboard: NSPasteboard) -> Bool { true }
    func postCommandV() {
        if takesText { pasted.append(pasteboard.string(forType: .string) ?? "") }
        if countsOwnPaste { typeKey() }
    }

    func typeKey() { counts.keyReleases &+= 1 }
    func click() { counts.clicks &+= 1 }

    func makeJoiner(enabled: Bool = true) -> DictationJoiner {
        let joiner = DictationJoiner(
            counts: { self.countsRead += 1; return self.counts },
            frontApp: { self.app },
            now: { self.time },
            settle: { await self.beforeSettling?() })
        joiner.isEnabled = enabled
        return joiner
    }
}

@MainActor
@Suite struct DictationJoinerTests {
    private let desk = FakeDesk()

    /// One dictation by hotkey: pressed, spoken, released, inserted.
    private func dictate(
        _ text: String, _ joiner: DictationJoiner, _ inserter: PasteInserter, presses: UInt32 = 1,
        during: () -> Void = {}
    ) async {
        joiner.dictationStarted(at: joiner.currentCounts(), hotkeyPresses: presses)
        during()
        for _ in 0..<presses { desk.typeKey() } // the hotkey's own releases
        _ = await inserter.insert(text)
        await joiner.waitUntilSettled()
    }

    /// "The first." and "The second.", with something happening in between or during the second.
    private func pastes(
        first: String = "The first.", enabled: Bool = true, presses: UInt32 = 1,
        between: () -> Void = {}, during: () -> Void = {}
    ) async -> String {
        let joiner = desk.makeJoiner(enabled: enabled)
        let inserter = PasteInserter(pasteboard: desk.pasteboard, environment: desk, restoreDelay: .zero, joiner: joiner)
        await dictate(first, joiner, inserter, presses: presses)
        between()
        await dictate("The second.", joiner, inserter, presses: presses, during: during)
        await inserter.waitForPendingRestore()
        desk.pasteboard.releaseGlobally()
        return desk.pasted.joined()
    }

    private static let apart = "The first.The second."
    private static let together = "The first. The second."

    @Test(arguments: [true, false], [UInt32(1), 2])
    func dictationsInARowAreJoined(countsOwnPaste: Bool, presses: UInt32) async {
        desk.countsOwnPaste = countsOwnPaste
        #expect(await pastes(presses: presses) == Self.together)
    }

    @Test func theMiddleOfASentenceGoesOn() async {
        #expect(await pastes(first: "I liked") == "I liked the second.")
    }

    @Test func threeInARowAreJoined() async {
        let joiner = desk.makeJoiner()
        let inserter = PasteInserter(pasteboard: desk.pasteboard, environment: desk, restoreDelay: .zero, joiner: joiner)
        for text in ["One.", "Two.", "Three."] { await dictate(text, joiner, inserter) }
        #expect(desk.pasted.joined() == "One. Two. Three.")
        await inserter.waitForPendingRestore()
        desk.pasteboard.releaseGlobally()
    }

    @Test func offMeansNothingIsCounted() async {
        #expect(await pastes(enabled: false) == Self.apart)
        #expect(desk.countsRead == 0)
    }

    @Test func aKeyClickOrOtherAppInBetweenKeepsThemApart() async {
        #expect(await pastes(between: { desk.typeKey() }) == Self.apart)
        let clicked = Self()
        #expect(await clicked.pastes(between: { clicked.desk.click() }) == Self.apart)
        let switched = Self()
        #expect(await switched.pastes(between: { switched.desk.app = 2 }) == Self.apart)
        let late = Self()
        #expect(await late.pastes(between: { late.desk.time += DictationJoiner.maxAge }) == Self.apart)
    }

    @Test func aKeyClickOrOtherAppWhileSpeakingKeepsThemApart() async {
        #expect(await pastes(during: { desk.typeKey() }) == Self.apart)
        let clicked = Self()
        #expect(await clicked.pastes(during: { clicked.desk.click() }) == Self.apart)
        let switched = Self()
        #expect(await switched.pastes(during: { switched.desk.app = 2 }) == Self.apart)
    }

    @Test func aKeyOrClickRightAfterThePasteKeepsThemApart() async {
        desk.beforeSettling = { desk.typeKey() }
        #expect(await pastes() == Self.apart)
        let clicked = Self()
        clicked.desk.countsOwnPaste = false
        clicked.desk.beforeSettling = { clicked.desk.click() }
        #expect(await clicked.pastes() == Self.apart)
    }

    @Test func aDictationBeforeThePasteSettledIsNotJoined() async {
        let joiner = desk.makeJoiner()
        let inserter = PasteInserter(pasteboard: desk.pasteboard, environment: desk, restoreDelay: .zero, joiner: joiner)
        _ = await inserter.insert("The first.")
        await dictate("The second.", joiner, inserter)
        #expect(desk.pasted.joined() == Self.apart)
        await inserter.waitForPendingRestore()
        desk.pasteboard.releaseGlobally()
    }

    /// The space belongs to the cursor of the last paste. A copy that stays because nothing took the
    /// text can go anywhere.
    @Test func textNobodyTookStaysAsItWasSaidAndEndsTheRow() async {
        let joiner = desk.makeJoiner()
        let inserter = PasteInserter(
            pasteboard: desk.pasteboard, environment: desk, readDeadline: .milliseconds(20), restoreDelay: .zero,
            lateReadLimit: .milliseconds(20), joiner: joiner, log: ErrorLog(write: { _ in }))
        await dictate("One.", joiner, inserter)
        desk.takesText = false
        await dictate("Two.", joiner, inserter)
        await inserter.waitForPendingRestore()
        #expect(desk.pasteboard.string(forType: .string) == "Two.")
        desk.takesText = true
        await dictate("Three.", joiner, inserter)
        #expect(desk.pasted == ["One.", "Three."])
        await inserter.waitForPendingRestore()
        desk.pasteboard.releaseGlobally()
    }

    @Test func textThatWasNotPastedOrSwitchingOffEndsTheRow() async {
        let joiner = desk.makeJoiner()
        let inserter = PasteInserter(pasteboard: desk.pasteboard, environment: desk, restoreDelay: .zero, joiner: joiner)
        await dictate("One.", joiner, inserter)
        desk.fakeRights.isOn = false
        await dictate("Copied.", joiner, inserter)
        #expect(desk.pasteboard.string(forType: .string) == "Copied.") // as said, with no space
        desk.fakeRights.isOn = true
        await dictate("Two.", joiner, inserter)
        joiner.isEnabled = false
        joiner.isEnabled = true
        await dictate("Three.", joiner, inserter)
        #expect(desk.pasted == ["One.", "Two.", "Three."])
        await inserter.waitForPendingRestore()
        desk.pasteboard.releaseGlobally()
    }
}
