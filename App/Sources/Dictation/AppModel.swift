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
    let permissions: Permissions
    let session: DictationSession
    @ObservationIgnored private let capture: any AudioCapture
    let shortcut = HotkeyCenter.Shortcut.defaultDictation
    private(set) var panelState: PanelState = .hidden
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
            // Turned on: load Apple Intelligence's model now, if it is available.
            if aiCleanup, !oldValue { engines.checkAICleanup(prewarm: true) }
        }
    }

    private let defaults: UserDefaults
    @ObservationIgnored private let makeAICleaner: @MainActor () -> any TextCleaner
    @ObservationIgnored private var gesture: HotkeyGesture
    private let hotkeys = HotkeyCenter()
    @ObservationIgnored private let makeRecognizer: @MainActor (EngineHub) -> (any DictationRecognizer)?
    @ObservationIgnored private let makePanel: @MainActor (AppModel) -> any DictationPanelPresenting
    @ObservationIgnored private var panel: (any DictationPanelPresenting)?
    @ObservationIgnored private var setupWindow: SetupWindowController?
    @ObservationIgnored private var hideTask: Task<Void, Never>?
    @ObservationIgnored private var setupDeferred = false
    @ObservationIgnored private var activeObserver: (any NSObjectProtocol)?
    private static let modeKey = "hotkeyMode"
    private static let cleanupRulesKey = "cleanupRules"
    private static let aiCleanupKey = "aiCleanup"

    /// The defaults are the app's production wiring; tests pass fakes.
    init(
        defaults: UserDefaults = .standard,
        engines: EngineHub? = nil,
        permissions: Permissions? = nil,
        capture: (any AudioCapture)? = nil,
        inserter: (any TextInserter)? = nil,
        stopDeadline: Duration = .milliseconds(1500),
        makeRecognizer: (@MainActor (EngineHub) -> (any DictationRecognizer)?)? = nil,
        makePanel: (@MainActor (AppModel) -> any DictationPanelPresenting)? = nil,
        makeAICleaner: (@MainActor () -> any TextCleaner)? = nil
    ) {
        self.defaults = defaults
        self.engines = engines ?? EngineHub()
        self.permissions = permissions ?? Permissions()
        let mode = HotkeyMode(rawValue: defaults.string(forKey: Self.modeKey) ?? "") ?? .holdToTalk
        hotkeyMode = mode
        cleanupRules = defaults.object(forKey: Self.cleanupRulesKey) as? Bool ?? true
        aiCleanup = defaults.object(forKey: Self.aiCleanupKey) as? Bool ?? true
        self.makeAICleaner = makeAICleaner ?? { AppleIntelligenceCleaner() }
        gesture = HotkeyGesture(mode: mode)
        let capture = capture ?? MicrophoneSource()
        self.capture = capture
        session = DictationSession(
            capture: capture, inserter: inserter ?? PasteInserter(), stopDeadline: stopDeadline)
        self.makeRecognizer = makeRecognizer ?? { $0.makeRecognizer() }
        self.makePanel = makePanel ?? { PanelController(model: $0) }
        session.onUnexpectedEnd = { [weak self] result in self?.pipelineEnded(result) }
        session.onMicrophoneEnded = { [weak self] _ in self?.present(.finishing) }
    }

    /// Launch work: hotkey, permission check, engine warm-up, setup window if needed. Not called
    /// while hosting tests.
    func launch() {
        hotkeys.onPress = { [weak self] in self?.hotkeyPressed() }
        hotkeys.onRelease = { [weak self] in self?.hotkeyReleased() }
        do {
            try hotkeys.register(shortcut)
            if HotkeyCenter.systemShortcutConflict(for: shortcut) {
                hotkeyWarning = "\(shortcut.display) is also macOS's \"Select next source in Input menu\" shortcut. "
                    + "Turn that off in System Settings → Keyboard → Keyboard Shortcuts → Input Sources."
            }
        } catch {
            hotkeyError = String(describing: error)
        }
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
            }
        }
        permissions.refresh()
        prepareMicrophone()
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
        // Parakeet's first load takes up to 20 s; dictation works without it meanwhile.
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
        if hotkeyError != nil { return "Hotkey \(shortcut.display) unavailable" }
        switch engines.speechModel {
        case .unknown, .checking, .preparing: return "Loading speech model…"
        case .downloading: return "Downloading Apple's speech model…"
        case .needsDownload, .unsupported, .failed: return "Setup needed"
        case .ready: break
        }
        if permissions.microphone != .granted { return "Setup needed" }
        if hotkeyWarning != nil { return "Hotkey also used by macOS input sources" }
        if !permissions.accessibility { return "Ready, copy-only: allow Accessibility to paste automatically" }
        switch engines.refinement {
        case .notStarted, .preparing: return "Ready (Parakeet still loading)"
        case .unavailable: return "Ready, basic accuracy (Parakeet unavailable)"
        case .ready:
            return hotkeyMode == .holdToTalk
                ? "Ready: hold \(shortcut.display) to dictate"
                : "Ready: press \(shortcut.display) to dictate"
        }
    }

    /// Whether Parakeet refines the current dictation, for the panel header. Parakeet's first
    /// load takes about 20 s; dictations started before then use Apple's model alone.
    var refinementNote: String {
        if session.isRefining { return "refined by Parakeet" }
        switch engines.refinement {
        case .notStarted, .preparing: return "Apple only (Parakeet loading)"
        case .unavailable: return "Apple only (Parakeet unavailable)"
        case .ready: return "Apple only (Parakeet ready next time)"
        }
    }

    /// True while a panel message is waiting to hide itself.
    var hasPendingAutoHide: Bool { hideTask != nil }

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
        hotkeyMode == .holdToTalk && hotkeyHeld ? "or release \(shortcut.display)" : "or press \(shortcut.display)"
    }

    func showSetup() {
        if setupWindow == nil { setupWindow = SetupWindowController(model: self) }
        setupWindow?.show()
    }

    func recheck() {
        permissions.refresh()
        checkAICleanup()
        Task { await engines.prepare() }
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
    /// when AI cleanup is on.
    func checkAICleanup() {
        engines.checkAICleanup(prewarm: aiCleanup)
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
        // Audio before the microphone starts is lost, so a grant already known is trusted here
        // and re-read once the microphone is on (each read takes about 16 ms, ADR-012).
        let knownGranted = permissions.microphone == .granted
        if !knownGranted { permissions.refreshMicrophone() }
        guard permissions.microphone == .granted else {
            showSetup()
            return
        }
        guard let recognizer = makeRecognizer(engines) else {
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
        guard session.start(with: recognizer, cleanup: cleanup) else {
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
