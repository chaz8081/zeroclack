import AppleIntelligenceEngine
import AppleSpeechEngine
import FluidAudioEngine
import Foundation
import Observation
import Speech
import ZclackCore

/// Owns the speech engines: warms them up at launch, asks macOS for Apple's model only after
/// the user agrees, and builds each dictation's pipeline (ADR-008 pipeline B, or pipeline A
/// while Parakeet is not ready or unavailable).
@MainActor
@Observable
final class EngineHub {
    enum SpeechModel: Equatable {
        case unknown, checking, needsDownload, downloading, unsupported, preparing, ready
        case failed(String)
    }

    enum Refinement: Equatable {
        case notStarted, preparing, ready
        case unavailable(String)
    }

    enum AICleanup: Equatable {
        case unknown, available
        case unavailable(String)
        var isAvailable: Bool { self == .available }
    }

    private(set) var speechModel: SpeechModel = .unknown
    private(set) var refinement: Refinement = .notStarted
    private(set) var aiCleanup: AICleanup = .unknown
    private let aiAvailability: @Sendable () -> AppleIntelligenceCleaner.Availability
    /// Loads Apple Intelligence's model: `AppleIntelligenceCleaner.prewarm` except in tests.
    private let prewarmAI: @MainActor () -> Void

    /// Pass 1 of every pipeline.
    private let apple = AppleStreamingRecognizer()
    /// Apple's model status and setup: `apple` itself except in tests.
    private let speechEngine: any SpeechModelEngine
    private let statusPollInterval: Duration
    private let log: ErrorLog
    private let minSilence: TimeInterval
    /// Where Parakeet and Silero load from: the app bundle, or verified imported copies (ADR-016).
    private(set) var modelRoots: ModelRoots
    private var detector: SileroUtteranceDetector
    private var parakeet: ParakeetSegmentRecognizer
    /// Bumped when the model roots change, so a load of the old models can't mark the new ones ready.
    private var refinementGeneration = 0
    /// The one speech-model check in flight; concurrent callers await it.
    private var speechTask: Task<Void, Never>?
    private var downloadTask: Task<Void, Never>?

    /// The model root (the folder that contains `Models/`) of each refinement model.
    struct ModelRoots: Equatable {
        /// Parakeet (pass 2).
        var speech: URL
        /// Silero VAD.
        var voiceActivity: URL

        init(speech: URL, voiceActivity: URL) {
            self.speech = speech
            self.voiceActivity = voiceActivity
        }

        init(both root: URL) {
            self.init(speech: root, voiceActivity: root)
        }
    }

    convenience init(
        modelRoot: URL = ModelLocation.root,
        minSilence: TimeInterval = SileroUtteranceDetector.defaultMinSilence,
        speechEngine: (any SpeechModelEngine)? = nil,
        statusPollInterval: Duration = .seconds(5),
        aiAvailability: (@Sendable () -> AppleIntelligenceCleaner.Availability)? = nil,
        prewarmAI: (@MainActor () -> Void)? = nil,
        log: ErrorLog = .shared
    ) {
        self.init(modelRoots: ModelRoots(both: modelRoot), minSilence: minSilence, speechEngine: speechEngine,
                  statusPollInterval: statusPollInterval, aiAvailability: aiAvailability, prewarmAI: prewarmAI,
                  log: log)
    }

    init(
        modelRoots: ModelRoots,
        minSilence: TimeInterval = SileroUtteranceDetector.defaultMinSilence,
        speechEngine: (any SpeechModelEngine)? = nil,
        statusPollInterval: Duration = .seconds(5),
        aiAvailability: (@Sendable () -> AppleIntelligenceCleaner.Availability)? = nil,
        prewarmAI: (@MainActor () -> Void)? = nil,
        log: ErrorLog = .shared
    ) {
        self.log = log
        self.modelRoots = modelRoots
        self.minSilence = minSilence
        detector = SileroUtteranceDetector(modelRoot: modelRoots.voiceActivity, minSilence: minSilence)
        parakeet = ParakeetSegmentRecognizer(modelRoot: modelRoots.speech)
        self.speechEngine = speechEngine ?? apple
        self.statusPollInterval = statusPollInterval
        self.aiAvailability = aiAvailability ?? { AppleIntelligenceCleaner.availability }
        self.prewarmAI = prewarmAI ?? { AppleIntelligenceCleaner.prewarm() }
    }

    /// Switches Parakeet and Silero to other model roots (an imported copy chosen or removed in
    /// Settings, ADR-016). Returns whether anything changed; if so, refinement is not ready until
    /// `prepareRefinement()` loads the new models. A dictation already running keeps the models
    /// it started with.
    @discardableResult
    func useModelRoots(_ roots: ModelRoots) -> Bool {
        guard roots != modelRoots else { return false }
        if roots.voiceActivity != modelRoots.voiceActivity {
            detector = SileroUtteranceDetector(modelRoot: roots.voiceActivity, minSilence: minSilence)
        }
        if roots.speech != modelRoots.speech {
            parakeet = ParakeetSegmentRecognizer(modelRoot: roots.speech)
        }
        modelRoots = roots
        refinementGeneration += 1
        refinement = .notStarted
        return true
    }

    var canDictate: Bool { speechModel == .ready }

