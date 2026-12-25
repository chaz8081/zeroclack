import AppKit
import Observation
import ZclackAudio
import ZclackCore

/// Runs dictations and connects the parts of the app: the hotkey, the session with its engines
/// and inserter, the panel, setup and history. What only one part needs is in that part.
@MainActor
@Observable
final class AppModel {
    static var isHostingTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
    }

    let engines: EngineHub
    /// Bundled and imported models, and which copy each engine loads (ADR-016).
    let models: ModelLibrary
    let permissions: Permissions
    let session: DictationSession
    /// Opt-in local history (ADR-015): off by default.
    let history: HistoryStore
    /// Opt-in draft of what a crash would lose (ADR-029): off by default.
    let draft: DraftStore
    /// Looks for password fields while a dictation runs, and feeds the draft.
    @ObservationIgnored private var dictationWatch: Task<Void, Never>?
    /// A password field was active at some time during the current or last dictation.
    @ObservationIgnored private var sawPasswordField = false
    /// Open at Login (ADR-018): off until the user switches it on.
    let loginItem: LoginItem
    let hotkey: HotkeyModel
    let panel: PanelModel
    let setup: SetupModel
    let options: DictationOptions
    /// Failures, for macOS's log and the diagnostics (ADR-028).
    @ObservationIgnored let log: ErrorLog
    @ObservationIgnored private let capture: any AudioCapture
    /// The last dictation that ended with words, without its audio, for Copy Last Dictation.
    /// Kept here because `session.lastResult` is replaced when a later dictation starts.
    private var lastDictation: DictationResult?

    /// Builds a dictation's recognizer; the flag is whether Parakeet may refine it.
    @ObservationIgnored private let makeRecognizer: @MainActor (EngineHub, Bool) -> (any DictationRecognizer)?
    @ObservationIgnored private var activeObserver: (any NSObjectProtocol)?
    @ObservationIgnored private let joiner: DictationJoiner
    @ObservationIgnored private let inserter: any TextInserter
    /// The panel has said once that macOS keeps zclack from reading the clipboard.
    @ObservationIgnored private var toldClipboardIsClosed = false
    private let system: SystemCalls
    /// How the current dictation was made, for its history entry.
    @ObservationIgnored private var dictationFlags = (refined: false, aiCleanup: false)

    /// The defaults are the app's production wiring; tests pass fakes.
    init(
        defaults: UserDefaults = .standard,
        engines: EngineHub? = nil,
        models: ModelLibrary? = nil,
        permissions: Permissions? = nil,
        capture: (any AudioCapture)? = nil,
        inserter: (any TextInserter)? = nil,
        joiner: DictationJoiner? = nil,
        stopDeadline: Duration = .milliseconds(1500),
        makeRecognizer: (@MainActor (EngineHub, Bool) -> (any DictationRecognizer)?)? = nil,
        makePanel: (@MainActor (AppModel) -> any DictationPanelPresenting)? = nil,
        makeAICleaner: (@MainActor () -> any TextCleaner)? = nil,
        history: HistoryStore? = nil,
        draft: DraftStore? = nil,
        loginItem: LoginItem? = nil,
        makeSetupWindow: (@MainActor (AppModel) -> any SetupWindowPresenting)? = nil,
        system: SystemCalls = SystemCalls(),
        log: ErrorLog = .shared
    ) {
        self.log = log
        self.loginItem = loginItem ?? LoginItem(log: log)
        self.system = system
        let models = models ?? ModelLibrary(defaults: defaults, log: log)
        self.models = models
        // Never the real history folder while hosting tests.
        self.history = history ?? HistoryStore(
            defaults: defaults,
            folder: Self.isHostingTests
                ? FileManager.default.temporaryDirectory.appending(path: "zclack-history-\(UUID().uuidString)")
                : HistoryStore.defaultFolder,
            log: log)
        // Nor the real draft.
        self.draft = draft ?? DraftStore(
            defaults: defaults,
            folder: Self.isHostingTests
                ? FileManager.default.temporaryDirectory.appending(path: "zclack-draft-\(UUID().uuidString)")
                : DraftStore.defaultFolder)
        self.engines = engines ?? EngineHub(modelRoots: models.activeRoots, log: log)
        self.permissions = permissions ?? Permissions()
        let joiner = joiner ?? DictationJoiner()
        self.joiner = joiner
        options = DictationOptions(
            defaults: defaults, engines: self.engines, joiner: joiner, makeAICleaner: makeAICleaner)
        let capture = capture ?? MicrophoneSource()
        self.capture = capture
        let inserter = inserter ?? PasteInserter(joiner: joiner, log: log)
        self.inserter = inserter
        session = DictationSession(capture: capture, inserter: inserter, stopDeadline: stopDeadline)
        hotkey = HotkeyModel(defaults: defaults, session: session, system: system, log: log)
        panel = PanelModel(session: session, system: system)
        setup = SetupModel(
            defaults: defaults, permissions: self.permissions, engines: self.engines, session: session,
            hotkey: hotkey, panel: panel, system: system)
        self.makeRecognizer = makeRecognizer ?? { $0.makeRecognizer(refining: $1) }
        let makePanel = makePanel ?? { PanelController(model: $0) }
        let makeSetupWindow = makeSetupWindow ?? { SetupWindowController(model: $0) }
        session.onError = { stage, error in
            log.record(error, at: stage == .captureStart ? .microphoneStart : .recognition)
        }
        (capture as? MicrophoneSource)?.onError = { failure, error in
            log.record(error, at: failure == .restart ? .microphoneRestart : .microphoneAudio)
        }
        session.onUnexpectedEnd = { [weak self] result in self?.pipelineEnded(result) }
        session.onMicrophoneEnded = { [weak self] _ in self?.panel.present(.finishing) }
        inserter.onLateRead = { [weak self] in
            guard let self else { return }
            if let text = panel.textWasTaken(clipboardLoss: clipboardLossToTell()) { self.draft.taken(text) }
        }
        models.onRootsChanged = { [weak self] roots in self?.modelRootsChanged(roots) }
        hotkey.onAction = { [weak self] action in self?.perform(action) }
        panel.makeWindow = { [weak self] in self.map { makePanel($0) } }
        panel.onUnpastedTextDiscarded = { [draft = self.draft] in draft.discard() }
        setup.makeWindow = { [weak self] in self.map { makeSetupWindow($0) } }
    }

    /// Launch work: hotkey, permission check, engine warm-up, setup window if needed. Not called
    /// while hosting tests.
    func launch() {
        log.started()
        options.loadsParakeet = true
        hotkey.activate()
        // macOS sends no notification when Accessibility is granted, or when Apple Intelligence
        // is turned on or finishes getting its model ready; re-read both whenever the user comes
        // back to zclack.
        activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.permissions.refresh()
                self?.engines.checkAICleanup(prewarm: false)
                self?.prepareMicrophone() // microphone access may have just been granted
                self?.hotkey.retryIfNeeded() // the app that held it may have let go
                self?.hotkey.inputSourceChanged() // in case a change was missed
                self?.loginItem.refresh() // the user can change it in System Settings
            }
        }
        // The shortcut's name and the reserved ⌘ keys follow the keyboard layout (ADR-014).
        hotkey.followInputSource()
        permissions.refresh()
        prepareMicrophone()
        // Opens the history store only if history is on or entries were kept (for the menu).
        history.load()
        // Built now so the first dictation shows it at once.
        panel.prepareWindow()
        offerDraft()
        options.checkAICleanup()
        setup.openAtLaunch()
        Task {
            await engines.prepareSpeechModel()
            if setup.speechModelNeedsSetup { setup.openIfNeeded() }
        }
        // Parakeet's first load takes up to 20 s; dictation works without it meanwhile. Not
        // loaded at all while Settings says Apple only. An imported model whose files changed
        // since it was checked is re-checked first (ADR-016); usually there is none.
        Task {
            await models.launchChecks()
            if options.speechMode == .parakeet { await engines.prepareRefinement() }
        }
    }

    /// An imported model was chosen, imported, removed or re-checked: load from the new place
    /// (ADR-016). A dictation already running keeps its models.
    func modelRootsChanged(_ roots: EngineHub.ModelRoots) {
        guard engines.useModelRoots(roots), options.loadsParakeet, options.speechMode == .parakeet else { return }
        Task { await engines.prepareRefinement() }
    }

    var isDictating: Bool { session.phase == .listening }

    enum SettingsTab: String { case general, dictation, privacy, about }
    /// The Settings tab in front; a menu item that fixes something chooses it.
    var settingsTab: SettingsTab = .general

    var menuStatus: MenuStatus {
        MenuStatus(phase: session.phase, needsSetup: setup.isNeeded, speechModelReady: engines.canDictate,
                   downloadingSpeechModel: engines.speechModel == .downloading,
                   canPaste: permissions.accessibility, hotkey: hotkey.status)
    }

    /// Not while dictating, and never text a password field blocked: it may be a password. The
    /// panel still offers that one until it is dismissed.
    var canCopyLastDictation: Bool {
        guard session.phase == .idle, let last = lastDictation else { return false }
        return !last.text.isEmpty && last.outcome != .blockedBySecureInput
    }

    func copyLastDictation() {
        guard canCopyLastDictation, let text = lastDictation?.text else { return }
        system.copy(text)
    }

    /// Shown while Parakeet should refine this dictation but can't: it is still loading (about
    /// 20 s after launch) or unavailable. Nothing when it refines, or when Apple only is chosen.
    var accuracyNote: String? {
        session.isRefining || options.speechMode == .appleOnly ? nil : "Basic accuracy"
    }

    /// nil while the panel is hidden.
    var panelContent: PanelContent? {
        PanelContent(state: panel.state, hasText: !panel.snapshot.isEmpty, stopHint: stopHint, accuracyNote: accuracyNote,
                     asksMacOS: panel.askableApp != nil)
    }

    /// The menu offers History… while history is on or a history folder remains (to delete it).
    var showsHistory: Bool { history.isEnabled || history.hasData }

    // MARK: Actions

    func toggleFromMenu() {
        perform(isDictating ? .stop : .start)
    }

    /// The panel's Stop button: the same stop as the hotkey and the menu.
    func stopFromPanel() {
        guard isDictating else { return }
        perform(.stop)
    }

    /// Shown next to the panel's Stop button. In hold-to-talk mode, a dictation started from the
    /// menu also stops when the hotkey is pressed and released.
    var stopHint: String {
        guard hotkey.mode == .holdToTalk, hotkey.isHeld else { return "\(hotkey.shortcutDisplay) to finish" }
        return permissions.accessibility ? "Release to paste" : "Release to copy"
    }

    /// What quitting now would lose, if anything: the app asks first (`AppDelegate`). With the
    /// draft holding it, the alert says it comes back.
    var quitWarning: QuitWarning? {
        // The new copy is already running (`SetupModel.relaunch()`, which waits for both of these).
        guard !setup.isRelaunching else { return nil }
        let unpasted = panel.unpastedText
        if session.phase == .listening || session.phase == .finishing {
            return draft.keeps(dictation: true, unpasted: unpasted) ? .dictatingWithDraft : .dictating
        }
        guard unpasted != nil else { return nil }
        return draft.keeps(dictation: false, unpasted: unpasted) ? .unpastedTextInDraft : .unpastedText
    }

    /// The app has agreed to quit. Before macOS collects what is promised on the clipboard.
    func willQuit() {
        inserter.willQuit()
    }

    // MARK: Draft (ADR-029)

    /// At launch: text left by a crash or a quit goes back into the panel. It is never pasted.
    func offerDraft() {
        guard let record = draft.previous() else { return }
        panel.present(
            PanelReport(state: .kept(DraftText.recovered(record.date)), hideAfter: nil), text: record.text)
    }

    /// Also with the draft off: history leaves out such a dictation too.
    private func beginWatch() {
        sawPasswordField = false
        draft.begin(isSecureInputActive: lookForPasswordField())
        dictationWatch = Task { [weak self, draft, session] in
            await draft.watch(
                isSecureInputActive: { self?.lookForPasswordField() ?? false }, text: { session.snapshot.text })
        }
    }

    private func endWatch(_ outcome: DraftRules.Outcome) {
        dictationWatch?.cancel()
        dictationWatch = nil
        draft.finish(outcome, isSecureInputActive: lookForPasswordField())
    }

    private func lookForPasswordField() -> Bool {
        let isActive = system.isSecureInputActive()
        if isActive { sawPasswordField = true }
        return isActive
    }

    private func perform(_ action: HotkeyGesture.Action) {
        switch action {
        case .start: startDictation()
        case .stop: Task { await stopDictation() }
        }
    }

    /// Readies the microphone engine in the background so a dictation starts quicker, without
    /// turning the microphone on (ADR-012). Only with microphone access; without it, releases
    /// anything prepared before.
    func prepareMicrophone() {
        if permissions.microphone == .granted {
            capture.prepare()
        } else {
            capture.unprepare()
        }
    }

    func startDictation() {
        // This copy is about to quit: words spoken now would be lost.
        guard !setup.isRelaunching else { return }
        // Before the hotkey's own release can be counted.
        let countsAtStart = joiner.currentCounts()
        // Started from the menu while Settings records a shortcut: the hotkey must work again,
        // or it couldn't stop this dictation.
        hotkey.cancelRecording()
        // Audio before the microphone starts is lost, so a grant already known is trusted here
        // and re-read once the microphone is on (each read takes about 16 ms, ADR-012). Not while
        // unpasted text is waiting: a dictation that hears nothing would only get in its way.
        let knownGranted = permissions.microphone == .granted && !panel.hasUnpastedText
        if !knownGranted { permissions.refreshMicrophone() }
        guard permissions.microphone == .granted else {
            if panel.hasUnpastedText { panel.presentStartFailure("Microphone access is off.") }
            setup.show()
            return
        }
        guard let recognizer = makeRecognizer(engines, options.speechMode == .parakeet) else {
            switch engines.speechModel {
            case .unknown, .checking, .preparing:
                panel.presentStartFailure("Still loading. Try again in a few seconds.")
            default:
                panel.presentStartFailure("Finish setup to start dictating.")
                setup.show()
            }
            return
        }
        let cleanup = options.makeCleanup(refines: recognizer.refines)
        // History audio is a copy of what the recognizer hears; asked for only when it will be saved.
        let keepAudio = history.isEnabled && history.savesAudio
        guard session.start(with: recognizer, cleanup: cleanup, keepingAudio: keepAudio) else {
            switch session.phase {
            case .finishing, .draining:
                // Unpasted text stays until Copy or Dismiss.
                if case .kept = panel.state { break }
                panel.present(.notice("Finishing the previous dictation…"), hideAfter: .milliseconds(1500))
            case .idle, .listening:
                if let failure = session.lastResult?.failure {
                    panel.presentStartFailure(failure)
                }
            }
            return
        }
        dictationFlags = (refined: recognizer.refines, aiCleanup: cleanup?.model != nil)
        joiner.dictationStarted(at: countsAtStart, hotkeyPresses: hotkey.mode == .holdToTalk ? 1 : 2)
        beginWatch()
        // The first segment reaches the model seconds from now; loading is cheap once loaded.
        if cleanup?.model != nil { engines.checkAICleanup(prewarm: true) }
        panel.present(.listening)
        // What the paste will put back. After everything the user sees and hears: it takes some ms.
        inserter.prepare()
        if knownGranted { recheckMicrophoneAccess() }
    }

    /// Microphone access can be turned off in System Settings at any time; macOS then gives
    /// zclack silence. Ends such a dictation without inserting anything and says why. The next
    /// hotkey press opens setup.
    private func recheckMicrophoneAccess() {
        permissions.refreshMicrophone()
        guard permissions.microphone != .granted else { return }
        prepareMicrophone() // releases the prepared engine once this dictation ends
        Task {
            if let result = await session.stop(inserting: false) { log.record(result) }
            endWatch(.nothing)
            inserter.unprepare()
            panel.present(
                .notice("Microphone access is off. Turn it on in System Settings → Privacy & Security → Microphone."),
                hideAfter: .seconds(5))
        }
    }

    func stopDictation() async {
        permissions.refresh()
        guard isDictating else { return }
        panel.present(.finishing)
        guard let result = await session.stop() else {
            panel.leaveMessage()
            return
        }
        dictationEnded(result)
        show(result)
        saveToHistory(result)
    }

    /// Saves a finished dictation to history, if history is on and it produced text (ADR-015).
    /// A dictation during which a password field was seen is never saved, and neither is a dictation ended without
    /// inserting because microphone access was turned off (it never comes here).
    private func saveToHistory(_ result: DictationResult) {
        guard history.isEnabled, !sawPasswordField, !result.text.isEmpty else { return }
        let outcome: HistoryStore.Outcome
        switch result.outcome {
        case .pasted: outcome = .pasted
        // Something replaced it on the clipboard before anyone took it: only the panel has it.
        case .notTaken where inserter.textLeftClipboard: outcome = .kept
        // In all three the text is on the clipboard, for the user to paste.
        case .copiedOnly, .appNotAllowed, .notTaken: outcome = .copied
        case .blockedBySecureInput: return
        case nil:
            guard result.failure != nil else { return }
            outcome = .kept
        }
        let seconds = Double(result.duration.components.seconds)
            + Double(result.duration.components.attoseconds) / 1e18
        history.record(
            HistoryStore.Record(
                text: result.text, outcome: outcome, duration: seconds, refined: dictationFlags.refined,
                aiCleanup: dictationFlags.aiCleanup, audioCut: result.audioWasCut),
            audio: result.audio)
    }

    /// Shows how a finished dictation went: after a stop, or after the microphone ended it.
    private func show(_ result: DictationResult) {
        permissions.refresh()
        // Only the report of a paste says it.
        let loss = result.outcome == .pasted ? clipboardLossToTell() : nil
        panel.present(
            PanelReport(
                result: result, canPaste: permissions.accessibility, clipboardLoss: loss,
                textLeftClipboard: inserter.textLeftClipboard),
            text: result.text)
    }

    /// Why the old clipboard is not put back, for the panel. If macOS doesn't let zclack read it, that
    /// is so every time, and said only the first time. Ask only when the panel will show it.
    private func clipboardLossToTell() -> ClipboardLoss? {
        guard let loss = inserter.clipboardLoss, loss.reason == .notAllowed else { return inserter.clipboardLoss }
        defer { toldClipboardIsClosed = true }
        return toldClipboardIsClosed ? nil : loss
    }

    /// Comes first after a stop and after a dictation that ended by itself. Not when microphone
    /// access was turned off: nothing of that one is kept.
    private func dictationEnded(_ result: DictationResult) {
        log.record(result)
        // For Copy Last Dictation. One without words does not take the place of the last text.
        if !result.text.isEmpty { lastDictation = result.withoutAudio }
        endWatch(DraftRules.Outcome(result))
        inserter.unprepare() // if nothing was inserted: without a paste there is nothing to put back
    }

    /// The dictation ended by itself while listening. After an engine failure the text heard so
    /// far was not inserted; after the microphone ended it, it was, as on a normal stop.
    private func pipelineEnded(_ result: DictationResult) {
        dictationEnded(result)
        saveToHistory(result)
        guard result.interruption == nil else { return show(result) }
        panel.present(PanelReport(failed: result), text: result.text)
    }
}
