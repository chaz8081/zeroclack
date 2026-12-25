import AppleIntelligenceEngine
import Carbon.HIToolbox
import Foundation
import Synchronization
import Testing
import ZclackAudio
import ZclackCore
@testable import Zclack

private struct EngineFailure: Error {}

/// The microphone, scripted: `stop()` finishes the stream, like the real one.
private final class FakeCapture: AudioCapture, Sendable {
    private let continuation = Mutex<AsyncStream<AudioChunk>.Continuation?>(nil)
    private let reason = Mutex<CaptureInterruption?>(nil)
    private let prepares = Mutex(0)
    private let unprepares = Mutex(0)
    private let nextSample = Mutex(0)
    private let failsToStart = Mutex(false)

    /// Makes `start()` fail from now on, like with the microphone unplugged.
    func failStarts() { failsToStart.withLock { $0 = true } }

    var prepareCount: Int { prepares.withLock { $0 } }
    var unprepareCount: Int { unprepares.withLock { $0 } }
    var interruption: CaptureInterruption? { reason.withLock { $0 } }

    func start() throws -> AsyncStream<AudioChunk> {
        if failsToStart.withLock({ $0 }) { throw AudioIOError.noInputDevice }
        let (stream, continuation) = AsyncStream<AudioChunk>.makeStream()
        self.continuation.withLock { $0 = continuation }
        reason.withLock { $0 = nil }
        nextSample.withLock { $0 = 0 }
        return stream
    }

    /// Sends 100 ms of quiet audio.
    func send() {
        let start = nextSample.withLock { next in
            defer { next += 1600 }
            return next
        }
        _ = continuation.withLock { $0?.yield(AudioChunk(samples: Array(repeating: 0.01, count: 1600), startSample: start)) }
    }

    func stop() {
        continuation.withLock {
            $0?.finish()
            $0 = nil
        }
    }

    func prepare() { prepares.withLock { $0 += 1 } }
    func unprepare() { unprepares.withLock { $0 += 1 } }

    /// Ends the stream by itself, like the microphone after the input device changed.
    func interrupt(_ interruption: CaptureInterruption) {
        reason.withLock { $0 = interruption }
        stop()
    }
}

/// Holds a run open until `open()`. Ignores cancellation, so the run outlives the stop deadline.
private final class Gate: Sendable {
    private let state = Mutex<(open: Bool, waiters: [CheckedContinuation<Void, Never>])>((false, []))

    func open() {
        let waiters = state.withLock { state in
            state.open = true
            defer { state.waiters = [] }
            return state.waiters
        }
        waiters.forEach { $0.resume() }
    }

    func wait() async {
        await withCheckedContinuation { continuation in
            let resumeNow = state.withLock { state in
                if !state.open { state.waiters.append(continuation) }
                return state.open
            }
            if resumeNow { continuation.resume() }
        }
    }
}

/// Emits `events` at once, then either fails (an engine dying while listening) or waits for the
/// audio to end and, with a gate, stays open until it is opened.
private struct ScriptedRecognizer: DictationRecognizer {
    var refines = false
    var events: [TranscriptEvent] = [final("hello world")]
    var failsAfterEvents = false
    var gate: Gate?

    func run(audio: AsyncStream<AudioChunk>, emit: @escaping @Sendable (TranscriptEvent) -> Void) async throws {
        events.forEach(emit)
        if failsAfterEvents { throw EngineFailure() }
        for await _ in audio {}
        if let gate { await gate.wait() }
    }
}

/// Returns the text unchanged.
private struct EchoCleaner: TextCleaner {
    func clean(_ text: String, context: CleanupContext) async throws -> String { text }
}

/// Apple Intelligence's availability, flipped by a test.
private final class AvailabilitySwitch: Sendable {
    private let state = Mutex(false)
    var isAvailable: Bool {
        get { state.withLock { $0 } }
        set { state.withLock { $0 = newValue } }
    }
    func read() -> AppleIntelligenceCleaner.Availability {
        isAvailable ? .available : .unavailable("Apple Intelligence is still getting its model ready.")
    }
}

@MainActor
private final class FakeInserter: TextInserter {
    var outcome: InsertionOutcome
    /// Holds each insert until opened.
    var gate: Gate?
    var isSecureInputActive = false
    private(set) var texts: [String] = []

    init(outcome: InsertionOutcome, gate: Gate? = nil) {
        self.outcome = outcome
        self.gate = gate
    }

    func insert(_ text: String) async -> InsertionOutcome {
        texts.append(text)
        await gate?.wait()
        return outcome
    }
}

@MainActor
private final class FakePanel: DictationPanelPresenting {
    private(set) var shows: [Bool] = []
    private(set) var hides = 0
    func show(interactive: Bool) { shows.append(interactive) }
    func hide() { hides += 1 }
}

/// The setup window, never on screen.
@MainActor
private final class FakeSetupWindow: SetupWindowPresenting {
    private(set) var isVisible = false
    private(set) var shows = 0
    func show() {
        shows += 1
        isVisible = true
    }
    func close() { isVisible = false }
    private(set) var isAside = false
    func setAside(_ aside: Bool) { isAside = aside }
}

private func final(_ text: String) -> TranscriptEvent {
    let span = TimeSpan(start: 0, end: 1)
    let words = TimedTokenizer.words(from: [.init(text: text, span: span)], fallback: span)
    return .pass1(Pass1Result(text: text, words: words, span: span, isFinal: true))
}