    /// Reads whether Apple Intelligence can clean text now. With `prewarm`, also loads its model
    /// if it can: pass it only when AI cleanup is on.
    func checkAICleanup(prewarm: Bool) {
        switch aiAvailability() {
        case .available:
            aiCleanup = .available
            if prewarm { prewarmAI() }
        case .unavailable(let reason):
            aiCleanup = .unavailable(reason)
        }
    }

    /// Asks macOS to download Apple's speech model. Call only after the user agreed: macOS (not
    /// zclack) contacts Apple (PRIVACY.md). Ignored while a check or download is under way.
    func downloadSpeechModel() async {
        guard downloadTask == nil, speechTask == nil else { return }
        switch speechModel {
        case .checking, .downloading, .preparing, .ready: return
        case .unknown, .needsDownload, .unsupported, .failed: break
        }
        let task = Task {
            speechModel = .downloading
            do {
                try await speechEngine.installAssets()
            } catch {
                log.record(error, at: .speechModelDownload)
                speechModel = .failed("Download failed: \(Self.userMessage(for: error))")
                return
            }
            await checkSpeechModelOnce()
        }
        downloadTask = task
        await task.value
        if downloadTask == task { downloadTask = nil }
    }

    /// The pipeline for a new dictation, or nil until Apple's model is ready. Without `refining`
    /// (Settings › Dictation › Apple only, ADR-014), or while Parakeet is not ready, it is Apple's
    /// recognizer alone (pipeline A).
    func makeRecognizer(refining: Bool = true) -> DictationPipeline? {
        guard canDictate else { return nil }
        let stage = refining && refinement == .ready
            ? DictationPipeline.Refinement(detector: detector, pass2: parakeet) : nil
        return DictationPipeline(pass1: apple, refinement: stage)
    }

    /// Checks Apple's model and loads it if installed. Concurrent calls share one check; a
    /// download in progress is awaited instead. Once ready, it stays ready.
    func prepareSpeechModel() async {
        if let downloadTask {
            await downloadTask.value
            return
        }
        await checkSpeechModelOnce()
    }

    private func checkSpeechModelOnce() async {
        if let speechTask {
            await speechTask.value
            return
        }
        let task = Task { await checkSpeechModel() }
        speechTask = task
        await task.value
        if speechTask == task { speechTask = nil }
    }

    private func checkSpeechModel() async {
        // The model is loaded for the process lifetime: a later check must not take it away.
        guard speechModel != .ready else { return }
        speechModel = .checking
        var status = await speechEngine.assetStatus()
        // macOS is downloading it on its own (or for another app): wait for it to finish.
        while status == .downloading {
            speechModel = .downloading
            try? await Task.sleep(for: statusPollInterval)
            status = await speechEngine.assetStatus()
        }
        switch status {
        case .installed:
            speechModel = .preparing
            // Best effort: keeps macOS from purging the model (ADR-008). Never downloads.
            do {
                try await speechEngine.reserveAssets()
            } catch {
                log.record(error, at: .speechModelReservation)
            }
            do {
                try await speechEngine.prepare()
                speechModel = .ready
            } catch {
                log.record(error, at: .speechModelLoad)
                speechModel = .failed("Loading failed: \(Self.userMessage(for: error))")
            }
        case .supported: speechModel = .needsDownload
        case .unsupported: speechModel = .unsupported
        case .downloading: speechModel = .downloading // unreachable: the loop above waits it out
        @unknown default: speechModel = .unsupported
        }
    }

    func prepareRefinement() async {
        guard refinement != .ready, refinement != .preparing else { return }
        refinement = .preparing
        let generation = refinementGeneration
        let detector = detector, parakeet = parakeet
        do {
            try await detector.prepare()
            try await parakeet.prepare() // first launch compiles the model: about 12–20 s
            guard generation == refinementGeneration else { return } // the models changed meanwhile
            refinement = .ready
        } catch {
            log.record(error, at: .refinement)
            guard generation == refinementGeneration else { return }
            refinement = .unavailable(Self.userMessage(for: error))
        }
    }
}

extension EngineHub {
    /// A sentence for the setup window instead of a Swift type dump.
    nonisolated static func userMessage(for error: any Error) -> String {
        if let apple = error as? AppleSpeechError {
            switch apple {
            case .unsupportedLocale: return "English isn't supported by Apple's on-device speech model on this Mac."
            case .assetsNotInstalled: return "Apple's speech model isn't installed."
            case .unavailable: return "Apple's on-device speech recognition isn't available on this Mac."
            case .noCompatibleAudioFormat: return "No compatible audio format."
            }
        }
        if let localized = error as? any LocalizedError, let description = localized.errorDescription {
            return description
        }
        return (error as NSError).localizedDescription
    }
}

/// What `EngineHub` needs from Apple's speech model; faked in tests.
protocol SpeechModelEngine: Sendable {
    func assetStatus() async -> AssetInventory.Status
    func prepare() async throws
    func installAssets() async throws
    func reserveAssets() async throws
}

extension AppleStreamingRecognizer: SpeechModelEngine {}

extension EngineHub.Refinement {
    var setupDetail: String {
        switch self {
        case .notStarted, .preparing: "Preparing. The first launch can take about 20 seconds."
        case .ready: "Ready. Refines each sentence for better accuracy."
        case .unavailable(let message): "Unavailable (\(message)). Dictation still works with Apple's model alone."
        }
    }
}
