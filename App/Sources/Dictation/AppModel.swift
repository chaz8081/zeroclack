import Accessibility
import AppKit
import AppleIntelligenceEngine
import Observation
import ZclackAudio
import ZclackCore

/// Connects the hotkey, the dictation session, the panel and the inserter.
@MainActor
@Observable
final class AppModel {
    enum PanelState: Equatable {
        case hidden
        case listening
        case finishing
        /// zclack sent ⌘V. macOS doesn't say whether the app took it.
        case pasted
        /// The dictation ended without any words.
        case nothingHeard
        /// A short message; hides by itself.
        case notice(String)
        /// Text was not pasted: it stays in the panel with Copy and Dismiss.
        case kept(String)
    }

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
    /// Open at Login (ADR-018): off until the user switches it on.
    let loginItem: LoginItem
    @ObservationIgnored private let capture: any AudioCapture
    /// The dictation hotkey, set in Settings (ADR-014). Change it with `changeShortcut(_:)`.
    private(set) var shortcut: HotkeyCenter.Shortcut
    /// `shortcut` as the current keyboard layout types it ("⌃⌥Space").
    private(set) var shortcutDisplay: String
    /// Settings is waiting for the new shortcut's key. The hotkey is off meanwhile, so pressing
    /// the current shortcut records it instead of starting a dictation.
    private(set) var isRecordingShortcut = false
    /// Why the last shortcut change was refused (shown under the recorder in Settings).
    private(set) var shortcutMessage: String?
    private(set) var panelState: PanelState = .hidden
    /// The last dictation that ended with words, without its audio, for Copy Last Dictation.
    /// Kept here because `session.lastResult` is replaced when a later dictation starts.
    private var lastDictation: DictationResult?
    /// Text that was neither pasted nor copied. It is nowhere else, so it stays until Copy or
    /// Dismiss: a new dictation only covers it, and the panel shows it again afterwards.
    private(set) var unpastedText: String?
    static let earlierTextMessage = "Your earlier text is still here. It was not pasted."
    /// The step the setup window shows.
    private(set) var setup = SetupFlow(status: .init(microphone: false, speechModel: .working, paste: false))
    /// Setup has never been finished: it opens at launch.
    private(set) var setupUnfinished: Bool
    /// Restart zclack couldn't start the new copy; cleared by the next try.
    private(set) var restartFailed = false
    static let restartFailure = "zclack couldn't restart. Quit it from the menu, then open it again."
    /// Setup's Open System Settings was clicked on the paste step.
    private(set) var openedPasteSettings = false
    /// How long the panel's current message stays before hiding by itself; nil if it stays.
    @ObservationIgnored private(set) var autoHideDelay: Duration?
    /// The hotkey is not registered: zclack can't hear it.
    private(set) var hotkeyError: String?
    /// The hotkey works for zclack, but macOS also uses it (spec §5, ADR-009).
    private(set) var hotkeyWarning: String?
    /// The hotkey works, but takes a character from typing (⌥E, say). Shown in Settings only.
    private(set) var hotkeyNote: String?
    /// The hotkey is down right now (for the panel's stop hint).
    private(set) var hotkeyHeld = false
    var hotkeyMode: HotkeyMode {
        didSet {
            gesture.mode = hotkeyMode
            defaults.set(hotkeyMode.rawValue, forKey: Self.modeKey)
        }
    }

    var cleanupRules: Bool { didSet { defaults.set(cleanupRules, forKey: Self.cleanupRulesKey) } }
    /// Join a dictation to the one pasted just before it (ADR-019, a trial).
    var joinsDictations: Bool {
        didSet {
            defaults.set(joinsDictations, forKey: Self.joinsDictationsKey)
            joiner.isEnabled = joinsDictations
        }
    }
    var aiCleanup: Bool {
        didSet {
            defaults.set(aiCleanup, forKey: Self.aiCleanupKey)
            // Turned on: load Apple Intelligence's model now, if it is available and will be used.
            if aiCleanup, !oldValue, speechMode == .parakeet { engines.checkAICleanup(prewarm: true) }
        }
    }

    /// Whether Parakeet refines dictation (pass 2) or Apple's recognizer works alone
    /// (Settings › Dictation, ADR-014). Applies from the next dictation.
    enum SpeechMode: String, CaseIterable {
        case parakeet
        case appleOnly
    }

    var speechMode: SpeechMode {
        didSet {
            defaults.set(speechMode.rawValue, forKey: Self.speechModeKey)
            guard speechMode == .parakeet, oldValue != .parakeet else { return }
            // Switched back to Parakeet: load it now (after launch), and Apple Intelligence's
            // model if AI cleanup is on. Apple only uses neither (ADR-014).
            if launched { Task { await engines.prepareRefinement() } }
            if aiCleanup { engines.checkAICleanup(prewarm: true) }
        }
    }

