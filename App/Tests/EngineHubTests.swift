import AppleSpeechEngine
import FluidAudioEngine
import Foundation
@preconcurrency import Speech
import Testing
@testable import Zclack

/// Opens once; every waiter before or after resumes.
private actor Gate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        waiters.forEach { $0.resume() }
        waiters = []
    }
}

private struct FakeFailure: Error {}

/// Apple's speech model, scripted.
private actor FakeSpeechEngine: SpeechModelEngine {
    /// Returned in order by `assetStatus()`; the last one repeats.
    var statuses: [AssetInventory.Status]
    var prepareGate: Gate?
    var installGate: Gate?
    var failPrepareAfterFirst = false
    private(set) var statusCalls = 0
    private(set) var prepareCalls = 0
    private(set) var installCalls = 0
    private(set) var reserveCalls = 0

    init(statuses: [AssetInventory.Status]) {
        self.statuses = statuses
    }

    func configure(prepareGate: Gate? = nil, installGate: Gate? = nil, failPrepareAfterFirst: Bool = false) {
        self.prepareGate = prepareGate
        self.installGate = installGate
        self.failPrepareAfterFirst = failPrepareAfterFirst
    }

    func setStatuses(_ statuses: [AssetInventory.Status]) {
        self.statuses = statuses
    }

    func assetStatus() async -> AssetInventory.Status {
        statusCalls += 1
        return statuses.count > 1 ? statuses.removeFirst() : statuses[0]
    }

    func prepare() async throws {
        prepareCalls += 1
        let failing = failPrepareAfterFirst && prepareCalls > 1
        if let prepareGate { await prepareGate.wait() }
        if failing { throw FakeFailure() }
    }

    func installAssets() async throws {
        installCalls += 1
        if let installGate { await installGate.wait() }
        statuses = [.installed]
    }

    func reserveAssets() async throws {
        reserveCalls += 1
        throw FakeFailure() // best-effort: must not affect preparation
    }
}

@MainActor
@Suite struct EngineHubTests {
    private let missingRoot = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    private func hub(_ engine: FakeSpeechEngine, poll: Duration = .milliseconds(10)) -> EngineHub {
        EngineHub(modelRoot: missingRoot, speechEngine: engine, statusPollInterval: poll)
    }

