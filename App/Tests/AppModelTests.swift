import AppleIntelligenceEngine
import Foundation
import Synchronization
import Testing
import ZclackCore
@testable import Zclack

private struct EngineFailure: Error {}

/// The microphone, scripted: `stop()` finishes the stream, like the real one.
private final class FakeCapture: AudioCapture, Sendable {
    private let continuation = Mutex<AsyncStream<AudioChunk>.Continuation?>(nil)
    private let reason = Mutex<CaptureInterruption?>(nil)
    private let prepares = Mutex(0)
    private let unprepares = Mutex(0)

    var prepareCount: Int { prepares.withLock { $0 } }
    var unprepareCount: Int { unprepares.withLock { $0 } }
    var interruption: CaptureInterruption? { reason.withLock { $0 } }

    func start() throws -> AsyncStream<AudioChunk> {
        let (stream, continuation) = AsyncStream<AudioChunk>.makeStream()
        self.continuation.withLock { $0 = continuation }
        reason.withLock { $0 = nil }
        return stream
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

    deinit {
        UserDefaults().removePersistentDomain(forName: suiteName)
    }

    private func makeModel(
        engines: EngineHub? = nil,
        recognizer: ScriptedRecognizer = ScriptedRecognizer(),
        inserter: FakeInserter = FakeInserter(outcome: .pasted),
        microphone: Permissions.Microphone = .granted,
        accessibility: Bool = true,
        stopDeadline: Duration = .milliseconds(1500)
    ) -> AppModel {
        let status = Permissions.Status(microphone: microphone, accessibility: accessibility)
        let panel = panel
        return AppModel(
            defaults: store,
            // Never the real Apple Intelligence: dictation start re-reads its availability.
            engines: engines ?? EngineHub(aiAvailability: { .unavailable("Not in tests.") }, prewarmAI: {}),
            permissions: Permissions(probe: { status }),
            capture: capture,
            inserter: inserter,
            stopDeadline: stopDeadline,
            makeRecognizer: { _ in recognizer },
            makePanel: { _ in panel },
            makeAICleaner: { EchoCleaner() }
        )
    }

    /// Starts a dictation and waits until the recognizer's text arrived.
    private func startAndHear(_ model: AppModel) async {
        model.startDictation()
        #expect(model.panelState == .listening)
        #expect(await eventually { !model.session.snapshot.isEmpty })
    }

    @Test func hotkeyModeDefaultsToHoldToTalkAndPersists() {
        let model = makeModel()
        #expect(model.hotkeyMode == .holdToTalk)
        model.hotkeyMode = .toggle
        #expect(makeModel().hotkeyMode == .toggle)
    }

    @Test func cleanupSettingsDefaultOnAndPersist() {
        let model = makeModel()
        #expect(model.cleanupRules)
        #expect(model.aiCleanup)
        model.cleanupRules = false
        model.aiCleanup = false
        let reloaded = makeModel()
        #expect(!reloaded.cleanupRules)
        #expect(!reloaded.aiCleanup)
    }

    @Test func cleanupPipelineFollowsSettingsAndAvailability() {
        let hub = EngineHub(modelRoot: FileManager.default.temporaryDirectory, aiAvailability: { .available })
        hub.checkAICleanup(prewarm: false)
        let model = makeModel(engines: hub)
        #expect(model.makeCleanup(refines: true)?.rules == true)
        #expect(model.makeCleanup(refines: true)?.model != nil)
        model.aiCleanup = false
        #expect(model.makeCleanup(refines: true)?.model == nil)
        model.cleanupRules = false
        #expect(model.makeCleanup(refines: true) == nil)
    }

    @Test func unavailableAppleIntelligenceMeansRulesOnly() {
        let hub = EngineHub(modelRoot: FileManager.default.temporaryDirectory, aiAvailability: { .unavailable("off") })
        hub.checkAICleanup(prewarm: false)
        let model = makeModel(engines: hub)
        #expect(model.makeCleanup(refines: true)?.model == nil)
        #expect(model.makeCleanup(refines: true)?.rules == true)
    }

    @Test func appleIntelligenceLoadsOnlyWhenAICleanupIsOn() async {
        var prewarms = 0
        let hub = EngineHub(modelRoot: FileManager.default.temporaryDirectory,
                            aiAvailability: { .available }, prewarmAI: { prewarms += 1 })
        let model = makeModel(engines: hub, recognizer: ScriptedRecognizer(refines: true))
        model.aiCleanup = false
        model.checkAICleanup() // launch and Check Again
        #expect(hub.aiCleanup == .available)
        #expect(prewarms == 0)
        await startAndHear(model)
        await model.stopDictation()
        #expect(prewarms == 0)

        model.aiCleanup = true // the menu toggle
        #expect(prewarms == 1)
        model.aiCleanup = true // unchanged: no reload
        #expect(prewarms == 1)
        model.checkAICleanup()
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
        let model = AppModel(
            defaults: store,
            engines: hub,
            permissions: Permissions(probe: { Permissions.Status(microphone: .granted, accessibility: true) }),
            capture: FakeCapture(),
            inserter: FakeInserter(outcome: .pasted),
            stopDeadline: .milliseconds(1500),
            makeRecognizer: { _ in ScriptedRecognizer(refines: false) },
            makePanel: { [panel] _ in panel },
            makeAICleaner: { cleanersMade += 1; return EchoCleaner() }
        )
        #expect(model.aiCleanup)
        #expect(model.makeCleanup(refines: false)?.model == nil)
        #expect(model.makeCleanup(refines: false)?.rules == true)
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
        model.aiCleanup = false
        model.aiCleanup = true
        model.checkAICleanup()
        #expect(prewarms == 0)
    }

    @Test func appleIntelligenceBecomingReadyIsPickedUpWithoutRestart() {
        let availability = AvailabilitySwitch()
        let hub = EngineHub(modelRoot: FileManager.default.temporaryDirectory,
                            aiAvailability: { availability.read() }, prewarmAI: {})
        hub.checkAICleanup(prewarm: false) // at launch
        let model = makeModel(engines: hub)
        #expect(model.makeCleanup(refines: true)?.model == nil)
        availability.isAvailable = true
        #expect(model.makeCleanup(refines: true)?.model != nil)
        #expect(hub.aiCleanup == .available)
    }

    @Test func cleanupOffInsertsTheRawText() async {
        let inserter = FakeInserter(outcome: .pasted)
        let model = makeModel(inserter: inserter)
        model.cleanupRules = false
        model.aiCleanup = false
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
            return model.needsSetup
        }
        #expect(!needsSetup(.granted, accessibility: false))
        #expect(needsSetup(.denied, accessibility: true))
        #expect(needsSetup(.notDetermined, accessibility: true))
    }