    private let defaults: UserDefaults
    @ObservationIgnored private let makeAICleaner: @MainActor () -> any TextCleaner
    @ObservationIgnored private var gesture: HotkeyGesture
    private let hotkeys = HotkeyCenter()
    /// The hotkey is meant to be registered: after launch, never in tests unless they ask.
    @ObservationIgnored private var hotkeyActive = false
    @ObservationIgnored private var launched = false
    @ObservationIgnored private let systemShortcutConflict: @MainActor (HotkeyCenter.Shortcut) -> Bool
    /// Builds a dictation's recognizer; the flag is whether Parakeet may refine it.
    @ObservationIgnored private let makeRecognizer: @MainActor (EngineHub, Bool) -> (any DictationRecognizer)?
    @ObservationIgnored private let makePanel: @MainActor (AppModel) -> any DictationPanelPresenting
    @ObservationIgnored private var panel: (any DictationPanelPresenting)?
    @ObservationIgnored private let makeSetupWindow: @MainActor (AppModel) -> any SetupWindowPresenting
    @ObservationIgnored private var setupWindow: (any SetupWindowPresenting)?
    /// Setup opens by itself at most once per launch, and not after the user has seen it.
    @ObservationIgnored private var setupHasOpened = false
    /// Download was clicked in the open setup window.
    @ObservationIgnored private var agreedToDownload = false
    /// Restart zclack was clicked and the new copy is starting.
    @ObservationIgnored private var isRelaunching = false
    /// Starts another copy of zclack; false if macOS couldn't. Faked in tests, like `quit`.
    @ObservationIgnored private let startNewInstance: @MainActor () async -> Bool
    @ObservationIgnored private let quit: @MainActor () -> Void
    @ObservationIgnored private var hideTask: Task<Void, Never>?
    @ObservationIgnored private var setupDeferred = false
    @ObservationIgnored private var activeObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var inputSourceObserver: InputSourceObserver?
    @ObservationIgnored private let joiner: DictationJoiner
    /// The keys ⌘ alone must not take under the current layout: `ReservedKeys.current()` except in tests.
    @ObservationIgnored private let reservedKeys: @MainActor () -> HotkeyCenter.Shortcut.ReservedKeys
    /// The character a shortcut takes from typing under the current layout; fixed in tests.
    @ObservationIgnored private let takenCharacter: @MainActor (HotkeyCenter.Shortcut) -> String?
    /// `hotkeyWarning` says the layout made the hotkey a reserved ⌘ shortcut (not a macOS clash).
    @ObservationIgnored private var hotkeyWarningIsReserved = false
    /// How the current dictation was made, for its history entry.
    @ObservationIgnored private var dictationFlags = (refined: false, aiCleanup: false)
    /// Speaks an outcome through VoiceOver; recorded in tests.
    @ObservationIgnored private let announce: @MainActor (String) -> Void
    /// Writes Copy's text to the pasteboard; recorded in tests.
    @ObservationIgnored private let copy: @MainActor (String) -> Void
    private static let modeKey = "hotkeyMode"
    private static let cleanupRulesKey = "cleanupRules"
    private static let aiCleanupKey = "aiCleanup"
    private static let joinsDictationsKey = "joinsDictations"
    private static let speechModeKey = "speechMode"
    private static let shortcutKeyCodeKey = "hotkeyKeyCode"
    private static let shortcutModifiersKey = "hotkeyModifiers"
    private static let setupFinishedKey = "setupFinished"
    private static let setupStepKey = "setupStepAfterRestart"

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
        systemShortcutConflict: (@MainActor (HotkeyCenter.Shortcut) -> Bool)? = nil,
        reservedKeys: (@MainActor () -> HotkeyCenter.Shortcut.ReservedKeys)? = nil,
        takenCharacter: (@MainActor (HotkeyCenter.Shortcut) -> String?)? = nil,
        history: HistoryStore? = nil,
        announce: (@MainActor (String) -> Void)? = nil,
        copy: (@MainActor (String) -> Void)? = nil,
        loginItem: LoginItem? = nil,
        makeSetupWindow: (@MainActor (AppModel) -> any SetupWindowPresenting)? = nil,
        startNewInstance: (@MainActor () async -> Bool)? = nil,
        quit: (@MainActor () -> Void)? = nil
    ) {
        self.defaults = defaults
        self.loginItem = loginItem ?? LoginItem()
        self.announce = announce ?? { AccessibilityNotification.Announcement(AppModel.speech($0)).post() }
        // This Mac only, like every zclack write.
        self.copy = copy ?? { NSPasteboard.general.writeLocal(string: $0) }
        let models = models ?? ModelLibrary(defaults: defaults)
        self.models = models
        // Never the real history folder while hosting tests.
        self.history = history ?? HistoryStore(
            defaults: defaults,
            folder: Self.isHostingTests
                ? FileManager.default.temporaryDirectory.appending(path: "zclack-history-\(UUID().uuidString)")
                : HistoryStore.defaultFolder)
        self.engines = engines ?? EngineHub(modelRoots: models.activeRoots)
        self.permissions = permissions ?? Permissions()
        let mode = HotkeyMode(rawValue: defaults.string(forKey: Self.modeKey) ?? "") ?? .holdToTalk
        hotkeyMode = mode
        cleanupRules = defaults.object(forKey: Self.cleanupRulesKey) as? Bool ?? true
        let joiner = joiner ?? DictationJoiner()
        self.joiner = joiner
        joinsDictations = defaults.bool(forKey: Self.joinsDictationsKey)
        joiner.isEnabled = defaults.bool(forKey: Self.joinsDictationsKey)
        aiCleanup = defaults.object(forKey: Self.aiCleanupKey) as? Bool ?? true
        speechMode = SpeechMode(rawValue: defaults.string(forKey: Self.speechModeKey) ?? "") ?? .parakeet
        setupUnfinished = !defaults.bool(forKey: Self.setupFinishedKey)
        let reservedKeys = reservedKeys ?? { HotkeyCenter.Shortcut.ReservedKeys.current() }
        self.reservedKeys = reservedKeys
        self.takenCharacter = takenCharacter ?? { $0.takenCharacter(layoutData: PasteKey.currentLayoutData()) }
        let shortcut = Self.storedShortcut(in: defaults)
        self.shortcut = shortcut
        shortcutDisplay = Self.display(shortcut)
        self.systemShortcutConflict = systemShortcutConflict ?? { HotkeyCenter.systemShortcutConflict(for: $0) }
        self.makeAICleaner = makeAICleaner ?? { AppleIntelligenceCleaner() }
        gesture = HotkeyGesture(mode: mode)
        let capture = capture ?? MicrophoneSource()
        self.capture = capture
        session = DictationSession(
            capture: capture, inserter: inserter ?? PasteInserter(joiner: joiner), stopDeadline: stopDeadline)
        self.makeRecognizer = makeRecognizer ?? { $0.makeRecognizer(refining: $1) }
        self.makePanel = makePanel ?? { PanelController(model: $0) }
        self.makeSetupWindow = makeSetupWindow ?? { SetupWindowController(model: $0) }
        self.startNewInstance = startNewInstance ?? { await AppModel.openNewInstance() }
        self.quit = quit ?? { NSApplication.shared.terminate(nil) }
        session.onUnexpectedEnd = { [weak self] result in self?.pipelineEnded(result) }
        session.onMicrophoneEnded = { [weak self] _ in self?.present(.finishing) }
        models.onRootsChanged = { [weak self] roots in self?.modelRootsChanged(roots) }
    }

    /// Launch work: hotkey, permission check, engine warm-up, setup window if needed. Not called
    /// while hosting tests.
    func launch() {
        launched = true
        activateHotkey()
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
                self?.retryHotkeyIfNeeded() // the app that held it may have let go
                self?.inputSourceChanged() // in case a change was missed
                self?.loginItem.refresh() // the user can change it in System Settings
            }
        }
        // The shortcut's name and the reserved ⌘ keys follow the keyboard layout (ADR-014).
        inputSourceObserver = InputSourceObserver { [weak self] in self?.inputSourceChanged() }
        permissions.refresh()
        prepareMicrophone()
        // Opens the history store only if history is on or entries were kept (for the menu).
        history.load()
        // Built now so the first dictation shows it at once.
        if panel == nil { panel = makePanel(self) }
        checkAICleanup()
        openSetupAtLaunch()
        Task {
            await engines.prepareSpeechModel()
            if speechModelNeedsSetup { openSetupIfNeeded() }
        }
        // Parakeet's first load takes up to 20 s; dictation works without it meanwhile. Not
        // loaded at all while Settings says Apple only. An imported model whose files changed
        // since it was checked is re-checked first (ADR-016); usually there is none.
        Task {
            await models.launchChecks()
            if speechMode == .parakeet { await engines.prepareRefinement() }
        }
    }

    /// Back from setup's Restart button: carry on there. Otherwise open setup if it has never
    /// been finished or a permission is missing; no need to wait for the engines.
    func openSetupAtLaunch() {
        if let step = takeRememberedSetupStep() {
            showSetup(resuming: step)
        } else {
            openSetupIfNeeded()
        }
    }

    /// An imported model was chosen, imported, removed or re-checked: load from the new place
    /// (ADR-016). A dictation already running keeps its models.
    func modelRootsChanged(_ roots: EngineHub.ModelRoots) {
        guard engines.useModelRoots(roots), launched, speechMode == .parakeet else { return }
        Task { await engines.prepareRefinement() }
    }

    var isDictating: Bool { session.phase == .listening }

    /// Something only the user can fix keeps zclack from dictating. Accessibility is not one of
    /// them: without it zclack copies the text instead of pasting it.
    var needsSetup: Bool {
        permissions.microphone != .granted || speechModelNeedsSetup
    }

    private var speechModelNeedsSetup: Bool {
        switch engines.speechModel {
        case .needsDownload, .unsupported, .failed: true
        default: false
        }
    }

    enum SettingsTab: String { case general, dictation, privacy, about }
    /// The Settings tab in front; a menu item that fixes something chooses it.
    var settingsTab: SettingsTab = .general

    var menuStatus: MenuStatus {
        let hotkey: MenuStatus.Hotkey = hotkeyError != nil ? .unavailable
            : hotkeyWarning == nil ? .working
            : hotkeyWarningIsReserved ? .reserved : .sharedWithMacOS
        return MenuStatus(phase: session.phase, needsSetup: needsSetup, speechModelReady: engines.canDictate,
                          downloadingSpeechModel: engines.speechModel == .downloading,
                          canPaste: permissions.accessibility, hotkey: hotkey)
    }

    /// Not while dictating, and never text a password field blocked: it may be a password. The
    /// panel still offers that one until it is dismissed.
    var canCopyLastDictation: Bool {
        guard session.phase == .idle, let last = lastDictation else { return false }
        return !last.text.isEmpty && last.outcome != .blockedBySecureInput
    }

    func copyLastDictation() {
        guard canCopyLastDictation, let text = lastDictation?.text else { return }
        copy(text)
    }

    /// Shown while Parakeet should refine this dictation but can't: it is still loading (about
    /// 20 s after launch) or unavailable. Nothing when it refines, or when Apple only is chosen.
    var accuracyNote: String? {
        session.isRefining || speechMode == .appleOnly ? nil : "Basic accuracy"
    }

    /// nil while the panel is hidden.
    var panelContent: PanelContent? {
        PanelContent(state: panelState, hasText: !panelSnapshot.isEmpty, stopHint: stopHint, accuracyNote: accuracyNote)
    }

    /// The text in the panel: the unpasted text, or else the current or latest dictation.
    var panelSnapshot: TranscriptSnapshot {
        guard showsUnpastedText, let unpastedText else { return session.snapshot }
        return TranscriptSnapshot(runs: [.init(text: unpastedText, style: .confirmed)])
    }

    /// True while a panel message is waiting to hide itself.
    var hasPendingAutoHide: Bool { hideTask != nil }

    /// The menu offers History… while history is on or a history folder remains (to delete it).
    var showsHistory: Bool { history.isEnabled || history.hasData }

    // MARK: Actions

    func hotkeyPressed() {
        hotkeyHeld = true
        if let action = gesture.pressed(isDictating: isDictating) { perform(action) }
    }

    func hotkeyReleased() {
        hotkeyHeld = false
        if let action = gesture.released(isDictating: isDictating) { perform(action) }
    }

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
        guard hotkeyMode == .holdToTalk, hotkeyHeld else { return "\(shortcutDisplay) to finish" }
        return permissions.accessibility ? "Release to paste" : "Release to copy"
    }

    // MARK: Hotkey (ADR-014)

    /// Registers the hotkey (launch). Tests call it only with shortcuts no app uses.
    func activateHotkey() {
        hotkeys.onPress = { [weak self] in self?.hotkeyPressed() }
        hotkeys.onRelease = { [weak self] in self?.hotkeyReleased() }
        hotkeyActive = true
        registerCurrentShortcut()
        if hotkeyError == nil { updateHotkeyWarning() }
    }

    /// Releases the hotkey (restart, and tests).
    func deactivateHotkey() {
        hotkeyActive = false
        hotkeys.unregister()
    }

    /// Makes `new` the hotkey: registers it (if the hotkey is active), stores it, and re-checks
    /// macOS's own shortcuts. A shortcut that can't be used, or that another app holds, is
    /// refused with `shortcutMessage`, and the working hotkey stays. Refused while dictating:
    /// the dictation's hotkey release would be lost.
    @discardableResult
    func changeShortcut(_ new: HotkeyCenter.Shortcut) -> Bool {
        isRecordingShortcut = false
        guard session.phase == .idle else {
            shortcutMessage = "Finish the dictation first, then change the hotkey."
            registerCurrentShortcut()
            return false
        }
        if let problem = new.problem(reserved: reservedKeys()) {
            shortcutMessage = problem.message
            registerCurrentShortcut()
            return false
        }
        if hotkeyActive {
            do {
                try hotkeys.register(new)
            } catch {
                registerCurrentShortcut() // turned off while recording
                let current = hotkeys.isRegistered
                    ? "Still using \(shortcutDisplay)." : "No hotkey is active; choose another shortcut."
                shortcutMessage = "\(Self.display(new)): \(error) \(current)"
                return false
            }
            hotkeyError = nil
        }
        shortcut = new
        shortcutDisplay = Self.display(new)
        shortcutMessage = nil
        defaults.set(Int(new.keyCode), forKey: Self.shortcutKeyCodeKey)
        defaults.set(Int(new.modifiers), forKey: Self.shortcutModifiersKey)
        updateHotkeyWarning()
        return true
    }

    func resetShortcut() {
        changeShortcut(.defaultDictation)
    }

    /// Settings' recorder starts listening for a key. Not while dictating: the hotkey's release
    /// would be lost.
    func beginRecordingShortcut() {
        guard !isRecordingShortcut, session.phase == .idle else { return }
        isRecordingShortcut = true
        shortcutMessage = nil
        hotkeys.unregister()
    }

    /// Ends recording with the current hotkey kept (Escape, the window closed, zclack lost focus).
    func cancelRecordingShortcut() {
        guard isRecordingShortcut else { return }
        isRecordingShortcut = false
        shortcutMessage = nil
        registerCurrentShortcut()
    }

    /// A key-down the recorder captured.
    func recordShortcut(_ outcome: ShortcutRecording.Outcome) {
        guard isRecordingShortcut else { return }
        switch outcome {
        case .cancel: cancelRecordingShortcut()
        case .rejected(let message): shortcutMessage = message // keeps recording
        case .record(let new): changeShortcut(new)
        }
    }

    /// Registers the hotkey again if it failed before (zclack became active): the app that held
    /// it may have let go.
    func retryHotkeyIfNeeded() {
        guard hotkeyActive, hotkeyError != nil, !isRecordingShortcut else { return }
        registerCurrentShortcut()
        if hotkeyError == nil { updateHotkeyWarning() }
    }

    private func registerCurrentShortcut() {
        guard hotkeyActive else { return }
        do {
            try hotkeys.register(shortcut)
            hotkeyError = nil
        } catch {
            hotkeyError = String(describing: error)
        }
    }

    /// Warns when the layout made the hotkey ⌘V (or ⌘C…), or when macOS also uses it. Never
    /// changes the hotkey itself.
    private func updateHotkeyWarning() {
        hotkeyNote = takenCharacter(shortcut).map {
            "\(shortcutDisplay) normally types \($0). While zclack is open, you can't type it that way. Add ⌃ or ⌘ to keep it."
        }
        switch shortcut.problem(reserved: reservedKeys()) {
        case .pasteKey, .standardCommand:
            hotkeyWarningIsReserved = true
            hotkeyWarning = "Your hotkey now types \(shortcutDisplay) on this keyboard layout; pick another in Settings."
            return
        case .needsModifier, nil:
            hotkeyWarningIsReserved = false
        }
        guard systemShortcutConflict(shortcut) else {
            hotkeyWarning = nil
            return
        }
        if shortcut == .defaultDictation {
            hotkeyWarning = "\(shortcutDisplay) is also macOS's \"Select next source in Input menu\" shortcut. "
                + "Turn that off in System Settings → Keyboard → Keyboard Shortcuts → Input Sources."
        } else {
            hotkeyWarning = "\(shortcutDisplay) is also a macOS keyboard shortcut, and macOS takes it first. "
                + "Turn it off in System Settings → Keyboard → Keyboard Shortcuts, or choose another in zclack's Settings."
        }
    }

    /// The keyboard input source changed (or zclack became active): rename the hotkey as the
    /// new layout types it, and warn if that made it a reserved ⌘ shortcut.
    func inputSourceChanged() {
        let display = Self.display(shortcut)
        if display != shortcutDisplay { shortcutDisplay = display }
        updateHotkeyWarning()
    }

    /// `shortcut` as the current keyboard layout types it.
    private static func display(_ shortcut: HotkeyCenter.Shortcut) -> String {
        shortcut.display(characterName: HotkeyCenter.Shortcut.currentLayoutName(for:))
    }

    /// The stored hotkey, or ⌃⌥Space if none is stored or it lacks ⌃/⌥/⌘. One that the current
    /// layout makes ⌘V (or ⌘C…) is kept, with a warning: zclack never changes it by itself.
    private static func storedShortcut(in defaults: UserDefaults) -> HotkeyCenter.Shortcut {
        guard let keyCode = defaults.object(forKey: shortcutKeyCodeKey) as? Int,
              let modifiers = defaults.object(forKey: shortcutModifiersKey) as? Int,
              let code = UInt32(exactly: keyCode), let mask = UInt32(exactly: modifiers)
        else { return .defaultDictation }
        let shortcut = HotkeyCenter.Shortcut(keyCode: code, modifiers: mask & HotkeyCenter.relevantModifiers)
        return shortcut.problem == .needsModifier ? .defaultDictation : shortcut
    }

    // MARK: Setup (ADR-018)

    var setupStatus: SetupFlow.Status {
        SetupFlow.Status(
            microphone: permissions.microphone == .granted,
            speechModel: setupSpeechModel,
            paste: permissions.accessibility)
    }

    private var setupSpeechModel: SetupFlow.SpeechModel {
        switch engines.speechModel {
        case .ready: .ready
        case .unknown, .checking, .preparing: .working
        case .needsDownload, .downloading, .unsupported, .failed: .needsUser
        }
    }

    /// Setup's Download button: the click is the user's consent to the download.
    func downloadSpeechModel() async {
        agreedToDownload = true
        await engines.downloadSpeechModel()
    }

    /// Setup's Try Again button. Goes on to download again only if the user clicked Download in
    /// this window: without that click nothing is downloaded.
    func retrySpeechModel() async {
        await engines.prepareSpeechModel()
        if agreedToDownload, engines.speechModel == .needsDownload {
            await engines.downloadSpeechModel()
        }
    }

    var shouldOpenSetup: Bool { needsSetup || setupUnfinished }

    /// Settings' Allow… and Run Setup Again…: unlike the menu and the hotkey, they also move an
    /// open window to the first step that needs doing, such as a paste step skipped earlier.
    func runSetupAgain() {
        permissions.refresh()
        if setupWindow?.isVisible == true {
            // A rebuilt setup starts without the consent to download, like a newly opened one.
            agreedToDownload = false
            moveSetup(to: SetupFlow(status: setupStatus, resuming: setup.pasteStillOff ? .paste : nil))
        }
        showSetup()
    }

    /// Opens setup at the first step that still needs doing, or brings it forward. An open
    /// window keeps its step, and with it a skipped paste step.
    func showSetup(resuming step: SetupFlow.Step? = nil) {
        permissions.refresh()
        setupHasOpened = true
        if setupWindow?.isVisible != true {
            setup = SetupFlow(status: setupStatus, resuming: step)
            agreedToDownload = false
            openedPasteSettings = false
        }
        if setupWindow == nil { setupWindow = makeSetupWindow(self) }
        setupWindow?.show()
    }

    /// A permission or the speech model changed while setup is open. Assigns only changes, so
    /// polling does not redraw the views that read the step.
    func updateSetup() {
        var updated = setup
        updated.update(setupStatus)
        moveSetup(to: updated)
    }

    func skipPasteSetup() {
        var updated = setup
        updated.skipPaste(setupStatus)
        moveSetup(to: updated)
    }

    /// The step can change while the user is looking at the window, so VoiceOver is told. Not
    /// during a dictation: the microphone would pick up the announcement.
    private func moveSetup(to updated: SetupFlow) {
        guard updated != setup else { return }
        let isNewStep = updated.step != setup.step
        setup = updated
        if isNewStep { setupWindow?.setAside(false) }
        if isNewStep, setupWindow?.isVisible == true, session.phase == .idle {
            announce("Step \(updated.step.number) of \(SetupFlow.Step.allCases.count): \(updated.step.title)")
        }
    }

    func finishSetup() {
        setupUnfinished = false
        defaults.set(true, forKey: Self.setupFinishedKey)
        setupWindow?.close()
    }

    /// Kept in preferences because macOS ignores launch arguments from a sandboxed app.
    func rememberSetupStep(_ step: SetupFlow.Step) { defaults.set(step.rawValue, forKey: Self.setupStepKey) }

    func takeRememberedSetupStep() -> SetupFlow.Step? {
        defer { defaults.removeObject(forKey: Self.setupStepKey) }
        return defaults.string(forKey: Self.setupStepKey).flatMap(SetupFlow.Step.init(rawValue:))
    }

    /// Setup's Open System Settings on the paste step. The window moves aside and stays above
    /// System Settings, so its steps can be followed there.
    func openPasteSettings() {
        openedPasteSettings = true
        setupWindow?.setAside(true)
        permissions.requestAccessibility()
    }

    /// Not during a dictation, and not while the panel holds unpasted text: a restart loses both.
    var canRelaunch: Bool { session.phase == .idle && !hasUnpastedText }

    /// Starts a fresh zclack and quits this one, for when macOS doesn't tell this copy that the
    /// paste permission changed (seen on 2026-11-30, not on 2026-12-22). Setup reopens at its
    /// step.
    func relaunch() {
        guard !isRelaunching, canRelaunch else { return }
        isRelaunching = true
        restartFailed = false
        rememberSetupStep(setup.step)
        // Both copies run for a moment: the new one must find the hotkey free.
        let hadHotkey = hotkeyActive
        deactivateHotkey()
        Task {
            if await startNewInstance() {
                quit()
            } else {
                _ = takeRememberedSetupStep() // the next ordinary launch must not resume it
                if hadHotkey { activateHotkey() }
                isRelaunching = false
                restartFailed = true
                announce(Self.restartFailure)
            }
        }
    }

    private static func openNewInstance() async -> Bool {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        do {
            _ = try await NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration)
            return true
        } catch {
            return false
        }
    }

    func copyLastText() {
        // Not `lastResult`: after a failed start it is empty, while the panel still shows the text.
        copy(panelSnapshot.text)
        dismissPanel()
    }

    func dismissPanel() {
        if showsUnpastedText { unpastedText = nil }
        leaveMessage()
    }

    /// What quitting now would lose, if anything: the app asks first (`AppDelegate`).
    var quitWarning: QuitWarning? {
        // The new copy is already running (`relaunch()`, which waits for both of these).
        guard !isRelaunching else { return nil }
        if session.phase == .listening || session.phase == .finishing { return .dictating }
        return hasUnpastedText ? .unpastedText : nil
    }

    private func perform(_ action: HotkeyGesture.Action) {
        switch action {
        case .start: startDictation()
        case .stop: Task { await stopDictation() }
        }
    }

    /// Re-reads Apple Intelligence's availability (launch). Loads its model only
    /// when AI cleanup is on and Parakeet refines (Apple only never uses it).
    func checkAICleanup() {
        engines.checkAICleanup(prewarm: aiCleanup && speechMode == .parakeet)
    }

    /// The pass-3 pipeline for a new dictation, or nil when cleanup is off (ADR-010). Re-reads
    /// Apple Intelligence's availability first: it may have become ready since launch. The model
    /// only cleans pass-2 segments, so a recognizer that doesn't `refine` (Apple only) gets the
    /// rules alone, and the model is neither built nor loaded.
    func makeCleanup(refines: Bool) -> CleanupPipeline? {
        engines.checkAICleanup(prewarm: false)
        let useModel = refines && aiCleanup && engines.aiCleanup.isAvailable
        let model: (any TextCleaner)? = useModel ? makeAICleaner() : nil
        guard cleanupRules || model != nil else { return nil }
        return CleanupPipeline(rules: cleanupRules, model: model)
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
        guard !isRelaunching else { return }
        // Before the hotkey's own release can be counted.
        let countsAtStart = joiner.currentCounts()
        // Started from the menu while Settings records a shortcut: the hotkey must work again,
        // or it couldn't stop this dictation.
        cancelRecordingShortcut()
        // Audio before the microphone starts is lost, so a grant already known is trusted here
        // and re-read once the microphone is on (each read takes about 16 ms, ADR-012). Not while
        // unpasted text is waiting: a dictation that hears nothing would only get in its way.
        let knownGranted = permissions.microphone == .granted && !hasUnpastedText
        if !knownGranted { permissions.refreshMicrophone() }
        guard permissions.microphone == .granted else {
            if hasUnpastedText { presentStartFailure("Microphone access is off.") }
            showSetup()
            return
        }
        guard let recognizer = makeRecognizer(engines, speechMode == .parakeet) else {
            switch engines.speechModel {
            case .unknown, .checking, .preparing:
                presentStartFailure("Still loading. Try again in a few seconds.")
            default:
                presentStartFailure("Finish setup to start dictating.")
                showSetup()
            }
            return
        }
        let cleanup = makeCleanup(refines: recognizer.refines)
        // History audio is a copy of what the recognizer hears; asked for only when it will be saved.
        let keepAudio = history.isEnabled && history.savesAudio
        guard session.start(with: recognizer, cleanup: cleanup, keepingAudio: keepAudio) else {
            switch session.phase {
            case .finishing, .draining:
                // Unpasted text stays until Copy or Dismiss.
                if case .kept = panelState { break }
                present(.notice("Finishing the previous dictation…"), hideAfter: .milliseconds(1500))
            case .idle, .listening:
                if let failure = session.lastResult?.failure {
                    presentStartFailure(failure)
                }
            }
            return
        }
        dictationFlags = (refined: recognizer.refines, aiCleanup: cleanup?.model != nil)
        joiner.dictationStarted(at: countsAtStart, hotkeyPresses: hotkeyMode == .holdToTalk ? 1 : 2)
        // The first segment reaches the model seconds from now; loading is cheap once loaded.
        if cleanup?.model != nil { engines.checkAICleanup(prewarm: true) }
        present(.listening)
        if knownGranted { recheckMicrophoneAccess() }
    }

    var hasUnpastedText: Bool { unpastedText != nil }

    /// The panel shows the unpasted text now, not text zclack copied (that hides by itself).
    private var showsUnpastedText: Bool {
        if case .kept = panelState { return hasUnpastedText && autoHideDelay == nil }
        return false
    }

    /// Says why a dictation couldn't start. Unpasted text is not replaced: it keeps Copy and
    /// Dismiss, and the reason joins its message.
    private func presentStartFailure(_ reason: String) {
        if hasUnpastedText {
            present(.kept("Couldn't start: \(reason) Your earlier text is still here."))
        } else {
            present(.notice(reason), hideAfter: .seconds(4))
        }
    }

    /// Microphone access can be turned off in System Settings at any time; macOS then gives
    /// zclack silence. Ends such a dictation without inserting anything and says why. The next
    /// hotkey press opens setup.
    private func recheckMicrophoneAccess() {
        permissions.refreshMicrophone()
        guard permissions.microphone != .granted else { return }
        prepareMicrophone() // releases the prepared engine once this dictation ends
        Task {
            _ = await session.stop(inserting: false)
            present(.notice("Microphone access is off. Turn it on in System Settings → Privacy & Security → Microphone."),
                    hideAfter: .seconds(5))
        }
    }

    func stopDictation() async {
        permissions.refresh()
        guard isDictating else { return }
        present(.finishing)
        guard let result = await session.stop() else {
            leaveMessage()
            return
        }
        remember(result)
        show(result)
        saveToHistory(result)
    }

    /// Saves a finished dictation to history, if history is on and it produced text (ADR-015).
    /// Text a password field blocked is never saved, and neither is a dictation ended without
    /// inserting because microphone access was turned off (it never comes here).
    private func saveToHistory(_ result: DictationResult) {
        guard history.isEnabled, !result.text.isEmpty else { return }
        let outcome: HistoryStore.Outcome
        switch result.outcome {
        case .pasted: outcome = .pasted
        case .copiedOnly: outcome = .copied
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
                aiCleanup: dictationFlags.aiCleanup),
            audio: result.audio)
    }

    /// Shows how a finished dictation went: after a stop, or after the microphone ended it.
    private func show(_ result: DictationResult) {
        permissions.refresh()
        present(PanelReport(result: result, canPaste: permissions.accessibility), text: result.text)
    }

    /// For Copy Last Dictation. One without words does not take the place of the last text.
    private func remember(_ result: DictationResult) {
        if !result.text.isEmpty { lastDictation = result.withoutAudio }
    }

    /// Shows the report. Text that was neither pasted nor copied joins what is still waiting.
    private func present(_ report: PanelReport, text: String) {
        if case .kept = report.state, report.hideAfter == nil {
            unpastedText = [unpastedText, text].compactMap(\.self).joined(separator: "\n\n")
        }
        present(report.state, hideAfter: report.hideAfter)
    }

    /// The dictation ended by itself while listening. After an engine failure the text heard so
    /// far was not inserted; after the microphone ended it, it was, as on a normal stop.
    private func pipelineEnded(_ result: DictationResult) {
        remember(result)
        saveToHistory(result)
        guard result.interruption == nil else { return show(result) }
        present(PanelReport(failed: result), text: result.text)
    }

    /// Opens setup unprompted if it is still needed, at most once per launch, and never during a
    /// dictation: activating zclack would take keyboard focus from the app being dictated into.
    /// Waits for the session to go idle instead.
    func openSetupIfNeeded() {
        guard shouldOpenSetup, !setupHasOpened else { return }
        guard session.phase == .idle else {
            guard !setupDeferred else { return }
            setupDeferred = true
            withObservationTracking {
                _ = session.phase
            } onChange: { [weak self] in
                Task { @MainActor in
                    self?.setupDeferred = false
                    self?.openSetupIfNeeded()
                }
            }
            return
        }
        showSetup()
    }

    /// An outcome as VoiceOver gets it: ahead of other speech, so it isn't still waiting when the
    /// next dictation starts.
    static func speech(_ text: String) -> AttributedString {
        var speech = AttributedString(text)
        speech.accessibilitySpeechAnnouncementPriority = .high
        return speech
    }

    private func present(_ state: PanelState, hideAfter delay: Duration? = nil) {
        hideTask?.cancel()
        hideTask = nil
        autoHideDelay = state == .hidden ? nil : delay
        panelState = state
        if let text = state.announcement { announce(text) }
        if panel == nil { panel = makePanel(self) }
        guard state != .hidden else {
            panel?.hide()
            return
        }
        var interactive = false
        if case .kept = state { interactive = true }
        panel?.show(interactive: interactive)
        if let delay {
            hideTask = Task { [weak self] in
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
                self?.leaveMessage()
            }
        }
    }

    /// The panel's message is over: back to the unpasted text, or hidden if there is none.
    private func leaveMessage() {
        present(hasUnpastedText ? .kept(Self.earlierTextMessage) : .hidden)
    }
}
