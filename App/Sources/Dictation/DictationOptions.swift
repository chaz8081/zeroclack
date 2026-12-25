import AppleIntelligenceEngine
import Foundation
import Observation
import ZclackCore

/// How dictations are recognized and tidied: the switches in Settings › Dictation, and the
/// cleanup that follows from them.
@MainActor
@Observable
final class DictationOptions {
    /// Whether Parakeet refines dictation (pass 2) or Apple's recognizer works alone (ADR-014).
    enum SpeechMode: String, CaseIterable {
        case parakeet
        case appleOnly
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
    /// Applies from the next dictation.
    var speechMode: SpeechMode {
        didSet {
            defaults.set(speechMode.rawValue, forKey: Self.speechModeKey)
            guard speechMode == .parakeet, oldValue != .parakeet else { return }
            // Switched back to Parakeet: load it now (after launch), and Apple Intelligence's
            // model if AI cleanup is on. Apple only uses neither (ADR-014).
            if loadsParakeet { Task { await engines.prepareRefinement() } }
            if aiCleanup { engines.checkAICleanup(prewarm: true) }
        }
    }
    /// zclack has launched, so Parakeet is loaded when it is chosen. Never in tests.
    @ObservationIgnored var loadsParakeet = false

    private let defaults: UserDefaults
    private let engines: EngineHub
    private let joiner: DictationJoiner
    private let makeAICleaner: @MainActor () -> any TextCleaner
    private static let cleanupRulesKey = "cleanupRules"
    private static let aiCleanupKey = "aiCleanup"
    private static let joinsDictationsKey = "joinsDictations"
    private static let speechModeKey = "speechMode"

    init(
        defaults: UserDefaults, engines: EngineHub, joiner: DictationJoiner,
        makeAICleaner: (@MainActor () -> any TextCleaner)? = nil
    ) {
        self.defaults = defaults
        self.engines = engines
        self.joiner = joiner
        self.makeAICleaner = makeAICleaner ?? { AppleIntelligenceCleaner() }
        cleanupRules = defaults.object(forKey: Self.cleanupRulesKey) as? Bool ?? true
        joinsDictations = defaults.bool(forKey: Self.joinsDictationsKey)
        joiner.isEnabled = defaults.bool(forKey: Self.joinsDictationsKey)
        aiCleanup = defaults.object(forKey: Self.aiCleanupKey) as? Bool ?? true
        speechMode = SpeechMode(rawValue: defaults.string(forKey: Self.speechModeKey) ?? "") ?? .parakeet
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
}
