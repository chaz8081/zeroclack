import Foundation
import ServiceManagement
@preconcurrency import Speech
import Synchronization
import ZclackAudio
import ZclackCore
@testable import Zclack

/// An `AppModel` for showing and drawing setup, with every real thing faked: no permission
/// prompt, microphone, pasteboard, login item, history folder, preferences domain, relaunch or
/// quit. The test sets what macOS "allows", and calls `cleanUp()` when it is done.
@MainActor
final class SetupWorld {
    var microphone: Permissions.Microphone
    var paste: Bool
    let speech: ScriptedSpeechModel
    let engines: EngineHub
    let loginService = SetupLoginItem()
    private(set) var announcements: [String] = []
    private(set) var model: AppModel!
    private let suiteName = "dev.zclack.setup.\(UUID().uuidString)"
    private let historyFolder = FileManager.default.temporaryDirectory
        .appending(path: "zclack-setup-history-\(UUID().uuidString)/History.noindex")

    init(
        microphone: Permissions.Microphone = .granted,
        paste: Bool = true,
        speech: AssetInventory.Status = .installed,
        installed: Bool = true,
        hotkeyConflict: Bool = false
    ) {
        self.microphone = microphone
        self.paste = paste
        let speech = ScriptedSpeechModel(speech)
        self.speech = speech
        engines = EngineHub(
            modelRoot: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString),
            speechEngine: speech, aiAvailability: { .unavailable("Not in tests.") }, prewarmAI: {})
        let defaults = UserDefaults(suiteName: suiteName)!
        model = AppModel(
            defaults: defaults,
            engines: engines,
            permissions: Permissions(
                probe: { [unowned self] in .init(microphone: self.microphone, accessibility: self.paste) },
                requestPostEventAccess: {}, showManualGrant: {}),
            capture: SilentCapture(),
            inserter: NoInserter(),
            makePanel: { _ in NoPanel() },
            systemShortcutConflict: { _ in hotkeyConflict },
            history: HistoryStore(defaults: defaults, folder: historyFolder),
            announce: { [unowned self] in self.announcements.append($0) },
            copy: { _ in },
            loginItem: LoginItem(
                service: loginService,
                appURL: URL(filePath: installed ? "/Applications/Zclack.app" : "/tmp/build/Zclack.app")),
            makeSetupWindow: { _ in UnshownSetupWindow() },
            startNewInstance: { false },
            quit: {})
        model.permissions.refresh()
        model.updateSetup()
    }

    func cleanUp() {
        UserDefaults().removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: historyFolder.deletingLastPathComponent())
    }
}

/// Apple's speech model, set by the test. `installAssets` waits until `finishDownload()` or
/// `failDownload()`, so a download can be looked at while it runs.
final class ScriptedSpeechModel: SpeechModelEngine {
    struct Failure: LocalizedError {
        var errorDescription: String? { "The network connection was lost." }
    }

    private let status: Mutex<AssetInventory.Status>
    private let download = Mutex<CheckedContinuation<Void, any Error>?>(nil)

    init(_ status: AssetInventory.Status) {
        self.status = Mutex(status)
    }

    func assetStatus() async -> AssetInventory.Status { status.withLock { $0 } }
    func prepare() async throws {}
    func reserveAssets() async throws {}

    func installAssets() async throws {
        try await withCheckedThrowingContinuation { continuation in
            download.withLock { $0 = continuation }
        }
        status.withLock { $0 = .installed }
    }

    func finishDownload() { take()?.resume() }
    func failDownload() { take()?.resume(throwing: Failure()) }

    private func take() -> CheckedContinuation<Void, any Error>? {
        download.withLock { waiting in
            defer { waiting = nil }
            return waiting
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
    func insert(_ text: String) async -> InsertionOutcome { .copiedOnly }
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
}
