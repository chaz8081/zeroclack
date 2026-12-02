import FluidAudio
import Foundation
import ZclackCore

/// Streaming Silero VAD (via FluidAudio). Emits start/end with hysteresis.
public actor SileroUtteranceDetector: UtteranceDetector {
    private let modelRoot: URL
    private let segmentation: VadSegmentationConfig
    private var manager: VadManager?
    private var state = VadStreamState.initial()
    private var pending: [Float] = []

    /// Silence that ends an utterance, in seconds (ADR-013). Silero reads 4096-sample windows
    /// (256 ms), so the value acts in whole windows: an utterance ends once ⌈minSilence / 0.256⌉
    /// windows after the first silent one are silent too. 0.3, 0.4 and 0.5 all mean two (about
    /// 0.77 s of silence); 0.01–0.256 mean one (about 0.51 s); 0 ends at the first silent window.
    public static let defaultMinSilence: TimeInterval = 0.5

    public init(modelRoot: URL, minSilence: TimeInterval = SileroUtteranceDetector.defaultMinSilence) {
        self.modelRoot = modelRoot
        var config = VadSegmentationConfig.default
        config.minSilenceDuration = minSilence
        self.segmentation = config
    }

    public func prepare() async throws {
        ModelHub.offlineMode = true
        manager = try await VadManager(config: .default, modelDirectory: modelRoot)
    }

    public func process(_ chunk: AudioChunk) async throws -> [UtteranceBoundary] {
        guard let manager else { throw FluidEngineError.notPrepared }
        // A chunk at sample 0 starts a new session; drop state left over from the previous one.
        if chunk.startSample == 0 {
            state = .initial()
            pending = []
        }
        pending.append(contentsOf: chunk.samples)
        var boundaries: [UtteranceBoundary] = []
        while pending.count >= VadManager.chunkSize {
            let window = Array(pending.prefix(VadManager.chunkSize))
            pending.removeFirst(VadManager.chunkSize)
            let result = try await manager.processStreamingChunk(
                window, state: state, config: segmentation, returnSeconds: true, timeResolution: 2)
            state = result.state
            if let event = result.event {
                let time = event.time ?? Double(event.sampleIndex) / Double(AudioChunk.sampleRate)
                switch event.kind {
                case .speechStart: boundaries.append(.speechStart(time))
                case .speechEnd: boundaries.append(.speechEnd(time))
                }
            }
        }
        return boundaries
    }

    /// Closes an open utterance and resets for the next session.
    public func flush() async -> [UtteranceBoundary] {
        defer {
            state = .initial()
            pending = []
        }
        guard state.triggered else { return [] }
        let endSample: Int
        if let silenceStart = state.tempEndSample {
            // Silence already started: same end formula as VadManager.streamingStateMachine.
            let padSamples = Int(segmentation.speechPadding * Double(AudioChunk.sampleRate))
            endSample = max(0, silenceStart + padSamples - VadManager.chunkSize)
        } else {
            // Still speaking when audio ended: the utterance runs to the last sample received.
            endSample = state.processedSamples + pending.count
        }
        return [.speechEnd(Double(endSample) / Double(AudioChunk.sampleRate))]
    }
}
