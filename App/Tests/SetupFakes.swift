import Foundation
import ServiceManagement
@preconcurrency import Speech
import Synchronization
import Testing
import ZclackAudio
import ZclackCore
@testable import Zclack

/// An `AppModel` for showing and drawing setup, with every real thing faked: no permission
/// prompt, microphone, pasteboard, login item, history folder, preferences domain, relaunch or
/// quit. The test sets what macOS "allows", and calls `cleanUp()` when it is done. `relaunching`
/// another world keeps its preferences and imported models, like the next launch.
@MainActor
final class SetupWorld {
    var microphone: Permissions.Microphone
    var paste: Bool
    /// `paste`, but only for apps the user chose (macOS 27.3).
    var onlyChosenApps: Bool
    let speech: ScriptedSpeechModel
    let engines: EngineHub
    let loginService = SetupLoginItem()
    private(set) var announcements: [String] = []
    private(set) var model: AppModel!
    private let suiteName: String
    private let historyFolder = FileManager.default.temporaryDirectory
        .appending(path: "zclack-setup-history-\(UUID().uuidString)/History.noindex")
    let modelStore: URL

    init(
        microphone: Permissions.Microphone = .granted,
        paste: Bool = true,
        speech: AssetInventory.Status = .installed,
        installed: Bool = true,
        hotkeyConflict: Bool = false,
        hearsText: Bool = false,
        onlyChosenApps: Bool = false,
        hasAppChoice: Bool = false,
        relaunching old: SetupWorld? = nil
    ) {
        suiteName = old?.suiteName ?? "dev.zclack.setup.\(UUID().uuidString)"
        modelStore = old?.modelStore ?? FileManager.default.temporaryDirectory
            .appending(path: "zclack-setup-models-\(UUID().uuidString)")
        self.microphone = microphone
        self.paste = paste
        self.onlyChosenApps = onlyChosenApps
        let speech = ScriptedSpeechModel(speech)
        self.speech = speech
        engines = EngineHub(
            modelRoot: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString),
            speechEngine: speech, aiAvailability: { .unavailable("Not in tests.") }, prewarmAI: {})
        let defaults = UserDefaults(suiteName: suiteName)!
        model = AppModel(
            defaults: defaults,
            engines: engines,
            // Imports go to a temporary folder: the app's real one is in the container the
            // owner's zclack uses.
            models: ModelLibrary(storeRoot: modelStore, defaults: defaults),
            permissions: Permissions(
                probe: { [unowned self] in
                    .init(microphone: self.microphone, accessibility: self.paste, onlyChosenApps: self.onlyChosenApps)
                },
                requestPostEventAccess: {}, showManualGrant: {}, hasAppChoice: hasAppChoice),
            capture: SilentCapture(),
            inserter: NoInserter(),
            makeRecognizer: hearsText ? Self.hearOneSentence : nil,
            makePanel: { _ in NoPanel() },
            history: HistoryStore(defaults: defaults, folder: historyFolder),
            loginItem: LoginItem(
                service: loginService,
                appURL: URL(filePath: installed ? "/Applications/Zclack.app" : "/tmp/build/Zclack.app")),
            makeSetupWindow: { _ in UnshownSetupWindow() },
            system: SystemCalls(
                shortcutConflict: { _ in hotkeyConflict },
                announce: { [unowned self] in self.announcements.append($0) },
                copy: { _ in },
                startNewInstance: { false },
                quit: {}))
        model.permissions.refresh()
        model.setup.update()
    }

    private static func hearOneSentence(_: EngineHub, _: Bool) -> (any DictationRecognizer)? { OneSentence() }

    /// Leaves unpasted text in the panel: the recognizer ends right after one sentence, which
    /// zclack treats as a failure. Needs `hearsText`.
    func leaveUnpastedText() async throws {
        model.startDictation()
        for _ in 0..<600 where !model.panel.hasUnpastedText { try await Task.sleep(for: .milliseconds(5)) }
        try #require(model.panel.hasUnpastedText)
    }

    func cleanUp() {
        UserDefaults().removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: historyFolder.deletingLastPathComponent())
        try? FileManager.default.removeItem(at: modelStore)
    }
}

