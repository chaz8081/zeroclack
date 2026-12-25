import Carbon.HIToolbox
import Foundation
import Synchronization
import Testing
import ZclackAudio
import ZclackCore
@testable import Zclack

/// Covers the panel state machine with fakes: no microphone, paste, hotkey or panel window.
@MainActor
@Suite final class AppModelTests {
    private let suiteName = "dev.zclack.tests.\(UUID().uuidString)"
    lazy var store = UserDefaults(suiteName: suiteName)!
    let panel = FakePanel()
    let capture = FakeCapture()
    let setupWindow = FakeSetupWindow()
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

    func makeModel(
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
        makeAICleaner: @escaping @MainActor () -> any TextCleaner = { EchoCleaner() },
        log: ErrorLog = .shared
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
            system: system,
            log: log
        )
    }

    /// Starts a dictation and waits until the recognizer's text arrived.
    func startAndHear(_ model: AppModel) async {
        model.startDictation()
        #expect(model.panel.state == .listening)
        #expect(await eventually { !model.session.snapshot.isEmpty })
    }
    /// The report of a paste nobody took says nothing about the old clipboard, so it is still to tell.
    @Test func aClosedClipboardIsStillMentionedAfterAPasteNobodyTook() async {
        let inserter = FakeInserter(outcome: .notTaken(nil))
        inserter.clipboardLoss = ClipboardLoss(reason: .notAllowed, isPartial: false)
        let model = makeModel(inserter: inserter)
        model.startDictation()
        while model.session.snapshot.isEmpty { try? await Task.sleep(for: .milliseconds(5)) }
        await model.stopDictation()
        inserter.onLateRead?()
        #expect("\(model.panel.state)".contains("read the clipboard"))
    }

    @Test func launchWorkIsSkippedWhileHostingTests() {
        // AppDelegate calls launch() (hotkey registration, setup window) only when this is false.
        #expect(AppModel.isHostingTests)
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

    @Test func releaseToCopyWhileHeldWithoutThePastePermission() async {
        let model = makeModel(accessibility: false)
        model.permissions.refresh() // launch() does this in the app
        model.hotkey.pressed()
        #expect(model.stopHint == "Release to copy")
        model.hotkey.released()
        #expect(await eventually { model.session.phase == .idle })
    }

    @Test func panelHintNamesTheNewShortcut() {
        let model = makeModel()
        model.hotkey.mode = .toggle
        model.hotkey.changeShortcut(Self.rare(kVK_F20))
        #expect(model.stopHint == "⌃⌥⇧⌘F20 to finish")
    }
}

/// Opt-in history (ADR-015): what the model saves, and when.
extension AppModelTests {
    private func dictate(_ model: AppModel, chunks: Int = 0) async {
        await startAndHear(model)
        for _ in 0..<chunks { capture.send() }
        await model.stopDictation()
    }

    // MARK: The early look at the clipboard (ADR-027)

    /// Whatever runs before the microphone is on costs the first word (ADR-012).
    @Test func theClipboardIsLookedAtOnlyOnceTheMicrophoneIsOn() async {
        let inserter = FakeInserter(outcome: .pasted)
        let model = makeModel(inserter: inserter)
        var phase: DictationSession.Phase?
        inserter.onPrepare = { phase = model.session.phase }
        model.startDictation()
        #expect(phase == .listening)
        await model.stopDictation()
        capture.failStarts()
        model.startDictation()
        #expect(inserter.prepares == 1) // no dictation, no look
    }

    /// However a dictation ends, zclack holds on to nothing from the clipboard.
    @Test func everyEndForgetsTheClipboard() async {
        // Pasted, and nothing heard.
        for events in [[Self.final("hello world")], []] {
            let inserter = FakeInserter(outcome: .pasted)
            let model = makeModel(inserter: inserter, makeRecognizer: { _, _ in ScriptedRecognizer(events: events) })
            model.startDictation()
            #expect(inserter.isPrepared)
            await model.stopDictation()
            #expect(!inserter.isPrepared, "\(events.count) events")
        }
        // Recognition failed, and the microphone went away.
        let failed = FakeInserter(outcome: .pasted)
        let failing = makeModel(inserter: failed, makeRecognizer: { _, _ in ScriptedRecognizer(failsAfterEvents: true) })
        failing.startDictation()
        #expect(failed.isPrepared)
        #expect(await eventually { failing.session.phase == .idle })
        #expect(!failed.isPrepared)
        let interrupted = FakeInserter(outcome: .pasted)
        let model = makeModel(inserter: interrupted)
        await startAndHear(model)
        #expect(interrupted.isPrepared)
        capture.interrupt(.inputLost)
        #expect(await eventually { model.session.phase == .idle && !interrupted.isPrepared })
        // Microphone access was turned off.
        let refused = FakeInserter(outcome: .pasted)
        let microphone = Mutex(Permissions.Microphone.granted)
        let withoutAccess = makeModel(
            inserter: refused,
            permissions: Permissions(probe: { .init(microphone: microphone.withLock { $0 }, accessibility: true) }))
        withoutAccess.permissions.refresh()
        microphone.withLock { $0 = .denied }
        withoutAccess.startDictation()
        #expect(refused.prepares == 1)
        #expect(await eventually { withoutAccess.session.phase == .idle && !refused.isPrepared })
    }

    @Test(arguments: [InsertionOutcome.appNotAllowed(PasteTarget(name: "TextEdit", bundleIdentifier: "com.apple.TextEdit")),
                      .notTaken(nil)])
    func textThatWaitsOnTheClipboardIsCopiedForHistoryAndTheMenu(outcome: InsertionOutcome) async throws {
        var copied: [String] = []
        let model = makeModel(inserter: FakeInserter(outcome: outcome), copy: { copied.append($0) })
        model.history.setEnabled(true)
        await startAndHear(model)
        await model.stopDictation()
        #expect(try #require(model.history.items.first).outcome == .copied)
        #expect(model.canCopyLastDictation)
        model.copyLastDictation()
        #expect(copied == ["Hello world"])
    }

    @Test func textThatLeftTheClipboardIsNotCopiedForHistory() async throws {
        let inserter = FakeInserter(outcome: .notTaken(nil))
        inserter.textLeftClipboard = true
        let model = makeModel(inserter: inserter)
        model.history.setEnabled(true)
        await startAndHear(model)
        await model.stopDictation()
        #expect(try #require(model.history.items.first).outcome == .kept)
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
}
