import FluidAudio
import Foundation
import ZclackCore

/// Offline Silero pass used by the harness as the reference speech span for every pipeline.
public actor SpeechOnsetDetector {
    private let modelRoot: URL
    private var manager: VadManager?

    public init(modelRoot: URL) {
        self.modelRoot = modelRoot
    }

    /// First speech segment start to last speech segment end (no padding), or nil if no speech.
    /// Resolution is one Silero frame (256 ms); the end is the start of the first non-speech frame.
    public func speechSpan(_ samples: [Float]) async throws -> TimeSpan? {
        if manager == nil {
            ModelHub.offlineMode = true
            manager = try await VadManager(config: .default, modelDirectory: modelRoot)
        }
        var config = VadSegmentationConfig.default
        config.speechPadding = 0
        // A segment still open at the end of the input is closed at the input end, so trailing
        // silence shorter than `minSilenceDuration` would report the file end as speech end.
        // Appended digital silence lets the real end be detected; the result is clamped back.
        let padSeconds = config.minSilenceDuration + 2 * Double(VadManager.chunkSize) / Double(VadManager.sampleRate)
        let padded = samples + [Float](repeating: 0, count: Int(padSeconds * Double(VadManager.sampleRate)))
        let segments = try await manager!.segmentSpeech(padded, config: config)
        let duration = Double(samples.count) / Double(VadManager.sampleRate)
        guard let first = segments.first, let last = segments.last, first.startTime < duration else { return nil }
        return TimeSpan(start: first.startTime, end: min(last.endTime, duration))
    }
}
