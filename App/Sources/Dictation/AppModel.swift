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
    /// The hotkey is not registered: zclack can't hear it.
    private(set) var hotkeyError: String?
    /// The hotkey works for zclack, but macOS also uses it (spec §5, ADR-009).
    private(set) var hotkeyWarning: String?
    /// The hotkey is down right now (for the panel's stop hint).
    private(set) var hotkeyHeld = false
    var hotkeyMode: HotkeyMode {
        didSet {
            gesture.mode = hotkeyMode
            defaults.set(hotkeyMode.rawValue, forKey: Self.modeKey)
        }
    }

    var cleanupRules: Bool { didSet { defaults.set(cleanupRules, forKey: Self.cleanupRulesKey) } }
    var aiCleanup: Bool {
        didSet {
            defaults.set(aiCleanup, forKey: Self.aiCleanupKey)
            // Turned on: load Apple Intelligence's model now, if it is available and will be used.
            if aiCleanup, !oldValue, speechMode == .parakeet { engines.checkAICleanup(prewarm: true) }
        }
    }

    /// Whether Parakeet refines dictation (pass 2) or Apple's recognizer works alone
    /// (Settings › Speech, ADR-014). Applies from the next dictation.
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
    @ObservationIgnored private var setupWindow: SetupWindowController?
    @ObservationIgnored private var hideTask: Task<Void, Never>?
    @ObservationIgnored private var setupDeferred = false
    @ObservationIgnored private var activeObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var inputSourceObserver: InputSourceObserver?
    /// The keys ⌘ alone must not take under the current layout: `ReservedKeys.current()` except in tests.
    @ObservationIgnored private let reservedKeys: @MainActor () -> HotkeyCenter.Shortcut.ReservedKeys
    /// `hotkeyWarning` says the layout made the hotkey a reserved ⌘ shortcut (not a macOS clash).
    @ObservationIgnored private var hotkeyWarningIsReserved = false
    /// How the current dictation was made, for its history entry.
    @ObservationIgnored private var dictationFlags = (refined: false, aiCleanup: false)
    private static let modeKey = "hotkeyMode"
    private static let cleanupRulesKey = "cleanupRules"
    private static let aiCleanupKey = "aiCleanup"
    private static let speechModeKey = "speechMode"
    private static let shortcutKeyCodeKey = "hotkeyKeyCode"
    private static let shortcutModifiersKey = "hotkeyModifiers"

    /// The defaults are the app's production wiring; tests pass fakes.
    init(
        defaults: UserDefaults = .standard,
        engines: EngineHub? = nil,
        models: ModelLibrary? = nil,
        permissions: Permissions? = nil,
        capture: (any AudioCapture)? = nil,
        inserter: (any TextInserter)? = nil,
        stopDeadline: Duration = .milliseconds(1500),
        makeRecognizer: (@MainActor (EngineHub, Bool) -> (any DictationRecognizer)?)? = nil,
        makePanel: (@MainActor (AppModel) -> any DictationPanelPresenting)? = nil,
        makeAICleaner: (@MainActor () -> any TextCleaner)? = nil,
        systemShortcutConflict: (@MainActor (HotkeyCenter.Shortcut) -> Bool)? = nil,
        reservedKeys: (@MainActor () -> HotkeyCenter.Shortcut.ReservedKeys)? = nil,
        history: HistoryStore? = nil
    ) {
        self.defaults = defaults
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
        aiCleanup = defaults.object(forKey: Self.aiCleanupKey) as? Bool ?? true
        speechMode = SpeechMode(rawValue: defaults.string(forKey: Self.speechModeKey) ?? "") ?? .parakeet
        let reservedKeys = reservedKeys ?? { HotkeyCenter.Shortcut.ReservedKeys.current() }
        self.reservedKeys = reservedKeys
        let shortcut = Self.storedShortcut(in: defaults)
        self.shortcut = shortcut
        shortcutDisplay = Self.display(shortcut)
        self.systemShortcutConflict = systemShortcutConflict ?? { HotkeyCenter.systemShortcutConflict(for: $0) }
        self.makeAICleaner = makeAICleaner ?? { AppleIntelligenceCleaner() }
        gesture = HotkeyGesture(mode: mode)
        let capture = capture ?? MicrophoneSource()
        self.capture = capture
        session = DictationSession(
            capture: capture, inserter: inserter ?? PasteInserter(), stopDeadline: stopDeadline)
        self.makeRecognizer = makeRecognizer ?? { $0.makeRecognizer(refining: $1) }
        self.makePanel = makePanel ?? { PanelController(model: $0) }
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
        // A missing permission needs the user now; no need to wait for the engines.
        if permissions.microphone != .granted { openSetupIfNeeded() }
        // Relaunched from the setup window's Restart button: show the result.
        if CommandLine.arguments.contains(Self.showSetupArgument) { showSetup() }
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

    var statusLine: String {
        if hotkeyError != nil { return "Hotkey \(shortcutDisplay) unavailable" }
        switch engines.speechModel {
        case .unknown, .checking, .preparing: return "Loading speech model…"
        case .downloading: return "Downloading Apple's speech model…"
        case .needsDownload, .unsupported, .failed: return "Setup needed"
        case .ready: break
        }
        if permissions.microphone != .granted { return "Setup needed" }
        if hotkeyWarning != nil {
            if hotkeyWarningIsReserved { return "Hotkey \(shortcutDisplay): pick another in Settings" }
            return shortcut == .defaultDictation
                ? "Hotkey also used by macOS input sources" : "Hotkey \(shortcutDisplay) also used by macOS"
        }
        if !permissions.accessibility { return "Ready, copy-only: allow Accessibility to paste automatically" }
        let ready = hotkeyMode == .holdToTalk
            ? "Ready: hold \(shortcutDisplay) to dictate"
            : "Ready: press \(shortcutDisplay) to dictate"
        if speechMode == .appleOnly { return ready }
        switch engines.refinement {
        case .notStarted, .preparing: return "Ready (Parakeet still loading)"
        case .unavailable: return "Ready, basic accuracy (Parakeet unavailable)"
        case .ready: return ready
        }
    }

    /// Whether Parakeet refines the current dictation, for the panel header. Parakeet's first
    /// load takes about 20 s; dictations started before then use Apple's model alone.
    var refinementNote: String {
        if session.isRefining { return "refined by Parakeet" }
        if speechMode == .appleOnly { return "Apple only (chosen in Settings)" }
        switch engines.refinement {
        case .notStarted, .preparing: return "Apple only (Parakeet loading)"
        case .unavailable: return "Apple only (Parakeet unavailable)"
        case .ready: return "Apple only (Parakeet ready next time)"
        }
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
        hotkeyMode == .holdToTalk && hotkeyHeld ? "or release \(shortcutDisplay)" : "or press \(shortcutDisplay)"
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

    /// Releases the hotkey (tests).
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

    func showSetup() {
        if setupWindow == nil { setupWindow = SetupWindowController(model: self) }
        setupWindow?.show()
    }

    func recheck() {
        permissions.refresh()
        checkAICleanup()
        // Apple only: Parakeet is not loaded (ADR-014).
        if speechMode == .parakeet {
            Task { await engines.prepare() }
        } else {
            Task { await engines.prepareSpeechModel() }
        }
    }

    /// Launch argument that makes the new instance reopen the setup window.
    static let showSetupArgument = "--show-setup"

    /// Starts a fresh zclack and quits this one. macOS gives a running app its Accessibility
    /// (post-event) status once, so a change in System Settings applies only after a restart.
    /// The new instance reopens the setup window so the user sees the result.
    func relaunch() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.arguments = [Self.showSetupArgument]
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            guard error == nil else { return }
            Task { @MainActor in NSApplication.shared.terminate(nil) }
        }
    }

    func copyLastText() {
        let text = session.lastResult?.text ?? session.snapshot.text
        NSPasteboard.general.writeLocal(string: text) // this Mac only, like every zclack write
        present(.hidden)
    }

    func dismissPanel() {
        present(.hidden)
    }

    private func perform(_ action: HotkeyGesture.Action) {
        switch action {
        case .start: startDictation()
        case .stop: Task { await stopDictation() }
        }
    }

    /// Re-reads Apple Intelligence's availability (launch, Check Again). Loads its model only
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
        // Started from the menu while Settings records a shortcut: the hotkey must work again,
        // or it couldn't stop this dictation.
        cancelRecordingShortcut()
        // Audio before the microphone starts is lost, so a grant already known is trusted here
        // and re-read once the microphone is on (each read takes about 16 ms, ADR-012).
        let knownGranted = permissions.microphone == .granted
        if !knownGranted { permissions.refreshMicrophone() }
        guard permissions.microphone == .granted else {
            showSetup()
            return
        }
        guard let recognizer = makeRecognizer(engines, speechMode == .parakeet) else {
            switch engines.speechModel {
            case .unknown, .checking, .preparing:
                present(.notice("zclack is still loading its speech model…"), hideAfter: .seconds(3))
            default:
                present(.notice("Finish setup to start dictating."), hideAfter: .seconds(3))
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
                // Unpasted text stays until Copy, Dismiss or the next dictation that starts.
                if case .kept = panelState { break }
                present(.notice("Finishing the previous dictation…"), hideAfter: .milliseconds(1500))
            case .idle, .listening:
                if let failure = session.lastResult?.failure {
                    present(.notice(failure), hideAfter: .seconds(4))
                }
            }
            return
        }
        dictationFlags = (refined: recognizer.refines, aiCleanup: cleanup?.model != nil)
        // The first segment reaches the model seconds from now; loading is cheap once loaded.
        if cleanup?.model != nil { engines.checkAICleanup(prewarm: true) }
        present(.listening)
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
            _ = await session.stop(inserting: false)
            present(.notice("Microphone access is off. Allow zclack in Privacy & Security → Microphone."),
                    hideAfter: .seconds(5))
        }
    }

    func stopDictation() async {
        permissions.refresh()
        guard isDictating else { return }
        present(.finishing)
        guard let result = await session.stop() else {
            present(.hidden)
            return
        }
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

    /// Panel text for a microphone that ended the dictation (ADR-012).
    static func message(for interruption: CaptureInterruption) -> String {
        switch interruption {
        case .inputChanged: "The microphone changed; dictation stopped."
        case .inputLost: "The microphone was disconnected; dictation stopped."
        }
    }

    /// Shows how a finished dictation went: after a stop, or after the microphone ended it.
    private func show(_ result: DictationResult) {
        let reason = result.interruption.map(Self.message(for:))
        let lead = reason.map { $0 + " " } ?? ""
        switch result.outcome {
        case .pasted:
            if let reason {
                present(.notice(reason), hideAfter: .seconds(4))
            } else {
                present(.hidden)
            }
        case .copiedOnly:
            // PasteInserter copies instead of pasting without Accessibility, or when the
            // hotkey's modifiers were still held.
            permissions.refresh()
            let message: String
            if !permissions.accessibility {
                message = "Copied. Press ⌘V to paste. To paste automatically, allow zclack in Privacy & Security → "
                    + "Device Control and Data Access (Accessibility)."
            } else if reason != nil {
                // The microphone ended it: the hotkey may well still be held.
                message = "Copied. Press ⌘V to paste."
            } else {
                message = "Copied. Release the hotkey keys sooner to paste automatically. Press ⌘V to paste."
            }
            present(.kept(lead + message), hideAfter: .seconds(10))
        case .blockedBySecureInput:
            // Not on the clipboard either: keep it until Copy, Dismiss or the next dictation.
            present(.kept(lead + "Not inserted: a password field is active."))
        case nil:
            if let failure = result.failure {
                present(.notice("Dictation stopped: \(failure)"), hideAfter: .seconds(4))
            } else if let reason {
                present(.notice(reason), hideAfter: .seconds(4))
            } else {
                present(.hidden)
            }
        }
    }

    /// The dictation ended by itself while listening. After an engine failure the text heard so
    /// far was not inserted; after the microphone ended it, it was, as on a normal stop.
    private func pipelineEnded(_ result: DictationResult) {
        saveToHistory(result)
        if result.interruption != nil {
            show(result)
            return
        }
        var failure = result.failure ?? "unknown error"
        if failure.hasSuffix(".") { failure.removeLast() }
        if result.text.isEmpty {
            present(.notice("Dictation stopped: \(failure)"), hideAfter: .seconds(5))
        } else {
            present(.kept("Dictation stopped: \(failure). The text was not inserted."))
        }
    }

    /// Opens setup unprompted if it is still needed, but never during a dictation: activating
    /// zclack would take keyboard focus from the app being dictated into. Waits for the session
    /// to go idle instead.
    private func openSetupIfNeeded() {
        guard needsSetup, setupWindow?.isVisible != true else { return }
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

    private func present(_ state: PanelState, hideAfter delay: Duration? = nil) {
        hideTask?.cancel()
        hideTask = nil
        panelState = state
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
                self?.present(.hidden)
            }
        }
    }
}