@MainActor
private func eventually(_ condition: () -> Bool) async -> Bool {
    let clock = ContinuousClock()
    let end = clock.now + .seconds(3)
    while clock.now < end {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}

/// Covers the panel state machine with fakes: no microphone, paste, hotkey or panel window.
@MainActor
@Suite final class AppModelTests {
    private let suiteName = "dev.zclack.tests.\(UUID().uuidString)"
    private lazy var store = UserDefaults(suiteName: suiteName)!
    private let panel = FakePanel()
    private let capture = FakeCapture()
    private let setupWindow = FakeSetupWindow()
    /// Each test's own history folder (ADR-015): never the app's real one.
    let historyFolder = FileManager.default.temporaryDirectory
        .appending(path: "zclack-model-history-\(UUID().uuidString)/History.noindex")
    /// Imports go to a temporary folder: the app's real one is in the owner's zclack's container.
    private let modelStore = FileManager.default.temporaryDirectory
        .appending(path: "zclack-model-store-\(UUID().uuidString)")

    deinit {
        UserDefaults().removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: historyFolder.deletingLastPathComponent())
        try? FileManager.default.removeItem(at: modelStore)
    }

    private func makeModel(
        engines: EngineHub? = nil,
        recognizer: ScriptedRecognizer = ScriptedRecognizer(),
        inserter: any TextInserter = FakeInserter(outcome: .pasted),
        joiner: DictationJoiner? = nil,
        microphone: Permissions.Microphone = .granted,
        accessibility: Bool = true,
        stopDeadline: Duration = .milliseconds(1500),
        systemConflict: @escaping @MainActor (HotkeyCenter.Shortcut) -> Bool = { _ in false },
        reservedKeys: (@MainActor () -> HotkeyCenter.Shortcut.ReservedKeys)? = nil,
        takenCharacter: @escaping @MainActor (HotkeyCenter.Shortcut) -> String? = { _ in nil },
        announce: @escaping @MainActor (String) -> Void = { _ in },
        copy: @escaping @MainActor (String) -> Void = { _ in },
        hasRecognizer: @escaping @MainActor () -> Bool = { true },
        startNewInstance: @escaping @MainActor () async -> Bool = { false },
        quit: @escaping @MainActor () -> Void = {},
        permissions: Permissions? = nil,
        makeRecognizer: (@MainActor (EngineHub, Bool) -> (any DictationRecognizer)?)? = nil,
        makeAICleaner: @escaping @MainActor () -> any TextCleaner = { EchoCleaner() }
    ) -> AppModel {
        let status = Permissions.Status(microphone: microphone, accessibility: accessibility)
        let panel = panel
        let setupWindow = setupWindow
        // Never the real ones: they would start another zclack and quit the test host.
        var system = SystemCalls(
            shortcutConflict: systemConflict, takenCharacter: takenCharacter, announce: announce, copy: copy,
            startNewInstance: startNewInstance, quit: quit)
        if let reservedKeys { system.reservedKeys = reservedKeys }
        return AppModel(
            defaults: store,
            // Never the real Apple Intelligence: dictation start re-reads its availability.
            engines: engines ?? EngineHub(aiAvailability: { .unavailable("Not in tests.") }, prewarmAI: {}),
            models: ModelLibrary(storeRoot: modelStore, defaults: store),
            permissions: permissions ?? Permissions(probe: { status }),
            capture: capture,
            inserter: inserter,
            joiner: joiner,
            stopDeadline: stopDeadline,
            makeRecognizer: makeRecognizer ?? { _, _ in hasRecognizer() ? recognizer : nil },
            makePanel: { _ in panel },
            makeAICleaner: makeAICleaner,
            history: HistoryStore(defaults: store, folder: historyFolder),
            // Never macOS's login items.
            loginItem: LoginItem(service: SetupLoginItem(), appURL: URL(filePath: "/Applications/Zclack.app")),
            makeSetupWindow: { _ in setupWindow },
            system: system
        )
    }

    /// Starts a dictation and waits until the recognizer's text arrived.
    private func startAndHear(_ model: AppModel) async {
        model.startDictation()
        #expect(model.panel.state == .listening)
        #expect(await eventually { !model.session.snapshot.isEmpty })
    }

    @Test func hotkeyModeDefaultsToHoldToTalkAndPersists() {
        let model = makeModel()
        #expect(model.hotkey.mode == .holdToTalk)
        model.hotkey.mode = .toggle
        #expect(makeModel().hotkey.mode == .toggle)
    }

    @Test func cleanupSettingsDefaultOnAndPersist() {
        let model = makeModel()
        #expect(model.options.cleanupRules)
        #expect(model.options.aiCleanup)
        model.options.cleanupRules = false
        model.options.aiCleanup = false
        let reloaded = makeModel()
        #expect(!reloaded.options.cleanupRules)
        #expect(!reloaded.options.aiCleanup)
    }

    @Test func joiningDictationsDefaultsOffAndPersists() {
        let joiner = FakeDesk().makeJoiner()
        let model = makeModel(joiner: joiner)
        #expect(!model.options.joinsDictations)
        #expect(!joiner.isEnabled)
        model.options.joinsDictations = true
        #expect(joiner.isEnabled)
        let reloaded = FakeDesk().makeJoiner(enabled: false)
        #expect(makeModel(joiner: reloaded).options.joinsDictations)
        #expect(reloaded.isEnabled)
    }

    @Test(arguments: [HotkeyMode.holdToTalk, .toggle])
    func onlyThePastedTextIsJoined(mode: HotkeyMode) async {
        let desk = FakeDesk()
        let joiner = desk.makeJoiner()
        let inserter = PasteInserter(pasteboard: desk.pasteboard, environment: desk, restoreDelay: .zero, joiner: joiner)
        let model = makeModel(inserter: inserter, joiner: joiner)
        model.options.joinsDictations = true
        model.hotkey.mode = mode
        for _ in 0..<2 {
            model.hotkey.pressed()
            if mode == .toggle {
                desk.typeKey()
                model.hotkey.released()
            }
            #expect(await eventually { !model.session.snapshot.text.isEmpty })
            if mode == .toggle { model.hotkey.pressed() }
            desk.typeKey()
            model.hotkey.released()
            #expect(await eventually { model.session.phase == .idle && model.panel.state == .pasted })
            await joiner.waitUntilSettled()
        }
        #expect(desk.pasted == ["Hello world", " Hello world"])
        #expect(model.session.lastResult?.text == "Hello world")
        await inserter.waitForPendingRestore()
        desk.pasteboard.releaseGlobally()
    }

    @Test func cleanupPipelineFollowsSettingsAndAvailability() {
        let hub = EngineHub(modelRoot: FileManager.default.temporaryDirectory, aiAvailability: { .available })
        hub.checkAICleanup(prewarm: false)
        let model = makeModel(engines: hub)
        #expect(model.options.makeCleanup(refines: true)?.rules == true)
        #expect(model.options.makeCleanup(refines: true)?.model != nil)
        model.options.aiCleanup = false
        #expect(model.options.makeCleanup(refines: true)?.model == nil)
        model.options.cleanupRules = false
        #expect(model.options.makeCleanup(refines: true) == nil)
    }

    @Test func unavailableAppleIntelligenceMeansRulesOnly() {
        let hub = EngineHub(modelRoot: FileManager.default.temporaryDirectory, aiAvailability: { .unavailable("off") })
        hub.checkAICleanup(prewarm: false)
        let model = makeModel(engines: hub)
        #expect(model.options.makeCleanup(refines: true)?.model == nil)
        #expect(model.options.makeCleanup(refines: true)?.rules == true)
    }

    @Test func appleIntelligenceLoadsOnlyWhenAICleanupIsOn() async {
        var prewarms = 0
        let hub = EngineHub(modelRoot: FileManager.default.temporaryDirectory,
                            aiAvailability: { .available }, prewarmAI: { prewarms += 1 })
        let model = makeModel(engines: hub, recognizer: ScriptedRecognizer(refines: true))
        model.options.aiCleanup = false
        model.options.checkAICleanup() // launch
        #expect(hub.aiCleanup == .available)
        #expect(prewarms == 0)
        await startAndHear(model)
        await model.stopDictation()
        #expect(prewarms == 0)

        model.options.aiCleanup = true // the Settings switch
        #expect(prewarms == 1)
        model.options.aiCleanup = true // unchanged: no reload
        #expect(prewarms == 1)
        model.options.checkAICleanup()
        #expect(prewarms == 2)
        await startAndHear(model) // the dictation uses the model
        #expect(prewarms == 3)
        await model.stopDictation()
    }

    @Test func appleOnlyDictationNeitherBuildsNorLoadsTheModel() async {
        // Without pass 2 there are no segments for the model to clean (ADR-010).
        var prewarms = 0
        var cleanersMade = 0
        let hub = EngineHub(modelRoot: FileManager.default.temporaryDirectory,
                            aiAvailability: { .available }, prewarmAI: { prewarms += 1 })
        hub.checkAICleanup(prewarm: false)
        let model = makeModel(
            engines: hub,
            makeRecognizer: { _, _ in ScriptedRecognizer(refines: false) },
            makeAICleaner: { cleanersMade += 1; return EchoCleaner() })
        #expect(model.options.aiCleanup)
        #expect(model.options.makeCleanup(refines: false)?.model == nil)
        #expect(model.options.makeCleanup(refines: false)?.rules == true)
        #expect(cleanersMade == 0)
        await startAndHear(model)
        await model.stopDictation()
        #expect(prewarms == 0)
        #expect(cleanersMade == 0)
    }

    @Test func aiCleanupToggleDoesNotLoadAnUnavailableModel() {
        var prewarms = 0
        let hub = EngineHub(modelRoot: FileManager.default.temporaryDirectory,
                            aiAvailability: { .unavailable("off") }, prewarmAI: { prewarms += 1 })
        let model = makeModel(engines: hub)
        model.options.aiCleanup = false
        model.options.aiCleanup = true
        model.options.checkAICleanup()
        #expect(prewarms == 0)
    }

    @Test func appleIntelligenceBecomingReadyIsPickedUpWithoutRestart() {
        let availability = AvailabilitySwitch()
        let hub = EngineHub(modelRoot: FileManager.default.temporaryDirectory,
                            aiAvailability: { availability.read() }, prewarmAI: {})
        hub.checkAICleanup(prewarm: false) // at launch
        let model = makeModel(engines: hub)
        #expect(model.options.makeCleanup(refines: true)?.model == nil)
        availability.isAvailable = true
        #expect(model.options.makeCleanup(refines: true)?.model != nil)
        #expect(hub.aiCleanup == .available)
    }

    @Test func cleanupOffInsertsTheRawText() async {
        let inserter = FakeInserter(outcome: .pasted)
        let model = makeModel(inserter: inserter)
        model.options.cleanupRules = false
        model.options.aiCleanup = false
        await startAndHear(model)
        await model.stopDictation()
        #expect(inserter.texts == ["hello world"])
    }

    @Test func panelFadesOnlyForConfirmedText() {
        let live = TranscriptSnapshot(runs: [.init(text: "Hello world.", style: .confirmed), .init(text: "how", style: .tentative)])
        let moreLive = TranscriptSnapshot(runs: [.init(text: "Hello world.", style: .confirmed), .init(text: "how are", style: .tentative)])
        let cleaned = TranscriptSnapshot(runs: [.init(text: "Hello world.", style: .confirmed), .init(text: "How are you?", style: .confirmed)])
        #expect(TranscriptView.confirmedText(live) == "Hello world.")
        #expect(TranscriptView.confirmedText(live) == TranscriptView.confirmedText(moreLive))
        #expect(TranscriptView.confirmedText(cleaned) == "Hello world. How are you?")
    }

    @Test func launchWorkIsSkippedWhileHostingTests() {
        // AppDelegate calls launch() (hotkey registration, setup window) only when this is false.
        #expect(AppModel.isHostingTests)
    }

    @Test func transcriptTextJoinsRunsInOrder() {
        let snapshot = TranscriptSnapshot(runs: [.init(text: "Hello world.", style: .confirmed), .init(text: "how", style: .tentative)])
        #expect(String(TranscriptView.attributed(snapshot).characters) == "Hello world. how")
    }

    @Test func needsSetupIgnoresAccessibility() {
        func needsSetup(_ microphone: Permissions.Microphone, accessibility: Bool) -> Bool {
            let model = makeModel(microphone: microphone, accessibility: accessibility)
            model.permissions.refresh() // launch() does this in the app
            return model.setup.isNeeded
        }
        #expect(!needsSetup(.granted, accessibility: false))
        #expect(needsSetup(.denied, accessibility: true))
        #expect(needsSetup(.notDetermined, accessibility: true))
    }

    // MARK: Setup (ADR-018)

    @Test func setupOpensUntilFinishedOnce() {
        let model = makeModel()
        model.permissions.refresh()
        #expect(!model.setup.isNeeded)
        #expect(model.setup.shouldOpen) // never finished
        model.setup.finish()
        #expect(!model.setup.shouldOpen)
        #expect(!makeModel().setup.isUnfinished) // remembered
    }

    @Test func aMissingPastePermissionNeverReopensFinishedSetup() {
        let model = makeModel(accessibility: false)
        model.permissions.refresh()
        model.setup.finish()
        #expect(!model.setup.shouldOpen)
    }

    @Test func restartRemembersTheStepOnce() {
        let model = makeModel(accessibility: false)
        model.setup.rememberStep(.paste)
        let restarted = makeModel(accessibility: false)
        #expect(restarted.setup.takeRememberedStep() == .paste)
        #expect(restarted.setup.takeRememberedStep() == nil)
    }

    @Test func setupOpensOnItsOwnOncePerLaunch() {
        let model = makeModel()
        model.permissions.refresh()
        model.setup.openIfNeeded()
        #expect(setupWindow.shows == 1)
        setupWindow.close() // without finishing
        model.setup.openIfNeeded() // the speech model check ended
        #expect(setupWindow.shows == 1)
        model.setup.show() // the user asks
        #expect(setupWindow.shows == 2)
    }

    @Test func setupTheUserClosedIsNotReopened() {
        let model = makeModel()
        model.permissions.refresh()
        model.setup.show()
        setupWindow.close()
        model.setup.openIfNeeded()
        #expect(setupWindow.shows == 1)
    }

    @Test func setupWaitsForTheDictationToEnd() async {
        let model = makeModel()
        await startAndHear(model)
        model.setup.openIfNeeded()
        #expect(setupWindow.shows == 0)
        await model.stopDictation()
        #expect(await eventually { setupWindow.shows == 1 })
    }

    @Test func anOpenSetupKeepsItsStep() {
        let model = makeModel(accessibility: false)
        model.setup.show()
        #expect(model.setup.flow.step == .paste)
        model.setup.skipPaste()
        #expect(model.setup.flow.step == .tryIt)
        model.setup.show() // the menu, or a dictation that found something missing
        #expect(model.setup.flow.step == .tryIt)
        model.setup.update() // the window's poll
        #expect(model.setup.flow.step == .tryIt)
        model.setup.finish()
        #expect(!setupWindow.isVisible)
        model.setup.show() // opened anew: from the first step that isn't done
        #expect(model.setup.flow.step == .paste)
    }

    /// Settings' Allow… and Run Setup Again… go to what needs doing, even from a setup window
    /// left on "Try it" after a skip.
    @Test func runningSetupAgainLeavesASkippedStep() {
        var spoken: [String] = []
        let model = makeModel(accessibility: false, announce: { spoken.append($0) })
        model.setup.show()
        model.setup.skipPaste()
        spoken = []
        model.setup.runAgain()
        #expect(model.setup.flow.step == .paste && !model.setup.flow.pasteStillOff)
        #expect(setupWindow.shows == 2)
        #expect(spoken == ["Step 3 of 4: Let zclack paste for you"])
        model.setup.runAgain() // already there: nothing new to say
        #expect(spoken.count == 1)
    }

    @Test func runningSetupAgainKeepsSayingPasteIsStillOff() {
        let model = makeModel(accessibility: false)
        model.setup.show(resuming: .paste)
        model.setup.runAgain()
        #expect(model.setup.flow.pasteStillOff)
    }

    @Test func restartWaitsForTheDictationToEnd() async {
        var starts = 0
        let model = makeModel(accessibility: false, startNewInstance: {
            starts += 1
            return true
        })
        model.setup.show()
        await startAndHear(model)
        model.setup.relaunch()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(starts == 0)
        #expect(model.setup.takeRememberedStep() == nil)
        await model.stopDictation()
        model.setup.relaunch()
        #expect(await eventually { starts == 1 })
    }

    @Test func restartWaitsForUnpastedText() async {
        var starts = 0
        let model = makeModel(
            inserter: FakeInserter(outcome: .blockedBySecureInput),
            startNewInstance: { starts += 1; return true })
        await startAndHear(model)
        await model.stopDictation()
        #expect(!model.setup.canRelaunch)
        model.setup.relaunch()
        #expect(model.session.snapshot.text == "Hello world")
        #expect(model.setup.takeRememberedStep() == nil)
        model.panel.dismiss()
        #expect(model.setup.canRelaunch)
        model.setup.relaunch()
        #expect(await eventually { starts == 1 })
    }

    /// Text zclack copied is on the clipboard, so a restart loses nothing.
    @Test func restartDoesNotWaitForCopiedText() async {
        let model = makeModel(inserter: FakeInserter(outcome: .copiedOnly), accessibility: false)
        await startAndHear(model)
        await model.stopDictation()
        #expect(!model.panel.hasUnpastedText && model.setup.canRelaunch)
    }

    /// The new copy takes a moment to start; words spoken meanwhile would be lost with this one.
    @Test func noDictationStartsWhileRestarting() {
        let model = makeModel(accessibility: false, startNewInstance: { true })
        model.setup.show()
        model.setup.relaunch()
        model.startDictation()
        #expect(model.session.phase == .idle)
    }

    @Test func turningOnPasteInSystemSettingsContinuesSetupWithoutARestart() async {
        var starts = 0
        var granted = false
        let model = makeModel(
            startNewInstance: { starts += 1; return true },
            permissions: Permissions(
                probe: { .init(microphone: .granted, accessibility: granted) },
                requestPostEventAccess: {}, showManualGrant: {}))
        model.setup.show()
        #expect(!model.setup.openedPasteSettings && !setupWindow.isAside)
        model.setup.openPasteSettings()
        #expect(model.setup.openedPasteSettings && setupWindow.isAside)
        #expect(model.setup.flow.step == .paste)
        granted = true
        model.permissions.refresh() // the window's poll
        model.setup.update()
        #expect(model.setup.flow.step == .tryIt)
        #expect(!setupWindow.isAside)
        #expect(starts == 0)
    }

    @Test func skippingPasteAfterOpeningSettingsBringsTheWindowBack() {
        let model = makeModel(accessibility: false)
        model.setup.show()
        model.setup.openPasteSettings()
        model.setup.skipPaste()
        #expect(!setupWindow.isAside)
        setupWindow.close()
        model.setup.show() // opened anew
        #expect(!model.setup.openedPasteSettings)
    }

    @Test func aFailedRestartSaysSoUntilTheNextTry() async {
        var starts = 0
        var spoken: [String] = []
        let model = makeModel(accessibility: false, announce: { spoken.append($0) }, startNewInstance: {
            starts += 1
            return false
        })
        model.setup.show()
        #expect(!model.setup.restartFailed)
        model.setup.relaunch()
        #expect(await eventually { model.setup.restartFailed })
        #expect(spoken == [SetupModel.restartFailure])
        model.setup.relaunch()
        #expect(!model.setup.restartFailed) // cleared by the next try
        #expect(await eventually { starts == 2 && model.setup.restartFailed })
    }

    @Test func launchCarriesOnAfterARestart() {
        let model = makeModel(accessibility: false)
        model.setup.finish() // the restart button works whether or not setup was finished
        model.setup.rememberStep(.paste)
        model.permissions.refresh()
        model.setup.openAtLaunch()
        #expect(setupWindow.shows == 1)
        #expect(model.setup.flow.step == .paste && model.setup.flow.pasteStillOff)
        setupWindow.close()
        model.setup.openAtLaunch() // the next launch
        #expect(setupWindow.shows == 1)
    }

    @Test func restartingLetsGoOfTheHotkeyBeforeTheNewCopyStarts() async {
        let shortcut = HotkeyCenter.Shortcut(
            keyCode: UInt32(kVK_F15), modifiers: UInt32(cmdKey | controlKey | optionKey))
        var freeAtStart: [Bool] = []
        var quits = 0
        let model = makeModel(
            accessibility: false,
            startNewInstance: {
                freeAtStart.append(self.isFree(shortcut))
                return true
            },
            quit: { quits += 1 })
        model.hotkey.changeShortcut(shortcut)
        model.hotkey.activate()
        defer { model.hotkey.deactivate() }
        model.setup.show()
        model.setup.relaunch()
        model.setup.relaunch() // a second click starts no second copy
        #expect(await eventually { quits == 1 })
        #expect(freeAtStart == [true])
        #expect(makeModel().setup.takeRememberedStep() == .paste) // left for the new copy
    }

    @Test func aRestartThatFailsForgetsTheStepAndKeepsTheHotkey() async {
        let shortcut = HotkeyCenter.Shortcut(
            keyCode: UInt32(kVK_F16), modifiers: UInt32(cmdKey | controlKey | optionKey))
        var starts = 0
        var quits = 0
        let model = makeModel(
            accessibility: false,
            startNewInstance: {
                starts += 1
                return false
            },
            quit: { quits += 1 })
        model.hotkey.changeShortcut(shortcut)
        model.hotkey.activate()
        defer { model.hotkey.deactivate() }
        model.setup.show()
        model.setup.relaunch()
        #expect(await eventually { starts == 1 && !isFree(shortcut) })
        #expect(model.setup.takeRememberedStep() == nil)
        #expect(quits == 0)
        model.setup.relaunch() // the button works again
        #expect(await eventually { starts == 2 && !isFree(shortcut) })
    }

    @Test func panelStopButtonStopsTheSession() async {
        let inserter = FakeInserter(outcome: .pasted)
        let model = makeModel(inserter: inserter)
        await startAndHear(model)
        model.stopFromPanel()
        #expect(await eventually { model.session.phase == .idle && model.panel.state == .pasted })
        #expect(inserter.texts == ["Hello world"])
    }

    @Test func panelStopDoesNothingWhenNotDictating() async {
        let inserter = FakeInserter(outcome: .pasted)
        let model = makeModel(inserter: inserter)
        model.stopFromPanel()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(model.session.phase == .idle)
        #expect(model.panel.state == .hidden)
        #expect(inserter.texts.isEmpty)
    }

    @Test func stopHintNamesTheHotkeyGesture() async {
        let model = makeModel()
        model.permissions.refresh() // launch() does this in the app
        model.hotkey.mode = .toggle
        #expect(model.stopHint == "\(model.hotkey.shortcutDisplay) to finish")
        model.hotkey.mode = .holdToTalk
        model.hotkey.pressed() // starts dictating; the keys are held
        #expect(model.stopHint == "Release to paste")
        model.hotkey.released()
        #expect(await eventually { model.session.phase == .idle })
        // Started from the menu in hold mode: pressing (and releasing) the hotkey stops.
        #expect(model.stopHint == "\(model.hotkey.shortcutDisplay) to finish")
    }

    @Test func panelSaysWhetherParakeetRefinesThisDictation() async {
        let refined = makeModel(recognizer: ScriptedRecognizer(refines: true))
        await startAndHear(refined)
        #expect(refined.session.isRefining)
        #expect(refined.accuracyNote == nil)
        await refined.stopDictation()

        let loading = makeModel(recognizer: ScriptedRecognizer(refines: false))
        await startAndHear(loading)
        #expect(!loading.session.isRefining)
        #expect(loading.accuracyNote == "Basic accuracy")
        await loading.stopDictation()

        let missing = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let engines = EngineHub(modelRoot: missing)
        await engines.prepareRefinement()
        let unavailable = makeModel(engines: engines, recognizer: ScriptedRecognizer(refines: false))
        await startAndHear(unavailable)
        #expect(unavailable.accuracyNote == "Basic accuracy")
        await unavailable.stopDictation()
    }

    @Test func pastedTextShowsPastedThenHides() async {
        let inserter = FakeInserter(outcome: .pasted)
        let model = makeModel(inserter: inserter)
        await startAndHear(model)
        await model.stopDictation()
        #expect(inserter.texts == ["Hello world"])
        #expect(model.panel.state == .pasted)
        #expect(model.panel.hasPendingAutoHide)
        #expect(await eventually { model.panel.state == .hidden })
        #expect(panel.hides == 1)
    }

    @Test func voiceOverHearsTheOutcomeOnly() async {
        var spoken: [String] = []
        let model = makeModel(announce: { spoken.append($0) })
        await startAndHear(model)
        #expect(spoken.isEmpty) // the microphone would hear it
        await model.stopDictation()
        #expect(spoken == ["Pasted"])
        #expect(await eventually { model.panel.state == .hidden })
        #expect(spoken == ["Pasted"]) // hiding says nothing
    }

    @Test func secureInputKeepsTheTextWithoutAutoHide() async {
        let model = makeModel(inserter: FakeInserter(outcome: .blockedBySecureInput))
        await startAndHear(model)
        await model.stopDictation()
        guard case .kept = model.panel.state else {
            Issue.record("expected .kept, got \(model.panel.state)")
            return
        }
        #expect(!model.panel.hasPendingAutoHide)
        #expect(panel.shows.last == true) // interactive: Copy and Dismiss
        #expect(model.session.lastResult?.text == "Hello world")
    }

    @Test func copiedOnlyHidesByItselfAndExplainsWhy() async {
        let withoutAccessibility = makeModel(inserter: FakeInserter(outcome: .copiedOnly), accessibility: false)
        await startAndHear(withoutAccessibility)
        await withoutAccessibility.stopDictation()
        guard case .kept(let message) = withoutAccessibility.panel.state else {
            Issue.record("expected .kept, got \(withoutAccessibility.panel.state)")
            return
        }
        #expect(message == "Copied. Press ⌘V to paste.")
        #expect(withoutAccessibility.panel.hasPendingAutoHide)

        let keysHeld = makeModel(inserter: FakeInserter(outcome: .copiedOnly), accessibility: true)
        await startAndHear(keysHeld)
        await keysHeld.stopDictation()
        #expect(keysHeld.panel.state == .kept("Copied. Press ⌘V to paste. To paste automatically, release the hotkey sooner."))
    }

    @Test func pipelineFailureWithTextKeepsIt() async {
        let model = makeModel(recognizer: ScriptedRecognizer(failsAfterEvents: true))
        model.startDictation()
        #expect(await eventually { model.session.phase == .idle })
        guard case .kept(let message) = model.panel.state else {
            Issue.record("expected .kept, got \(model.panel.state)")
            return
        }
        #expect(message == "Speech recognition stopped unexpectedly. Try again. Your text was not pasted.")
        #expect(!model.panel.hasPendingAutoHide)
        #expect(model.session.lastResult?.text == "Hello world") // the final rules pass runs on an unexpected end too
    }

    @Test func pipelineFailureWithoutTextShowsANotice() async {
        let model = makeModel(recognizer: ScriptedRecognizer(events: [], failsAfterEvents: true))
        model.startDictation()
        #expect(await eventually { model.session.phase == .idle })
        guard case .notice = model.panel.state else {
            Issue.record("expected .notice, got \(model.panel.state)")
            return
        }
        #expect(model.panel.hasPendingAutoHide)
    }

    @Test func microphoneChangeInsertsTheTextAndSaysWhy() async {
        let inserter = FakeInserter(outcome: .pasted)
        let model = makeModel(inserter: inserter)
        await startAndHear(model)
        capture.interrupt(.inputChanged)
        #expect(await eventually { model.session.phase == .idle && model.panel.state != .listening })
        #expect(inserter.texts == ["Hello world"])
        #expect(model.panel.state == .notice("The microphone changed, so dictation stopped. Your text was pasted."))
        #expect(model.panel.hasPendingAutoHide)
    }

    @Test func microphoneEndingTheDictationShowsFinishingFirst() async {
        let gate = Gate()
        let model = makeModel(inserter: FakeInserter(outcome: .pasted, gate: gate))
        await startAndHear(model)
        capture.interrupt(.inputChanged)
        #expect(await eventually { model.panel.state == .finishing })
        gate.open()
        #expect(await eventually { model.panel.state == .notice("The microphone changed, so dictation stopped. Your text was pasted.") })
    }

    @Test func microphoneLossWhileCopyOnlyKeepsTheTextWithTheReason() async {
        let model = makeModel(inserter: FakeInserter(outcome: .copiedOnly), accessibility: true)
        await startAndHear(model)
        capture.interrupt(.inputLost)
        #expect(await eventually { model.session.phase == .idle && model.panel.state != .listening })
        // The hotkey may still be held in hold-to-talk mode: no advice to release it sooner.
        #expect(model.panel.state == .kept("The microphone was disconnected, so dictation stopped. Copied. Press ⌘V to paste."))
    }

    @Test func microphoneLossWithSecureInputKeepsTheText() async {
        let model = makeModel(inserter: FakeInserter(outcome: .blockedBySecureInput))
        await startAndHear(model)
        capture.interrupt(.inputLost)
        #expect(await eventually { model.session.phase == .idle && model.panel.state != .listening })
        #expect(model.panel.state == .kept(
            "The microphone was disconnected, so dictation stopped. Not pasted: a password field is active."))
        #expect(!model.panel.hasPendingAutoHide)
    }

    @Test func microphoneLossWithoutTextShowsTheReason() async {
        let inserter = FakeInserter(outcome: .pasted)
        let model = makeModel(recognizer: ScriptedRecognizer(events: []), inserter: inserter)
        model.startDictation()
        capture.interrupt(.inputLost)
        #expect(await eventually { model.session.phase == .idle && model.panel.state != .listening })
        #expect(inserter.texts.isEmpty)
        #expect(model.panel.state == .notice("The microphone was disconnected, so dictation stopped."))
    }

    @Test func aKnownMicrophoneGrantIsReReadOnlyOnceListening() async {
        final class Probe {
            weak var model: AppModel?
            var microphone = Permissions.Microphone.granted
            var phasesSeen: [DictationSession.Phase?] = []
        }
        let probe = Probe()
        let inserter = FakeInserter(outcome: .pasted)
        let model = makeModel(
            inserter: inserter,
            permissions: Permissions(probe: {
                probe.phasesSeen.append(probe.model?.session.phase)
                return Permissions.Status(microphone: probe.microphone, accessibility: true)
            }))
        probe.model = model
        model.permissions.refresh() // launch() does this in the app
        probe.phasesSeen = []
        model.startDictation()
        #expect(probe.phasesSeen == [.listening])
        await model.stopDictation()

        #expect(inserter.texts == ["Hello world"])

        // Turned off in System Settings since: the dictation ends by itself, inserts nothing
        // (whatever was heard came after access ended), and says why.
        probe.microphone = .denied
        model.startDictation()
        #expect(await eventually { model.session.phase == .idle && model.panel.state != .listening })
        #expect(inserter.texts == ["Hello world"])
        #expect(model.panel.state == .notice("Microphone access is off. Turn it on in System Settings → Privacy & Security → Microphone."))
    }

    /// A dictation must not start only to find the microphone off, with text waiting in the panel.
    @Test func unpastedTextSurvivesMicrophoneAccessBeingTurnedOff() async {
        var microphone = Permissions.Microphone.granted
        let model = makeModel(
            inserter: FakeInserter(outcome: .blockedBySecureInput),
            permissions: Permissions(probe: { .init(microphone: microphone, accessibility: true) }))
        await startAndHear(model)
        await model.stopDictation()
        #expect(model.panel.hasUnpastedText)
        microphone = .denied
        model.startDictation()
        #expect(model.session.phase == .idle)
        #expect(model.session.snapshot.text == "Hello world")
        #expect(model.panel.state == .kept(
            "Couldn't start: Microphone access is off. Your earlier text is still here."))
        #expect(setupWindow.isVisible)
        // With access back, the next dictation starts as usual.
        microphone = .granted
        await startAndHear(model)
        #expect(model.panel.state == .listening)
        await model.stopDictation()
    }

    // MARK: Text that was not pasted

    /// In press-to-start mode, a press meant to stop a dictation that has just failed starts a new
    /// one. The text must survive that.
    @Test func unpastedTextComesBackAfterTheNextDictation() async {
        var copied: [String] = []
        var fails = true
        let model = makeModel(
            copy: { copied.append($0) },
            makeRecognizer: { _, _ in ScriptedRecognizer(events: fails ? [final("hello world")] : [], failsAfterEvents: fails) })
        model.hotkey.mode = .toggle
        model.startDictation()
        #expect(await eventually { model.session.phase == .idle })
        #expect(model.panel.unpastedText == "Hello world")
        fails = false
        model.hotkey.pressed()
        model.hotkey.released()
        #expect(model.panel.state == .listening)
        #expect(model.panel.snapshot.isEmpty) // the new dictation has the panel to itself
        await model.stopDictation()
        #expect(model.panel.state == .nothingHeard)
        #expect(await eventually { model.panel.state == .kept(PanelModel.earlierTextMessage) })
        #expect(model.panel.snapshot.text == "Hello world")
        #expect(model.panelContent?.showsCopy == true && model.panelContent?.showsTranscript == true)
        #expect(!model.panel.hasPendingAutoHide)
        #expect(panel.shows.last == true)
        #expect(model.canCopyLastDictation) // a dictation without words doesn't replace it either
        model.panel.copyText()
        #expect(copied == ["Hello world"])
        #expect(model.panel.state == .hidden && !model.panel.hasUnpastedText)
    }

    @Test func aPastedDictationLeavesTheEarlierTextWaiting() async {
        let inserter = FakeInserter(outcome: .blockedBySecureInput)
        let model = makeModel(inserter: inserter)
        await startAndHear(model)
        await model.stopDictation()
        inserter.outcome = .pasted
        await startAndHear(model)
        await model.stopDictation()
        #expect(model.panel.state == .pasted)
        #expect(model.panel.hasUnpastedText && !model.setup.canRelaunch)
        #expect(await eventually { model.panel.state == .kept(PanelModel.earlierTextMessage) })
        model.panel.dismiss()
        #expect(model.panel.state == .hidden && !model.panel.hasUnpastedText)
    }

    @Test func dismissingCopiedTextShowsTheEarlierTextAgain() async {
        let inserter = FakeInserter(outcome: .blockedBySecureInput)
        let model = makeModel(inserter: inserter)
        await startAndHear(model)
        await model.stopDictation()
        inserter.outcome = .copiedOnly
        await startAndHear(model)
        await model.stopDictation()
        #expect(model.panel.hasPendingAutoHide) // the copied text, which hides by itself
        model.panel.dismiss()
        #expect(model.panel.state == .kept(PanelModel.earlierTextMessage))
    }

    @Test func twoUnpastedTextsAreKeptTogether() async {
        var copied: [String] = []
        let model = makeModel(inserter: FakeInserter(outcome: .blockedBySecureInput), copy: { copied.append($0) })
        for _ in 0..<2 {
            await startAndHear(model)
            await model.stopDictation()
        }
        #expect(model.panel.snapshot.text == "Hello world\n\nHello world")
        model.panel.copyText()
        #expect(copied == ["Hello world\n\nHello world"])
    }

    // MARK: Quitting

    @Test func quittingAsksOnlyWhenWordsWouldBeLost() async {
        let gate = Gate()
        let inserter = FakeInserter(outcome: .blockedBySecureInput, gate: gate)
        let model = makeModel(inserter: inserter)
        #expect(model.quitWarning == nil)
        await startAndHear(model)
        #expect(model.quitWarning == .dictating)
        let stop = Task { await model.stopDictation() }
        #expect(await eventually { !inserter.texts.isEmpty })
        #expect(model.quitWarning == .dictating) // stopped, but not pasted yet
        gate.open()
        await stop.value
        #expect(model.quitWarning == .unpastedText)
        model.panel.dismiss()
        #expect(model.quitWarning == nil)
        inserter.outcome = .pasted
        await startAndHear(model)
        await model.stopDictation()
        #expect(model.quitWarning == nil)
    }

    @Test func aRestartDoesNotAsk() async {
        var warning: QuitWarning? = .dictating
        var quits = 0
        var model: AppModel?
        model = makeModel(accessibility: false, startNewInstance: { true }, quit: {
            warning = model?.quitWarning
            quits += 1
        })
        model?.setup.show()
        model?.setup.relaunch()
        #expect(await eventually { quits == 1 })
        #expect(warning == nil)
    }

    @Test(arguments: [QuitWarning.dictating, .unpastedText])
    func returnDoesNotQuit(warning: QuitWarning) {
        let alert = warning.makeAlert()
        #expect(alert.buttons.map(\.title) == [warning.stayButton, "Quit"])
        #expect(alert.buttons.map(\.keyEquivalent) == ["\r", ""])
    }

    @Test func microphoneIsPreparedOnlyWithPermission() {
        let denied = makeModel(microphone: .denied)
        denied.permissions.refresh() // launch() does this in the app
        denied.prepareMicrophone()
        #expect(capture.prepareCount == 0)
        #expect(capture.unprepareCount == 1) // releases anything prepared before access was turned off
        let granted = makeModel(microphone: .granted)
        granted.permissions.refresh()
        granted.prepareMicrophone()
        #expect(capture.prepareCount == 1)
    }

    @Test func pressWhileFinishingShowsANotice() async {
        let gate = Gate()
        let inserter = FakeInserter(outcome: .pasted, gate: gate)
        let model = makeModel(inserter: inserter)
        await startAndHear(model)
        let stop = Task { await model.stopDictation() }
        #expect(await eventually { !inserter.texts.isEmpty })
        #expect(model.session.phase == .finishing)
        model.startDictation()
        #expect(model.panel.state == .notice("Finishing the previous dictation…"))
        #expect(model.panel.hasPendingAutoHide)
        gate.open()
        await stop.value
        #expect(model.panel.state == .pasted)
        #expect(model.session.phase == .idle)
    }

    @Test func pressWhileDrainingShowsANotice() async {
        let gate = Gate()
        let model = makeModel(recognizer: ScriptedRecognizer(gate: gate), stopDeadline: .milliseconds(50))
        await startAndHear(model)
        await model.stopDictation()
        #expect(model.session.phase == .draining)
        #expect(model.panel.state == .pasted)
        model.hotkey.pressed()
        model.hotkey.released()
        #expect(model.panel.state == .notice("Finishing the previous dictation…"))
        #expect(model.panel.hasPendingAutoHide)
        gate.open()
        #expect(await eventually { model.session.phase == .idle })
    }

    @Test func pressWhileDrainingKeepsTheKeptText() async {
        let gate = Gate()
        let model = makeModel(
            recognizer: ScriptedRecognizer(gate: gate),
            inserter: FakeInserter(outcome: .blockedBySecureInput),
            stopDeadline: .milliseconds(50))
        await startAndHear(model)
        await model.stopDictation()
        #expect(model.session.phase == .draining)
        let kept = model.panel.state
        guard case .kept = kept else {
            Issue.record("expected .kept, got \(kept)")
            gate.open()
            return
        }
        model.hotkey.pressed()
        model.hotkey.released()
        #expect(model.panel.state == kept)
        #expect(!model.panel.hasPendingAutoHide)
        gate.open()
        #expect(await eventually { model.session.phase == .idle })
        #expect(model.panel.state == kept)
    }

    // MARK: A dictation that fails to start

    private static let noMicrophone = "No microphone found. Connect one and try again."
    private static let keptAfterNoMicrophone = PanelModel.State.kept(
        "Couldn't start: \(noMicrophone) Your earlier text is still here.")

    @Test func aFailedStartKeepsBlockedText() async {
        var spoken: [String] = []
        let model = makeModel(inserter: FakeInserter(outcome: .blockedBySecureInput), announce: { spoken.append($0) })
        await startAndHear(model)
        await model.stopDictation()
        capture.failStarts()
        model.startDictation()
        #expect(model.panel.state == Self.keptAfterNoMicrophone)
        #expect(!model.panel.hasPendingAutoHide)
        #expect(panel.shows.last == true) // still Copy and Dismiss
        model.startDictation() // the reason does not pile up
        #expect(model.panel.state == Self.keptAfterNoMicrophone)
        #expect(model.session.snapshot.text == "Hello world")
    }

    @Test func aFailedStartKeepsTheTextOfAnEngineFailure() async {
        let model = makeModel(recognizer: ScriptedRecognizer(failsAfterEvents: true))
        model.startDictation()
        #expect(await eventually { model.session.phase == .idle })
        capture.failStarts()
        model.startDictation()
        #expect(model.panel.state == Self.keptAfterNoMicrophone)
        #expect(!model.panel.hasPendingAutoHide)
        #expect(model.session.snapshot.text == "Hello world")
    }

    @Test func noRecognizerKeepsBlockedText() async {
        var available = true
        let model = makeModel(
            inserter: FakeInserter(outcome: .blockedBySecureInput), hasRecognizer: { available })
        await startAndHear(model)
        await model.stopDictation()
        available = false
        model.startDictation()
        #expect(model.panel.state == .kept(
            "Couldn't start: Still loading. Try again in a few seconds. Your earlier text is still here."))
        #expect(!model.panel.hasPendingAutoHide)
    }

    @Test func copyAfterAFailedStartStillCopiesTheText() async {
        var copied: [String] = []
        let model = makeModel(inserter: FakeInserter(outcome: .blockedBySecureInput), copy: { copied.append($0) })
        await startAndHear(model)
        await model.stopDictation()
        capture.failStarts()
        model.startDictation()
        model.panel.copyText()
        #expect(copied == ["Hello world"])
        #expect(model.panel.state == .hidden)
    }

    @Test func aFailedStartWithoutKeptTextShowsTheReason() {
        capture.failStarts()
        let model = makeModel()
        model.startDictation()
        #expect(model.panel.state == .notice(Self.noMicrophone))
        #expect(model.panel.hasPendingAutoHide)
    }

    @Test func stillLoadingStaysForFourSeconds() {
        let model = makeModel(hasRecognizer: { false })
        model.startDictation()
        #expect(model.panel.state == .notice("Still loading. Try again in a few seconds."))
        #expect(model.panel.autoHideDelay == .seconds(4))
        #expect(model.panel.hasPendingAutoHide)
    }

    @Test func startingAgainWhilePastedKeepsThePanel() async throws {
        let model = makeModel()
        await startAndHear(model)
        await model.stopDictation()
        #expect(model.panel.state == .pasted)
        model.startDictation()
        try await Task.sleep(for: .milliseconds(1000))
        #expect(model.panel.state == .listening)
        #expect(panel.hides == 0)
        await model.stopDictation()
    }

    @Test func releaseToCopyWhileHeldWithoutThePastePermission() async {
        let model = makeModel(accessibility: false)
        model.permissions.refresh() // launch() does this in the app
        model.hotkey.pressed()
        #expect(model.stopHint == "Release to copy")
        model.hotkey.released()
        #expect(await eventually { model.session.phase == .idle })
    }

    @Test func keptTextIsAnnouncedOnce() async {
        var spoken: [String] = []
        let model = makeModel(inserter: FakeInserter(outcome: .blockedBySecureInput), announce: { spoken.append($0) })
        await startAndHear(model)
        await model.stopDictation()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(spoken == ["Not pasted: a password field is active."])
    }

    // MARK: Settings: hotkey and speech (ADR-014)

    private typealias Shortcut = HotkeyCenter.Shortcut

    /// Shortcuts nothing else uses, so tests never clash with real apps. Each test uses its own
    /// keys, since tests run in parallel. HotkeyCenterTests use F18 and F19.
    private static func rare(_ keyCode: Int) -> Shortcut {
        Shortcut(keyCode: UInt32(keyCode), modifiers: UInt32(cmdKey | controlKey | optionKey | shiftKey))
    }

    /// Whether `shortcut` is free, that is, not registered by the model under test.
    private func isFree(_ shortcut: Shortcut) -> Bool {
        let probe = HotkeyCenter()
        defer { probe.invalidate() }
        return (try? probe.register(shortcut)) != nil
    }

    @Test func shortcutDefaultsToControlOptionSpaceAndPersists() {
        let model = makeModel()
        #expect(model.hotkey.shortcut == .defaultDictation)
        #expect(model.hotkey.shortcutDisplay == "⌃⌥Space")
        let new = Self.rare(kVK_F20)
        #expect(model.hotkey.changeShortcut(new))
        #expect(model.hotkey.shortcutDisplay == "⌃⌥⇧⌘F20")
        #expect(makeModel().hotkey.shortcut == new)
        model.hotkey.resetShortcut()
        #expect(model.hotkey.shortcut == .defaultDictation)
        #expect(makeModel().hotkey.shortcut == .defaultDictation)
    }

    @Test func anUnusableStoredShortcutFallsBackToTheDefault() {
        store.set(kVK_ANSI_K, forKey: "hotkeyKeyCode")
        store.set(0, forKey: "hotkeyModifiers")
        #expect(makeModel().hotkey.shortcut == .defaultDictation)
    }

    @Test func anUnusableShortcutIsRefusedAndExplained() {
        let model = makeModel()
        #expect(!model.hotkey.changeShortcut(Shortcut(keyCode: UInt32(kVK_ANSI_K), modifiers: UInt32(shiftKey))))
        #expect(model.hotkey.shortcut == .defaultDictation)
        #expect(model.hotkey.shortcutMessage == Shortcut.Problem.needsModifier.message)
        #expect(model.hotkey.changeShortcut(Self.rare(kVK_F20)))
        #expect(model.hotkey.shortcutMessage == nil)
    }

    @Test func panelHintNamesTheNewShortcut() {
        let model = makeModel()
        model.hotkey.mode = .toggle
        model.hotkey.changeShortcut(Self.rare(kVK_F20))
        #expect(model.stopHint == "⌃⌥⇧⌘F20 to finish")
    }

    @Test func changingTheShortcutMovesTheRegisteredHotkey() {
        let model = makeModel()
        model.hotkey.changeShortcut(Self.rare(kVK_F13)) // before launch: stored only
        #expect(isFree(Self.rare(kVK_F13)))
        model.hotkey.activate() // launch
        defer { model.hotkey.deactivate() }
        #expect(model.hotkey.error == nil)
        #expect(!isFree(Self.rare(kVK_F13)))
        #expect(model.hotkey.changeShortcut(Self.rare(kVK_F14)))
        #expect(isFree(Self.rare(kVK_F13)))
        #expect(!isFree(Self.rare(kVK_F14)))
    }

    @Test func aShortcutInUseKeepsTheWorkingHotkey() throws {
        let other = HotkeyCenter()
        defer { other.invalidate() }
        try other.register(Self.rare(kVK_F15))
        let model = makeModel()
        model.hotkey.changeShortcut(Self.rare(kVK_F16))
        model.hotkey.activate()
        defer { model.hotkey.deactivate() }
        #expect(!model.hotkey.changeShortcut(Self.rare(kVK_F15)))
        #expect(model.hotkey.shortcut == Self.rare(kVK_F16))
        #expect(model.hotkey.shortcutMessage?.contains("already in use") == true)
        #expect(model.hotkey.shortcutMessage?.contains("⌃⌥⇧⌘F16") == true)
        #expect(model.hotkey.error == nil)
        #expect(!isFree(Self.rare(kVK_F16))) // still zclack's
        #expect(makeModel().hotkey.shortcut == Self.rare(kVK_F16)) // the refused one is not stored
    }

    @Test func recordingTurnsTheHotkeyOffUntilItEnds() {
        let shortcut = Self.rare(kVK_F17)
        let model = makeModel()
        model.hotkey.changeShortcut(shortcut)
        model.hotkey.activate()
        defer { model.hotkey.deactivate() }
        model.hotkey.beginRecording()
        #expect(model.hotkey.isRecording)
        // Pressing the current shortcut now records it instead of starting a dictation.
        #expect(isFree(shortcut))
        model.hotkey.record(.rejected("Try another."))
        #expect(model.hotkey.isRecording)
        #expect(model.hotkey.shortcutMessage == "Try another.")
        model.hotkey.record(.cancel) // Escape
        #expect(!model.hotkey.isRecording)
        #expect(model.hotkey.shortcutMessage == nil)
        #expect(!isFree(shortcut))

        model.hotkey.beginRecording()
        model.hotkey.record(.record(shortcut)) // the same one again
        #expect(!model.hotkey.isRecording)
        #expect(model.hotkey.shortcut == shortcut)
        #expect(!isFree(shortcut))

        model.hotkey.beginRecording()
        model.hotkey.cancelRecording() // the window closed, or zclack lost focus
        #expect(!model.hotkey.isRecording)
        #expect(!isFree(shortcut))
    }

    @Test func noRecordingWhileDictating() async {
        let model = makeModel()
        await startAndHear(model)
        model.hotkey.beginRecording()
        #expect(!model.hotkey.isRecording)
        await model.stopDictation()
        model.hotkey.beginRecording()
        #expect(model.hotkey.isRecording)
        model.hotkey.cancelRecording()
    }

    @Test func aSystemShortcutClashIsCheckedForTheNewShortcut() {
        let taken = Self.rare(kVK_F20)
        let model = makeModel(systemConflict: { $0 == taken || $0 == .defaultDictation })
        model.hotkey.changeShortcut(taken)
        #expect(model.hotkey.warning?.contains("⌃⌥⇧⌘F20") == true)
        #expect(model.hotkey.warning?.contains("Keyboard Shortcuts") == true)
        model.hotkey.changeShortcut(Self.rare(kVK_F13))
        #expect(model.hotkey.warning == nil)
        model.hotkey.resetShortcut()
        #expect(model.hotkey.warning?.contains("Input Sources") == true)
    }

    @Test func speechModeDefaultsToParakeetAndPersists() {
        let model = makeModel()
        #expect(model.options.speechMode == .parakeet)
        model.options.speechMode = .appleOnly
        #expect(makeModel().options.speechMode == .appleOnly)
    }

    @Test func appleOnlyDictatesWithoutPass2() async {
        var refining: [Bool] = []
        let model = makeModel(makeRecognizer: { _, refine in
            refining.append(refine)
            return ScriptedRecognizer(refines: refine)
        })
        await startAndHear(model)
        await model.stopDictation()
        model.options.speechMode = .appleOnly
        await startAndHear(model)
        #expect(model.accuracyNote == nil)
        await model.stopDictation()
        #expect(refining == [true, false])
    }

    @Test func commandWithThePasteKeyIsRefused() {
        let model = makeModel()
        let paste = Shortcut(keyCode: UInt32(PasteKey.current()), modifiers: UInt32(cmdKey))
        #expect(!model.hotkey.changeShortcut(paste))
        #expect(model.hotkey.shortcutMessage == Shortcut.Problem.pasteKey.message)
        #expect(model.hotkey.shortcut == .defaultDictation)
    }

    @Test func startingADictationEndsRecording() async {
        let shortcut = Shortcut(keyCode: UInt32(kVK_F15), modifiers: UInt32(cmdKey | controlKey | optionKey))
        let model = makeModel()
        model.hotkey.changeShortcut(shortcut)
        model.hotkey.activate()
        defer { model.hotkey.deactivate() }
        model.hotkey.beginRecording()
        #expect(isFree(shortcut))
        model.toggleFromMenu() // the menu's Start Dictation
        #expect(!model.hotkey.isRecording)
        #expect(!isFree(shortcut)) // the hotkey works again, so it can stop this dictation
        #expect(model.panel.state == .listening)
        await model.stopDictation()
    }

    @Test func noShortcutChangeWhileDictating() async {
        let model = makeModel()
        await startAndHear(model)
        #expect(!model.hotkey.changeShortcut(Self.rare(kVK_F20)))
        #expect(model.hotkey.shortcut == .defaultDictation)
        #expect(model.hotkey.shortcutMessage != nil)
        await model.stopDictation()
        #expect(model.hotkey.changeShortcut(Self.rare(kVK_F20)))
    }

    @Test func appleOnlyDoesNotLoadAppleIntelligence() {
        var prewarms = 0
        let hub = EngineHub(modelRoot: FileManager.default.temporaryDirectory,
                            aiAvailability: { .available }, prewarmAI: { prewarms += 1 })
        let model = makeModel(engines: hub)
        model.options.aiCleanup = false
        model.options.speechMode = .appleOnly
        model.options.aiCleanup = true // the toggle
        model.options.checkAICleanup() // launch
        #expect(hub.aiCleanup == .available)
        #expect(prewarms == 0)
        model.options.speechMode = .parakeet // AI cleanup is on: load it now
        #expect(prewarms == 1)
        model.options.aiCleanup = false
        model.options.speechMode = .appleOnly
        model.options.speechMode = .parakeet // AI cleanup is off: nothing to load
        #expect(prewarms == 1)
    }

    @Test func refusedChangeSaysWhenNoHotkeyIsActiveAndRetriesLater() throws {
        let modifiers = UInt32(cmdKey | controlKey | optionKey) // no ⇧: apart from the other tests' keys
        let held = Shortcut(keyCode: UInt32(kVK_F13), modifiers: modifiers)
        let alsoHeld = Shortcut(keyCode: UInt32(kVK_F14), modifiers: modifiers)
        let other = HotkeyCenter()
        defer { other.invalidate() }
        try other.register(held)
        let another = HotkeyCenter()
        defer { another.invalidate() }
        try another.register(alsoHeld)
        let model = makeModel()
        model.hotkey.changeShortcut(held)
        model.hotkey.activate() // another app holds it at launch
        defer { model.hotkey.deactivate() }
        #expect(model.hotkey.error != nil)
        #expect(!model.hotkey.changeShortcut(alsoHeld))
        #expect(model.hotkey.shortcutMessage?.contains("Still using") == false)
        #expect(model.hotkey.shortcutMessage?.contains("No hotkey is active") == true)

        other.invalidate() // the other app let go
        model.hotkey.retryIfNeeded() // zclack became active
        #expect(model.hotkey.error == nil)
        #expect(!isFree(held))
    }
}

