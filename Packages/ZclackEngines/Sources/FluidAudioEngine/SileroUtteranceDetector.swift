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

    public init(modelRoot: URL, minSilence: TimeInterval = 0.5) {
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

    public func flush() async -> [UtteranceBoundary] {
        guard state.triggered else { return [] }
        return [.speechEnd(Double(state.processedSamples) / Double(AudioChunk.sampleRate))]
    }
}
