import Foundation
import Observation
import ZclackCore

/// Guided setup (ADR-018): what still needs doing, the window and its step, the consent to the
/// download of Apple's speech model, and Restart zclack.
@MainActor
@Observable
final class SetupModel {
    /// The step the window shows.
    private(set) var flow = SetupFlow(status: .init(microphone: false, speechModel: .working, paste: false))
    /// Setup has never been finished: it opens at launch.
    private(set) var isUnfinished: Bool
    /// Restart zclack couldn't start the new copy; cleared by the next try.
    private(set) var restartFailed = false
    static let restartFailure = "zclack couldn't restart. Quit it from the menu, then open it again."
    /// Open System Settings was clicked on the paste step.
    private(set) var openedPasteSettings = false
    /// Restart zclack was clicked and the new copy is starting.
    @ObservationIgnored private(set) var isRelaunching = false

    /// Builds the window; set by the owner.
    @ObservationIgnored var makeWindow: @MainActor () -> (any SetupWindowPresenting)? = { nil }

    private let defaults: UserDefaults
    private let permissions: Permissions
    private let engines: EngineHub
    private let session: DictationSession
    private let hotkey: HotkeyModel
    private let panel: PanelModel
    private let system: SystemCalls
    @ObservationIgnored private var window: (any SetupWindowPresenting)?
    /// Setup opens by itself at most once per launch, and not after the user has seen it.
    @ObservationIgnored private var hasOpened = false
    /// Setup waits for a dictation to end before it opens by itself.
    @ObservationIgnored private var isDeferred = false
    /// Download was clicked in the open window.
    @ObservationIgnored private var agreedToDownload = false
    private static let finishedKey = "setupFinished"
    private static let stepKey = "setupStepAfterRestart"

    init(
        defaults: UserDefaults, permissions: Permissions, engines: EngineHub, session: DictationSession,
        hotkey: HotkeyModel, panel: PanelModel, system: SystemCalls
    ) {
        self.defaults = defaults
        self.permissions = permissions
        self.engines = engines
        self.session = session
        self.hotkey = hotkey
        self.panel = panel
        self.system = system
        isUnfinished = !defaults.bool(forKey: Self.finishedKey)
    }

    // MARK: What needs doing

    /// Something only the user can fix keeps zclack from dictating. Accessibility is not one of
    /// them: without it zclack copies the text instead of pasting it.
    var isNeeded: Bool {
        permissions.microphone != .granted || speechModelNeedsSetup
    }

    var speechModelNeedsSetup: Bool {
        switch engines.speechModel {
        case .needsDownload, .unsupported, .failed: true
        default: false
        }
    }

    var shouldOpen: Bool { isNeeded || isUnfinished }

    var status: SetupFlow.Status {
        SetupFlow.Status(
            microphone: permissions.microphone == .granted,
            speechModel: speechModel,
            paste: permissions.accessibility,
            onlyChosenApps: permissions.onlyChosenApps)
    }

    private var speechModel: SetupFlow.SpeechModel {
        switch engines.speechModel {
        case .ready: .ready
        case .unknown, .checking, .preparing: .working
        case .needsDownload, .downloading, .unsupported, .failed: .needsUser
        }
    }

    // MARK: The window

    /// Back from the Restart button: carry on there. Otherwise open setup if it has never
    /// been finished or a permission is missing; no need to wait for the engines.
    func openAtLaunch() {
        if let step = takeRememberedStep() {
            show(resuming: step)
        } else {
            openIfNeeded()
        }
    }

    /// Opens setup unprompted if it is still needed, at most once per launch, and never during a
    /// dictation: activating zclack would take keyboard focus from the app being dictated into.
    /// Waits for the session to go idle instead.
    func openIfNeeded() {
        guard shouldOpen, !hasOpened else { return }
        guard session.phase == .idle else {
            guard !isDeferred else { return }
            isDeferred = true
            withObservationTracking {
                _ = session.phase
            } onChange: { [weak self] in
                Task { @MainActor in
                    self?.isDeferred = false
                    self?.openIfNeeded()
                }
            }
            return
        }
        show()
    }