    @Test func panelStopButtonStopsTheSession() async {
        let inserter = FakeInserter(outcome: .pasted)
        let model = makeModel(inserter: inserter)
        await startAndHear(model)
        model.stopFromPanel()
        #expect(await eventually { model.session.phase == .idle && model.panelState == .hidden })
        #expect(inserter.texts == ["Hello world"])
    }

    @Test func panelStopDoesNothingWhenNotDictating() async {
        let inserter = FakeInserter(outcome: .pasted)
        let model = makeModel(inserter: inserter)
        model.stopFromPanel()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(model.session.phase == .idle)
        #expect(model.panelState == .hidden)
        #expect(inserter.texts.isEmpty)
    }

    @Test func stopHintNamesTheHotkeyGesture() async {
        let model = makeModel()
        model.hotkeyMode = .toggle
        #expect(model.stopHint == "or press \(model.shortcut.display)")
        model.hotkeyMode = .holdToTalk
        model.hotkeyPressed() // starts dictating; the keys are held
        #expect(model.stopHint == "or release \(model.shortcut.display)")
        model.hotkeyReleased()
        #expect(await eventually { model.session.phase == .idle })
        // Started from the menu in hold mode: pressing (and releasing) the hotkey stops.
        #expect(model.stopHint == "or press \(model.shortcut.display)")
    }

