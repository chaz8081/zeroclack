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

    private(set) var speechModel: SpeechModel = .unknown
    private(set) var refinement: Refinement = .notStarted

    private let apple = AppleStreamingRecognizer()
    private let detector: SileroUtteranceDetector
    private let parakeet: ParakeetSegmentRecognizer

    init(modelRoot: URL = ModelLocation.root) {
        detector = SileroUtteranceDetector(modelRoot: modelRoot)
        parakeet = ParakeetSegmentRecognizer(modelRoot: modelRoot)
    }

    var canDictate: Bool { speechModel == .ready }

    /// Checks Apple's model and warms up every engine. Never downloads anything.
    func prepare() async {
        async let refine: Void = prepareRefinement()
        await prepareSpeechModel()
        await refine
    }

    /// Asks macOS to download Apple's speech model. Call only after the user agreed: macOS (not
    /// zclack) contacts Apple (PRIVACY.md).
    func downloadSpeechModel() async {
        speechModel = .downloading
        do {
            try await apple.installAssets()
            await prepareSpeechModel()
        } catch {
            speechModel = .failed("Download failed: \(error.localizedDescription)")
        }
    }

    /// The pipeline for a new dictation, or nil until Apple's model is ready.
    func makeRecognizer() -> DictationPipeline? {
        guard canDictate else { return nil }
        let stage = refinement == .ready ? DictationPipeline.Refinement(detector: detector, pass2: parakeet) : nil
        return DictationPipeline(pass1: apple, refinement: stage)
    }

    func prepareSpeechModel() async {
        speechModel = .checking
        switch await apple.assetStatus() {
        case .installed:
            speechModel = .preparing
            do {
                try await apple.prepare()
                speechModel = .ready
            } catch {
                speechModel = .failed(String(describing: error))
            }
        case .supported: speechModel = .needsDownload
        case .downloading: speechModel = .downloading
        case .unsupported: speechModel = .unsupported
        @unknown default: speechModel = .unsupported
        }
    }

    func prepareRefinement() async {
        guard refinement != .ready, refinement != .preparing else { return }
        refinement = .preparing
        do {
            try await detector.prepare()
            try await parakeet.prepare() // first launch compiles the model: about 12–20 s
            refinement = .ready
        } catch {
            refinement = .unavailable(String(describing: error))
        }
    }
}

extension EngineHub.SpeechModel {
    var setupDetail: String {
        switch self {
        case .unknown, .checking: "Checking…"
        case .needsDownload: "Not on this Mac yet. macOS downloads it from Apple once, with your OK."
        case .downloading: "macOS is downloading it…"
        case .unsupported: "This Mac does not support Apple's on-device English speech model."
        case .preparing: "Loading…"
        case .ready: "Installed. Live text comes from this model."
        case .failed(let message): "Could not load it: \(message)"
        }
    }
}

extension EngineHub.Refinement {
    var setupDetail: String {
        switch self {
        case .notStarted, .preparing: "Preparing. The first launch can take about 20 seconds."
        case .ready: "Ready. Refines each sentence for better accuracy."
        case .unavailable(let message): "Unavailable (\(message)). Dictation still works with Apple's model alone."
        }
    }
}