extension AppModelTests {
    @Test func aHotkeyThatTakesACharacterFromTypingSaysSoButIsNoProblem() {
        let optionE = HotkeyCenter.Shortcut(keyCode: UInt32(kVK_ANSI_E), modifiers: UInt32(optionKey))
        let model = makeModel(takenCharacter: { $0 == optionE ? "´" : nil })
        #expect(model.hotkey.note == nil)
        let problem = model.menuStatus.problem
        #expect(model.hotkey.changeShortcut(optionE))
        #expect(model.hotkey.note?.contains("normally types ´") == true)
        #expect(model.hotkey.warning == nil)
        #expect(model.menuStatus.problem == problem)
        model.hotkey.resetShortcut()
        #expect(model.hotkey.note == nil)
    }

    @Test func aLayoutChangeThatMakesTheHotkeyReservedWarns() {
        let dvorak = HotkeyCenter.Shortcut.ReservedKeys(paste: UInt32(kVK_ANSI_Period), standard: [])
        /// The current layout's reserved keys, switched by the test.
        @MainActor final class Layout { var keys = HotkeyCenter.Shortcut.ReservedKeys.us }
        let layout = Layout()
        let model = makeModel(reservedKeys: { layout.keys })
        let commandPeriod = HotkeyCenter.Shortcut(keyCode: UInt32(kVK_ANSI_Period), modifiers: UInt32(cmdKey))
        #expect(model.hotkey.changeShortcut(commandPeriod)) // ⌘. on a US layout
        #expect(model.hotkey.warning == nil)

        layout.keys = dvorak // that key now types "v": the hotkey is ⌘V
        model.hotkey.inputSourceChanged()
        #expect(model.hotkey.shortcut == commandPeriod) // never changed behind the user's back
        #expect(model.hotkey.warning?.contains("pick another in Settings") == true)

        layout.keys = .us
        model.hotkey.inputSourceChanged()
        #expect(model.hotkey.warning == nil)
    }
}

