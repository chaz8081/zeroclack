import Foundation

/// Pass 1: consumes live audio and emits hypothesis/confirmed text.
public protocol StreamingRecognizer: Sendable {
    /// Loads models. Must not touch the network.
    func prepare() async throws
    /// Runs until `audio` finishes and all results are final.
    func run(audio: AsyncStream<AudioChunk>, emit: @escaping @Sendable (RecognitionEvent) -> Void) async throws
}

/// Pass 2: transcribes one closed utterance with a stronger model.
public protocol SegmentRecognizer: Sendable {
    func prepare() async throws
    func transcribe(samples: [Float]) async throws -> String
}

/// Voice activity / end-of-utterance detection.
public protocol UtteranceDetector: Sendable {
    func prepare() async throws
    func process(_ chunk: AudioChunk) async throws -> [UtteranceBoundary]
    /// Called once after the last chunk; closes any open utterance.
    func flush() async -> [UtteranceBoundary]
}
