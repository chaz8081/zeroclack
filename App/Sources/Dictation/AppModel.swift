import AppKit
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

    let engines = EngineHub()
    let permissions = Permissions()
    let session: DictationSession
    let shortcut = HotkeyCenter.Shortcut.defaultDictation
    private(set) var panelState: PanelState = .hidden
    private(set) var hotkeyError: String?
    var hotkeyMode: HotkeyMode {
        didSet {
            gesture.mode = hotkeyMode
            defaults.set(hotkeyMode.rawValue, forKey: Self.modeKey)
        }
    }

    private let defaults: UserDefaults
    @ObservationIgnored private var gesture: HotkeyGesture
    private let hotkeys = HotkeyCenter()
    @ObservationIgnored private var panel: PanelController?
    @ObservationIgnored private var setupWindow: SetupWindowController?
    @ObservationIgnored private var hideTask: Task<Void, Never>?
    private static let modeKey = "hotkeyMode"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let mode = HotkeyMode(rawValue: defaults.string(forKey: Self.modeKey) ?? "") ?? .holdToTalk
        hotkeyMode = mode
        gesture = HotkeyGesture(mode: mode)
        session = DictationSession(capture: MicrophoneSource(), inserter: PasteInserter())
        session.onUnexpectedEnd = { [weak self] result in
            self?.present(.notice("Dictation stopped: \(result.failure ?? "unknown error")"), hideAfter: .seconds(5))
        }
    }

    /// Launch work: hotkey, permission check, engine warm-up, setup window if needed.
    func launch() {
        hotkeys.onPress = { [weak self] in self?.hotkeyPressed() }
        hotkeys.onRelease = { [weak self] in self?.hotkeyReleased() }
        do {
            try hotkeys.register(shortcut)
        } catch {
            hotkeyError = String(describing: error)
        }
        permissions.refresh()
        Task {
            await engines.prepare()
            if needsSetup { showSetup() }
        }
    }

    var isDictating: Bool { session.phase == .listening }

    var needsSetup: Bool {
        if permissions.microphone != .granted || !permissions.accessibility { return true }
        switch engines.speechModel {
        case .needsDownload, .unsupported, .failed: return true
        default: return false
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
        switch engines.refinement {
        case .notStarted, .preparing: return "Ready (Parakeet still loading)"
        case .unavailable: return "Ready, basic accuracy (Parakeet unavailable)"
        case .ready:
            return hotkeyMode == .holdToTalk
                ? "Ready: hold \(shortcut.display) to dictate"
                : "Ready: press \(shortcut.display) to dictate"
        }
    }

    // MARK: Actions

    func hotkeyPressed() {
        if let action = gesture.pressed(isDictating: isDictating) { perform(action) }
    }

    func hotkeyReleased() {
        if let action = gesture.released(isDictating: isDictating) { perform(action) }
    }

    func toggleFromMenu() {
        perform(isDictating ? .stop : .start)
    }

    func showSetup() {
        if setupWindow == nil { setupWindow = SetupWindowController(model: self) }
        setupWindow?.show()
    }

    func recheck() {
        permissions.refresh()
        Task { await engines.prepare() }
    }

    func copyLastText() {
        let text = session.lastResult?.text ?? session.snapshot.text
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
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

    private func startDictation() {
        permissions.refresh()
        guard permissions.microphone == .granted else {
            showSetup()
            return
        }
        guard let recognizer = engines.makeRecognizer() else {
            switch engines.speechModel {
            case .unknown, .checking, .preparing:
                present(.notice("zclack is still loading its speech model…"), hideAfter: .seconds(3))
            default:
                present(.notice("Finish setup to start dictating."), hideAfter: .seconds(3))
                showSetup()
            }
            return
        }
        guard session.start(with: recognizer) else {
            if session.phase == .draining {
                present(.notice("Finishing the previous dictation…"), hideAfter: .seconds(2))
            } else if let failure = session.lastResult?.failure {
                present(.notice(failure), hideAfter: .seconds(4))
            }
            return
        }
        present(.listening)
    }

    private func stopDictation() async {
        guard isDictating else { return }
        panelState = .finishing
        guard let result = await session.stop() else { return }
        switch result.outcome {
        case .pasted:
            present(.hidden)
        case .copiedOnly:
            present(.kept("Copied. Press ⌘V to paste. To paste automatically, allow zclack in Accessibility settings."),
                    hideAfter: .seconds(10))
        case .blockedBySecureInput:
            present(.kept("Not inserted: a password field is active."), hideAfter: .seconds(10))
        case nil:
            if let failure = result.failure {
                present(.notice("Dictation stopped: \(failure)"), hideAfter: .seconds(4))
            } else {
                present(.hidden)
            }
        }
    }

    private func present(_ state: PanelState, hideAfter delay: Duration? = nil) {
        hideTask?.cancel()
        panelState = state
        if panel == nil { panel = PanelController(model: self) }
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