    @Test func panelSaysWhetherParakeetRefinesThisDictation() async {
        let refined = makeModel(recognizer: ScriptedRecognizer(refines: true))
        await startAndHear(refined)
        #expect(refined.session.isRefining)
        #expect(refined.refinementNote == "refined by Parakeet")
        await refined.stopDictation()

        let loading = makeModel(recognizer: ScriptedRecognizer(refines: false))
        await startAndHear(loading)
        #expect(!loading.session.isRefining)
        #expect(loading.refinementNote == "Apple only (Parakeet loading)")
        await loading.stopDictation()

        let missing = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let engines = EngineHub(modelRoot: missing)
        await engines.prepareRefinement()
        let unavailable = makeModel(engines: engines, recognizer: ScriptedRecognizer(refines: false))
        await startAndHear(unavailable)
        #expect(unavailable.refinementNote == "Apple only (Parakeet unavailable)")
        await unavailable.stopDictation()
    }

    @Test func pastedTextHidesThePanel() async {
        let inserter = FakeInserter(outcome: .pasted)
        let model = makeModel(inserter: inserter)
        await startAndHear(model)
        await model.stopDictation()
        #expect(inserter.texts == ["Hello world"])
        #expect(model.panelState == .hidden)
        #expect(panel.hides == 1)
    }

    @Test func secureInputKeepsTheTextWithoutAutoHide() async {
        let model = makeModel(inserter: FakeInserter(outcome: .blockedBySecureInput))
        await startAndHear(model)
        await model.stopDictation()
        guard case .kept = model.panelState else {
            Issue.record("expected .kept, got \(model.panelState)")
            return
        }
        #expect(!model.hasPendingAutoHide)
        #expect(panel.shows.last == true) // interactive: Copy and Dismiss
        #expect(model.session.lastResult?.text == "Hello world")
    }

    @Test func copiedOnlyHidesByItselfAndExplainsWhy() async {
        let withoutAccessibility = makeModel(inserter: FakeInserter(outcome: .copiedOnly), accessibility: false)
        await startAndHear(withoutAccessibility)
        await withoutAccessibility.stopDictation()
        guard case .kept(let message) = withoutAccessibility.panelState else {
            Issue.record("expected .kept, got \(withoutAccessibility.panelState)")
            return
        }
        #expect(message.contains("Accessibility"))
        #expect(withoutAccessibility.hasPendingAutoHide)

        let keysHeld = makeModel(inserter: FakeInserter(outcome: .copiedOnly), accessibility: true)
        await startAndHear(keysHeld)
        await keysHeld.stopDictation()
        #expect(keysHeld.panelState == .kept("Copied. Release the hotkey keys sooner to paste automatically. Press ⌘V to paste."))
    }

    @Test func pipelineFailureWithTextKeepsIt() async {
        let model = makeModel(recognizer: ScriptedRecognizer(failsAfterEvents: true))
        model.startDictation()
        #expect(await eventually { model.session.phase == .idle })
        guard case .kept(let message) = model.panelState else {
            Issue.record("expected .kept, got \(model.panelState)")
            return
        }
        #expect(message.hasSuffix("The text was not inserted."))
        #expect(!model.hasPendingAutoHide)
        #expect(model.session.lastResult?.text == "Hello world") // the final rules pass runs on an unexpected end too
    }

    @Test func pipelineFailureWithoutTextShowsANotice() async {
        let model = makeModel(recognizer: ScriptedRecognizer(events: [], failsAfterEvents: true))
        model.startDictation()
        #expect(await eventually { model.session.phase == .idle })
        guard case .notice = model.panelState else {
            Issue.record("expected .notice, got \(model.panelState)")
            return
        }
        #expect(model.hasPendingAutoHide)
    }

    @Test func microphoneChangeInsertsTheTextAndSaysWhy() async {
        let inserter = FakeInserter(outcome: .pasted)
        let model = makeModel(inserter: inserter)
        await startAndHear(model)
        capture.interrupt(.inputChanged)
        #expect(await eventually { model.session.phase == .idle && model.panelState != .listening })
        #expect(inserter.texts == ["Hello world"])
        #expect(model.panelState == .notice("The microphone changed; dictation stopped."))
        #expect(model.hasPendingAutoHide)
    }