    /// Lets other main-actor tasks run until `condition` holds (or about 2 s pass).
    private func eventually(_ condition: () async -> Bool) async -> Bool {
        for _ in 0..<200 {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return await condition()
    }

    @Test func noRecognizerUntilTheSpeechModelIsReady() {
        let hub = EngineHub(modelRoot: FileManager.default.temporaryDirectory)
        #expect(hub.speechModel == .unknown)
        #expect(!hub.canDictate)
        #expect(hub.makeRecognizer() == nil)
    }

    @Test func installedModelIsReservedPreparedAndReady() async {
        let engine = FakeSpeechEngine(statuses: [.installed])
        let hub = hub(engine)
        await hub.prepareSpeechModel()
        #expect(hub.speechModel == .ready)
        #expect(hub.canDictate)
        #expect(hub.makeRecognizer()?.refines == false) // Parakeet is missing here
        #expect(hub.makeRecognizer(refining: false)?.refines == false)
        #expect(await engine.reserveCalls == 1)
    }

    @Test func concurrentPreparesShareOneRun() async {
        let engine = FakeSpeechEngine(statuses: [.installed])
        let gate = Gate()
        await engine.configure(prepareGate: gate)
        let hub = hub(engine)
        let first = Task { await hub.prepareSpeechModel() }
        let second = Task { await hub.prepare() }
        let third = Task { await hub.prepareSpeechModel() }
        #expect(await eventually { await engine.prepareCalls == 1 })
        try? await Task.sleep(for: .milliseconds(50))
        await gate.open()
        await first.value
        await second.value
        await third.value
        #expect(await engine.prepareCalls == 1)
        #expect(await engine.statusCalls == 1)
        #expect(hub.speechModel == .ready)
    }

    @Test func reCheckFromReadyStaysReady() async {
        let engine = FakeSpeechEngine(statuses: [.installed])
        await engine.configure(failPrepareAfterFirst: true)
        let hub = hub(engine)
        await hub.prepareSpeechModel()
        #expect(hub.speechModel == .ready)

        // macOS reporting something else later must not take a loaded model away.
        await engine.setStatuses([.supported])
        let recheck = Task { await hub.prepare() }
        for _ in 0..<20 {
            #expect(hub.canDictate)
            await Task.yield()
        }
        await recheck.value
        #expect(hub.speechModel == .ready)
        #expect(hub.canDictate)
    }

    @Test func aFailingSecondPrepareCannotOverrideSuccess() async {
        let engine = FakeSpeechEngine(statuses: [.installed])
        await engine.configure(failPrepareAfterFirst: true)
        let hub = hub(engine)
        await hub.prepareSpeechModel()
        await hub.prepareSpeechModel()
        await hub.downloadSpeechModel()
        #expect(hub.speechModel == .ready)
        #expect(await engine.installCalls == 0)
    }

    @Test func doubleDownloadInstallsOnce() async {
        let engine = FakeSpeechEngine(statuses: [.supported])
        let gate = Gate()
        await engine.configure(installGate: gate)
        let hub = hub(engine)
        await hub.prepareSpeechModel()
        #expect(hub.speechModel == .needsDownload)

        let first = Task { await hub.downloadSpeechModel() }
        #expect(await eventually { await engine.installCalls == 1 })
        #expect(hub.speechModel == .downloading)
        await hub.downloadSpeechModel() // ignored: returns at once
        let recheck = Task { await hub.prepareSpeechModel() } // waits for the download
        await gate.open()
        await first.value
        await recheck.value
        #expect(await engine.installCalls == 1)
        #expect(await engine.prepareCalls == 1)
        #expect(hub.speechModel == .ready)
    }

    @Test func pollsWhileMacOSDownloadsOnItsOwn() async {
        let engine = FakeSpeechEngine(statuses: [.downloading, .downloading, .installed])
        let hub = hub(engine)
        let task = Task { await hub.prepareSpeechModel() }
        #expect(await eventually { hub.speechModel == .downloading })
        await task.value
        #expect(hub.speechModel == .ready)
        #expect(await engine.statusCalls == 3)
    }

    @Test func appleErrorsReadAsSentences() {
        #expect(EngineHub.userMessage(for: AppleSpeechError.unsupportedLocale("en-US"))
            == "English isn't supported by Apple's on-device speech model on this Mac.")
        #expect(EngineHub.userMessage(for: AppleSpeechError.assetsNotInstalled) == "Apple's speech model isn't installed.")
        #expect(EngineHub.userMessage(for: AppleSpeechError.unavailable)
            == "Apple's on-device speech recognition isn't available on this Mac.")
        #expect(EngineHub.userMessage(for: AppleSpeechError.noCompatibleAudioFormat) == "No compatible audio format.")
        let nsError = NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "Disk is full."])
        #expect(EngineHub.userMessage(for: nsError) == "Disk is full.")
    }

    @Test func missingParakeetMakesRefinementUnavailableEvenWhenSileroLoads() async throws {
        let bundledVAD = FluidModelPaths.vadDirectory(ModelLocation.root)
        try #require(FileManager.default.fileExists(atPath: bundledVAD.path), "Silero is not staged in the app bundle")
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let vad = FluidModelPaths.vadDirectory(root)
        try FileManager.default.createDirectory(at: vad.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: bundledVAD, to: vad)
        try await SileroUtteranceDetector(modelRoot: root).prepare() // Silero alone loads from this root

        let hub = EngineHub(modelRoot: root, speechEngine: FakeSpeechEngine(statuses: [.installed]))
        await hub.prepareRefinement()
        guard case .unavailable = hub.refinement else {
            Issue.record("expected unavailable, got \(hub.refinement)")
            return
        }
    }

    @Test func aiCleanupAvailabilityIsReported() {
        let off = EngineHub(modelRoot: missingRoot,
                            aiAvailability: { .unavailable("Apple Intelligence is turned off in System Settings.") })
        off.checkAICleanup(prewarm: false)
        #expect(off.aiCleanup == .unavailable("Apple Intelligence is turned off in System Settings."))
        let on = EngineHub(modelRoot: missingRoot, aiAvailability: { .available })
        on.checkAICleanup(prewarm: false)
        #expect(on.aiCleanup == .available)
    }

    @Test func aiCleanupPrewarmsOnlyWhenAskedAndAvailable() {
        var prewarms = 0
        let on = EngineHub(modelRoot: missingRoot, aiAvailability: { .available }, prewarmAI: { prewarms += 1 })
        on.checkAICleanup(prewarm: false)
        #expect(prewarms == 0)
        on.checkAICleanup(prewarm: true)
        #expect(prewarms == 1)

        let off = EngineHub(modelRoot: missingRoot, aiAvailability: { .unavailable("off") }, prewarmAI: { prewarms += 1 })
        off.checkAICleanup(prewarm: true)
        #expect(prewarms == 1)
    }

    @Test func aiCleanupSetupRowFollowsTheSettings() {
        let available = EngineHub.AICleanup.available
        #expect(available.setupDone(enabled: true))
        #expect(available.setupDetail(enabled: true, cleanupRules: true)
            == "Apple Intelligence tidies false starts and restarts, on this Mac.")
        #expect(!available.setupDone(enabled: false))
        #expect(available.setupDetail(enabled: false, cleanupRules: true)
            == "Available. Turn on AI Cleanup in the menu to use it.")

        let off = EngineHub.AICleanup.unavailable("Apple Intelligence is turned off in System Settings.")
        #expect(!off.setupDone(enabled: true))
        #expect(off.setupDetail(enabled: true, cleanupRules: true)
            == "Apple Intelligence is turned off in System Settings. Dictation still works; zclack uses its cleanup rules.")
        #expect(off.setupDetail(enabled: true, cleanupRules: false)
            == "Apple Intelligence is turned off in System Settings. Dictation still works.")
        #expect(EngineHub.AICleanup.unknown.setupDetail(enabled: true, cleanupRules: true) == "Checking…")
    }
}