    /// Settings' Allow… and Run Setup Again…: unlike the menu and the hotkey, they also move an
    /// open window to the first step that needs doing, such as a paste step skipped earlier.
    func runAgain() {
        permissions.refresh()
        if window?.isVisible == true {
            // A rebuilt setup starts without the consent to download, like a newly opened one.
            agreedToDownload = false
            move(to: SetupFlow(status: status, resuming: flow.pasteStillOff ? .paste : nil))
        }
        show()
    }

    /// Opens setup at the first step that still needs doing, or brings it forward. An open
    /// window keeps its step, and with it a skipped paste step.
    func show(resuming step: SetupFlow.Step? = nil) {
        permissions.refresh()
        hasOpened = true
        if window?.isVisible != true {
            flow = SetupFlow(status: status, resuming: step)
            agreedToDownload = false
            openedPasteSettings = false
        }
        if window == nil { window = makeWindow() }
        window?.show()
    }

    func finish() {
        isUnfinished = false
        defaults.set(true, forKey: Self.finishedKey)
        window?.close()
    }

    // MARK: Its steps

    /// A permission or the speech model changed while setup is open. Assigns only changes, so
    /// polling does not redraw the views that read the step.
    func update() {
        var updated = flow
        updated.update(status)
        move(to: updated)
    }

    func skipPaste() {
        var updated = flow
        updated.skipPaste(status)
        move(to: updated)
    }

    /// The step can change while the user is looking at the window, so VoiceOver is told. Not
    /// during a dictation: the microphone would pick up the announcement.
    private func move(to updated: SetupFlow) {
        guard updated != flow else { return }
        let isNewStep = updated.step != flow.step
        let isNewlyAllowed = updated.onlyChosenApps && !flow.onlyChosenApps
        flow = updated
        if isNewStep { window?.setAside(false) }
        guard window?.isVisible == true, session.phase == .idle else { return }
        if isNewStep {
            system.announce("Step \(updated.step.number) of \(SetupFlow.Step.allCases.count): \(updated.step.title)")
        } else if isNewlyAllowed {
            system.announce("zclack may paste into the apps you chose.")
        }
    }

    /// The Download button: the click is the user's consent to the download.
    func downloadSpeechModel() async {
        agreedToDownload = true
        await engines.downloadSpeechModel()
    }

    /// The Try Again button. Goes on to download again only if the user clicked Download in
    /// this window: without that click nothing is downloaded.
    func retrySpeechModel() async {
        await engines.prepareSpeechModel()
        if agreedToDownload, engines.speechModel == .needsDownload {
            await engines.downloadSpeechModel()
        }
    }

    /// Open System Settings on the paste step. The window moves aside and stays above
    /// System Settings, so its steps can be followed there.
    func openPasteSettings() {
        openedPasteSettings = true
        window?.setAside(true)
        permissions.requestAccessibility()
    }

    // MARK: Restart zclack

    /// Kept in preferences because macOS ignores launch arguments from a sandboxed app.
    func rememberStep(_ step: SetupFlow.Step) { defaults.set(step.rawValue, forKey: Self.stepKey) }

    func takeRememberedStep() -> SetupFlow.Step? {
        defer { defaults.removeObject(forKey: Self.stepKey) }
        return defaults.string(forKey: Self.stepKey).flatMap(SetupFlow.Step.init(rawValue:))
    }

    /// Not during a dictation, and not while the panel holds unpasted text: a restart loses both.
    var canRelaunch: Bool { session.phase == .idle && !panel.hasUnpastedText }

    /// Starts a fresh zclack and quits this one, for when macOS doesn't tell this copy that the
    /// paste permission changed (seen on 2026-11-30, not on 2026-12-22). Setup reopens at its
    /// step.
    func relaunch() {
        guard !isRelaunching, canRelaunch else { return }
        isRelaunching = true
        restartFailed = false
        rememberStep(flow.step)
        // Both copies run for a moment: the new one must find the hotkey free.
        let hadHotkey = hotkey.isActive
        hotkey.deactivate()
        Task {
            if await system.startNewInstance() {
                system.quit()
            } else {
                _ = takeRememberedStep() // the next ordinary launch must not resume it
                if hadHotkey { hotkey.activate() }
                isRelaunching = false
                restartFailed = true
                system.announce(Self.restartFailure)
            }
        }
    }
}