/// Opt-in history (ADR-015): what the model saves, and when.
extension AppModelTests {
    private func dictate(_ model: AppModel, chunks: Int = 0) async {
        await startAndHear(model)
        for _ in 0..<chunks { capture.send() }
        await model.stopDictation()
    }

    @Test func historyIsOffByDefaultAndNothingIsSaved() async {
        let model = makeModel()
        #expect(!model.history.isEnabled)
        #expect(!model.showsHistory)
        await dictate(model, chunks: 2)
        #expect(model.history.items.isEmpty)
        #expect(model.session.lastResult?.audio == nil)
        #expect(!FileManager.default.fileExists(atPath: historyFolder.path))
    }

    @Test func aDictationIsSavedWhenHistoryIsOn() async throws {
        let model = makeModel()
        model.history.setEnabled(true)
        #expect(model.showsHistory)
        await dictate(model, chunks: 1)
        let item = try #require(model.history.items.first)
        #expect(model.history.items.count == 1)
        #expect(item.text == "Hello world")
        #expect(item.outcome == .pasted)
        #expect(!item.refined)
        #expect(!item.aiCleanup)
        #expect(!item.hasAudio)
        #expect(model.session.lastResult?.audio == nil) // audio is not even kept in memory
    }

    @Test func refinementAndAICleanupAreNoted() async throws {
        let hub = EngineHub(modelRoot: FileManager.default.temporaryDirectory,
                            aiAvailability: { .available }, prewarmAI: {})
        hub.checkAICleanup(prewarm: false)
        let model = makeModel(engines: hub, recognizer: ScriptedRecognizer(refines: true))
        model.history.setEnabled(true)
        await dictate(model)
        let item = try #require(model.history.items.first)
        #expect(item.refined)
        #expect(item.aiCleanup)
    }