/// Apple's speech model, set by the test. `installAssets` waits until `finishDownload()` or
/// `failDownload()`, so a download can be looked at while it runs; after `holdStatus()` or
/// `holdPrepare()` so can checking and loading, until `release()`.
final class ScriptedSpeechModel: SpeechModelEngine {
    struct Failure: LocalizedError {
        var errorDescription: String? { "The network connection was lost." }
    }

    private struct State {
        var status: AssetInventory.Status
        var installCalls = 0
        var failsPrepare = false
        var holdsStatus = false
        var holdsPrepare = false
        var held: [CheckedContinuation<Void, Never>] = []
        var download: CheckedContinuation<Void, any Error>?
    }

    private let state: Mutex<State>

    init(_ status: AssetInventory.Status) {
        state = Mutex(State(status: status))
    }

    var installCalls: Int { state.withLock { $0.installCalls } }
    var isDownloading: Bool { state.withLock { $0.download != nil } }
    func setStatus(_ status: AssetInventory.Status) { state.withLock { $0.status = status } }
    func failPrepare() { state.withLock { $0.failsPrepare = true } }
    func holdStatus() { state.withLock { $0.holdsStatus = true } }
    func holdPrepare() { state.withLock { $0.holdsPrepare = true } }

    func release() {
        let held = state.withLock { state in
            defer { state.held = [] }
            state.holdsStatus = false
            state.holdsPrepare = false
            return state.held
        }
        held.forEach { $0.resume() }
    }

    private func wait(while holds: @Sendable (State) -> Bool) async {
        await withCheckedContinuation { continuation in
            let resumeNow = state.withLock { state in
                if holds(state) {
                    state.held.append(continuation)
                    return false
                }
                return true
            }
            if resumeNow { continuation.resume() }
        }
    }

    func assetStatus() async -> AssetInventory.Status {
        await wait { $0.holdsStatus }
        return state.withLock { $0.status }
    }

    func prepare() async throws {
        await wait { $0.holdsPrepare }
        if state.withLock({ $0.failsPrepare }) { throw Failure() }
    }

    func reserveAssets() async throws {}

    func installAssets() async throws {
        try await withCheckedThrowingContinuation { continuation in
            state.withLock {
                $0.installCalls += 1
                $0.download = continuation
            }
        }
        setStatus(.installed)
    }

    func finishDownload() { takeDownload()?.resume() }
    func failDownload() { takeDownload()?.resume(throwing: Failure()) }

    private func takeDownload() -> CheckedContinuation<Void, any Error>? {
        state.withLock { state in
            defer { state.download = nil }
            return state.download
        }
    }
}

/// macOS's login-item registration, never the real one.
@MainActor
final class SetupLoginItem: LoginItemService {
    var status: SMAppService.Status = .notRegistered
    /// What registering leads to.
    var afterRegister: SMAppService.Status = .enabled
    var fails = false

    func register() throws {
        if fails { throw CocoaError(.featureUnsupported) }
        status = afterRegister
    }
    func unregister() throws { status = .notRegistered }
}

private final class SilentCapture: AudioCapture {
    var interruption: CaptureInterruption? { nil }
    func start() throws -> AsyncStream<AudioChunk> { AsyncStream { $0.finish() } }
    func stop() {}
    func prepare() {}
    func unprepare() {}
}

@MainActor
private final class NoInserter: TextInserter {
    let isSecureInputActive = false
    func insert(_ text: String) async -> InsertionOutcome { .copiedOnly }
}

/// Hears one sentence, whatever is said.
private struct OneSentence: DictationRecognizer {
    let refines = false
    func run(audio: AsyncStream<AudioChunk>, emit: @escaping @Sendable (TranscriptEvent) -> Void) async throws {
        let span = TimeSpan(start: 0, end: 1)
        let words = TimedTokenizer.words(from: [.init(text: "Hello.", span: span)], fallback: span)
        emit(.pass1(Pass1Result(text: "Hello.", words: words, span: span, isFinal: true)))
    }
}

@MainActor
private final class NoPanel: DictationPanelPresenting {
    func show(interactive: Bool) {}
    func hide() {}
}

/// Says it is showing once shown, without any window.
@MainActor
private final class UnshownSetupWindow: SetupWindowPresenting {
    private(set) var isVisible = false
    func show() { isVisible = true }
    func close() { isVisible = false }
    func setAside(_ aside: Bool) {}
}