    @Test func microphoneEndingTheDictationShowsFinishingFirst() async {
        let gate = Gate()
        let model = makeModel(inserter: FakeInserter(outcome: .pasted, gate: gate))
        await startAndHear(model)
        capture.interrupt(.inputChanged)
        #expect(await eventually { model.panelState == .finishing })
        gate.open()
        #expect(await eventually { model.panelState == .notice("The microphone changed; dictation stopped.") })
    }

    @Test func microphoneLossWhileCopyOnlyKeepsTheTextWithTheReason() async {
        let model = makeModel(inserter: FakeInserter(outcome: .copiedOnly), accessibility: true)
        await startAndHear(model)
        capture.interrupt(.inputLost)
        #expect(await eventually { model.session.phase == .idle && model.panelState != .listening })
        // The hotkey may still be held in hold-to-talk mode: no advice to release it sooner.
        #expect(model.panelState == .kept("The microphone was disconnected; dictation stopped. Copied. Press ⌘V to paste."))
    }

    @Test func microphoneLossWithSecureInputKeepsTheText() async {
        let model = makeModel(inserter: FakeInserter(outcome: .blockedBySecureInput))
        await startAndHear(model)
        capture.interrupt(.inputLost)
        #expect(await eventually { model.session.phase == .idle && model.panelState != .listening })
        #expect(model.panelState == .kept(
            "The microphone was disconnected; dictation stopped. Not inserted: a password field is active."))
        #expect(!model.hasPendingAutoHide)
    }

    @Test func microphoneLossWithoutTextShowsTheReason() async {
        let inserter = FakeInserter(outcome: .pasted)
        let model = makeModel(recognizer: ScriptedRecognizer(events: []), inserter: inserter)
        model.startDictation()
        capture.interrupt(.inputLost)
        #expect(await eventually { model.session.phase == .idle && model.panelState != .listening })
        #expect(inserter.texts.isEmpty)
        #expect(model.panelState == .notice("The microphone was disconnected; dictation stopped."))
    }

    @Test func aKnownMicrophoneGrantIsReReadOnlyOnceListening() async {
        final class Probe {
            weak var model: AppModel?
            var microphone = Permissions.Microphone.granted
            var phasesSeen: [DictationSession.Phase?] = []
        }
        let probe = Probe()
        let inserter = FakeInserter(outcome: .pasted)
        let model = AppModel(
            defaults: store,
            engines: EngineHub(aiAvailability: { .unavailable("Not in tests.") }, prewarmAI: {}),
            permissions: Permissions(probe: {
                probe.phasesSeen.append(probe.model?.session.phase)
                return Permissions.Status(microphone: probe.microphone, accessibility: true)
            }),
            capture: capture, inserter: inserter,
            makeRecognizer: { _ in ScriptedRecognizer() }, makePanel: { [panel] _ in panel },
            makeAICleaner: { EchoCleaner() })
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
        #expect(await eventually { model.session.phase == .idle && model.panelState != .listening })
        #expect(inserter.texts == ["Hello world"])
        #expect(model.panelState == .notice("Microphone access is off. Allow zclack in Privacy & Security → Microphone."))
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
        #expect(model.panelState == .notice("Finishing the previous dictation…"))
        #expect(model.hasPendingAutoHide)
        gate.open()
        await stop.value
        #expect(model.panelState == .hidden)
        #expect(model.session.phase == .idle)
    }

    @Test func pressWhileDrainingShowsANotice() async {
        let gate = Gate()
        let model = makeModel(recognizer: ScriptedRecognizer(gate: gate), stopDeadline: .milliseconds(50))
        await startAndHear(model)
        await model.stopDictation()
        #expect(model.session.phase == .draining)
        #expect(model.panelState == .hidden)
        model.hotkeyPressed()
        model.hotkeyReleased()
        #expect(model.panelState == .notice("Finishing the previous dictation…"))
        #expect(model.hasPendingAutoHide)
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
        let kept = model.panelState
        guard case .kept = kept else {
            Issue.record("expected .kept, got \(kept)")
            gate.open()
            return
        }
        model.hotkeyPressed()
        model.hotkeyReleased()
        #expect(model.panelState == kept)
        #expect(!model.hasPendingAutoHide)
        gate.open()
        #expect(await eventually { model.session.phase == .idle })
        #expect(model.panelState == kept)
    }
}