    @Test func audioIsSavedOnlyWithBothSwitchesOn() async throws {
        let model = makeModel()
        model.history.setEnabled(true)
        model.history.setSavesAudio(true)
        await dictate(model, chunks: 2)
        let item = try #require(model.history.items.first)
        #expect(item.hasAudio)
        let url = try #require(model.history.audioURL(for: item))
        #expect(try AudioFileLoader.loadPipelineSamples(url: url).count == 3200)
        #expect(capture.prepareCount == 0) // no extra capture or preparing for history
    }

    @Test func copiedTextIsSavedAsCopied() async throws {
        let model = makeModel(inserter: FakeInserter(outcome: .copiedOnly), accessibility: false)
        model.history.setEnabled(true)
        await dictate(model)
        #expect(model.history.items.map(\.outcome) == [.copied])
    }

    @Test func textBlockedByAPasswordFieldIsNeverSaved() async {
        let model = makeModel(inserter: FakeInserter(outcome: .blockedBySecureInput))
        model.history.setEnabled(true)
        model.history.setSavesAudio(true)
        await dictate(model, chunks: 1)
        #expect(model.history.items.isEmpty)
    }

    @Test func textKeptAfterAnEngineFailureIsSavedAsKept() async {
        let model = makeModel(recognizer: ScriptedRecognizer(failsAfterEvents: true))
        model.history.setEnabled(true)
        model.startDictation()
        #expect(await eventually { model.session.phase == .idle })
        #expect(model.history.items.map(\.outcome) == [.kept])
        #expect(model.history.items.first?.text == "Hello world")
    }

    /// Recognition can fail while a password is being spoken: treat the text like one.
    @Test func textKeptAfterAFailureInAPasswordFieldIsNotSavedOrOffered() async {
        let inserter = FakeInserter(outcome: .pasted)
        inserter.isSecureInputActive = true
        var copied: [String] = []
        let model = makeModel(
            recognizer: ScriptedRecognizer(failsAfterEvents: true), inserter: inserter, copy: { copied.append($0) })
        model.history.setEnabled(true)
        model.startDictation()
        #expect(await eventually { model.session.phase == .idle })
        #expect(model.history.items.isEmpty)
        #expect(!model.canCopyLastDictation)
        model.copyLastDictation()
        #expect(copied.isEmpty)
        #expect(model.panel.state == .kept(
            "Speech recognition stopped unexpectedly. Try again. Not pasted: a password field is active."))
        #expect(model.panel.hasUnpastedText) // the panel still offers it, until it is dismissed
        model.panel.copyText()
        #expect(copied == ["Hello world"])
        #expect(inserter.texts.isEmpty)
    }

    @Test func aDictationWithoutTextIsNotSaved() async {
        let model = makeModel(recognizer: ScriptedRecognizer(events: []))
        model.history.setEnabled(true)
        model.startDictation()
        await model.stopDictation()
        #expect(model.history.items.isEmpty)
    }

    @Test func turningHistoryOffAndDeletingClearsEverything() async {
        let model = makeModel()
        model.history.setEnabled(true)
        model.history.setSavesAudio(true)
        await dictate(model, chunks: 1)
        #expect(model.history.hasEntries)
        model.history.setEnabled(false, deletingExisting: true)
        #expect(model.history.items.isEmpty)
        #expect(!model.showsHistory)
        #expect(!FileManager.default.fileExists(atPath: historyFolder.path))
        await dictate(model, chunks: 1)
        #expect(model.history.items.isEmpty)
        #expect(model.session.lastResult?.audio == nil)
        #expect(!FileManager.default.fileExists(atPath: historyFolder.path))
    }

    @Test func historyKeptAfterTurningOffStillShowsInTheMenu() async {
        let model = makeModel()
        model.history.setEnabled(true)
        await dictate(model)
        model.history.setEnabled(false)
        #expect(model.showsHistory)
        let relaunched = makeModel()
        relaunched.history.load() // launch
        #expect(relaunched.showsHistory)
    }

    @Test func anUnreadableHistoryFolderStillShowsInTheMenuSoItCanBeDeleted() throws {
        try FileManager.default.createDirectory(
            at: historyFolder.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("damaged".utf8).write(to: historyFolder)
        let model = makeModel()
        model.history.load() // launch
        #expect(model.history.lastError != nil)
        #expect(model.showsHistory)
        model.history.deleteAll()
        #expect(!model.showsHistory)
    }

    @Test func deletingTheLastEntryRemovesHistoryFromTheMenuOnceHistoryIsOff() async throws {
        let model = makeModel()
        model.history.setEnabled(true)
        await dictate(model)
        model.history.setEnabled(false) // Keep
        #expect(model.showsHistory)
        model.history.delete(try #require(model.history.items.first).id)
        #expect(!model.showsHistory)
        #expect(!FileManager.default.fileExists(atPath: historyFolder.path))
    }
    // MARK: Menu

    @Test func copyLastDictationIsOfferedOnlyForTextThatMayBeCopied() async {
        var copied: [String] = []
        let model = makeModel(copy: { copied.append($0) })
        #expect(!model.canCopyLastDictation)
        model.copyLastDictation()
        await startAndHear(model)
        #expect(!model.canCopyLastDictation) // not while dictating
        model.copyLastDictation()
        #expect(copied.isEmpty)
        await model.stopDictation()
        #expect(model.canCopyLastDictation)
        model.copyLastDictation()
        #expect(copied == [model.session.snapshot.text])

        let blocked = makeModel(inserter: FakeInserter(outcome: .blockedBySecureInput), copy: { copied.append($0) })
        await startAndHear(blocked)
        await blocked.stopDictation()
        #expect(!blocked.canCopyLastDictation) // it may be a password
        blocked.copyLastDictation()
        #expect(copied.count == 1)
    }

    @Test func aFailedStartDoesNotTakeAwayTheLastDictation() async {
        var copied: [String] = []
        let model = makeModel(copy: { copied.append($0) })
        await startAndHear(model)
        await model.stopDictation()
        let text = model.session.snapshot.text
        capture.failStarts()
        model.startDictation()
        #expect(model.canCopyLastDictation)
        model.copyLastDictation()
        #expect(copied == [text])
    }

    @Test func aFailedStartDoesNotOfferBlockedText() async {
        let model = makeModel(inserter: FakeInserter(outcome: .blockedBySecureInput))
        await startAndHear(model)
        await model.stopDictation()
        capture.failStarts()
        model.startDictation()
        #expect(!model.canCopyLastDictation)
    }

    @Test func aNewDictationReplacesTheLastOne() async {
        let model = makeModel()
        await startAndHear(model)
        await model.stopDictation()
        await startAndHear(model)
        #expect(!model.canCopyLastDictation)
        await model.stopDictation()
        #expect(model.canCopyLastDictation)
    }

    @Test func textKeptAfterAnEngineFailureCanBeCopiedFromTheMenu() async {
        var copied: [String] = []
        let model = makeModel(recognizer: ScriptedRecognizer(failsAfterEvents: true), copy: { copied.append($0) })
        model.startDictation()
        #expect(await eventually { model.session.phase == .idle })
        model.copyLastDictation()
        #expect(copied == ["Hello world"])
    }

    @Test func theMenuNamesTheHotkeyProblem() {
        /// A model that has read its permissions, as at launch.
        func read(_ model: AppModel) -> AppModel {
            model.permissions.refresh()
            return model
        }
        #expect(read(makeModel()).menuStatus.problem == nil)
        let shared = read(makeModel(systemConflict: { _ in true }))
        shared.hotkey.inputSourceChanged()
        #expect(shared.menuStatus.problem == .hotkeyConflict)
        var keys = HotkeyCenter.Shortcut.ReservedKeys.us
        let reserved = read(makeModel(reservedKeys: { keys }))
        let commandPeriod = HotkeyCenter.Shortcut(keyCode: UInt32(kVK_ANSI_Period), modifiers: UInt32(cmdKey))
        #expect(reserved.hotkey.changeShortcut(commandPeriod))
        keys = .init(paste: UInt32(kVK_ANSI_Period), standard: []) // that key now types "v"
        reserved.hotkey.inputSourceChanged()
        #expect(reserved.menuStatus.problem == .chooseHotkey)
        store.removeObject(forKey: "hotkeyKeyCode")
        store.removeObject(forKey: "hotkeyModifiers")
        #expect(read(makeModel(microphone: .denied)).menuStatus.problem == .setup)
        #expect(read(makeModel(accessibility: false)).menuStatus.problem == nil)
    }

    @Test func aMissingPastePermissionAloneOpensSetupAtThatStep() async {
        let hub = EngineHub(speechEngine: ScriptedSpeechModel(.installed),
                            aiAvailability: { .unavailable("Not in tests.") }, prewarmAI: {})
        await hub.prepareSpeechModel()
        let model = makeModel(engines: hub, accessibility: false)
        model.setup.show() // Settings' Allow… and Run Setup Again…
        #expect(model.setup.flow.step == .paste)

        let granted = makeModel(engines: hub)
        setupWindow.close()
        granted.setup.show()
        #expect(granted.setup.flow.step == .tryIt)
    }

    // MARK: Stored settings

    /// Settings moved between tabs; what is stored must not change.
    @Test func settingsKeepTheirPreferenceKeysAndValues() {
        store.set("toggle", forKey: "hotkeyMode")
        store.set(false, forKey: "cleanupRules")
        store.set(false, forKey: "aiCleanup")
        store.set("appleOnly", forKey: "speechMode")
        let model = makeModel()
        #expect(model.hotkey.mode == .toggle)
        #expect(!model.options.cleanupRules)
        #expect(!model.options.aiCleanup)
        #expect(model.options.speechMode == .appleOnly)
        model.hotkey.mode = .holdToTalk
        model.options.cleanupRules = true
        model.options.aiCleanup = true
        model.options.speechMode = .parakeet
        #expect(store.string(forKey: "hotkeyMode") == "holdToTalk")
        #expect(store.object(forKey: "cleanupRules") as? Bool == true)
        #expect(store.object(forKey: "aiCleanup") as? Bool == true)
        #expect(store.string(forKey: "speechMode") == "parakeet")
    }

}
