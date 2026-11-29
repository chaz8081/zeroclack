import Foundation

/// 16 kHz mono Float32 PCM samples with their position in the session.
public struct AudioChunk: Sendable, Equatable {
    public static let sampleRate = 16_000

    public let samples: [Float]
    /// Index of `samples[0]` within the session, in samples.
    public let startSample: Int

    public init(samples: [Float], startSample: Int) {
        self.samples = samples
        self.startSample = startSample
    }

    public var startTime: TimeInterval { Double(startSample) / Double(Self.sampleRate) }
    public var endTime: TimeInterval { Double(startSample + samples.count) / Double(Self.sampleRate) }

    /// Splits a contiguous sample array into chunks (default 100 ms).
    public static func split(_ samples: [Float], chunkSize: Int = 1600, startSample: Int = 0) -> [AudioChunk] {
        stride(from: 0, to: samples.count, by: chunkSize).map { index in
            AudioChunk(
                samples: Array(samples[index..<min(index + chunkSize, samples.count)]),
                startSample: startSample + index
            )
        }
    }
}

extension AsyncStream where Element == AudioChunk {
    /// A finite stream that yields the given chunks immediately (no real-time pacing).
    public static func of(_ chunks: [AudioChunk]) -> AsyncStream<AudioChunk> {
        AsyncStream { continuation in
            for chunk in chunks { continuation.yield(chunk) }
            continuation.finish()
        }
    }
}

public struct TimeSpan: Sendable, Equatable, Hashable, Codable {
    public var start: TimeInterval
    public var end: TimeInterval

    public init(start: TimeInterval, end: TimeInterval) {
        self.start = start
        self.end = end
    }

    public var duration: TimeInterval { end - start }
}

public struct TimedWord: Sendable, Equatable {
    public var text: String
    public var span: TimeSpan

    public init(text: String, span: TimeSpan) {
        self.text = text
        self.span = span
    }
}

extension Array where Element == TimedWord {
    public var joinedText: String { map(\.text).joined(separator: " ") }
}

public enum RecognitionEvent: Sendable, Equatable {
    /// Unstable text that may still change (rendered gray in the UI).
    case hypothesis(text: String, audioEnd: TimeInterval)
    /// Text that will not change again for the given audio span.
    case confirmed(text: String, span: TimeSpan)

    public var text: String {
        switch self {
        case .hypothesis(let text, _), .confirmed(let text, _): text
        }
    }

    /// Downgrades confirmed text to a hypothesis (used when a later pass will revise it).
    public var asHypothesis: RecognitionEvent {
        switch self {
        case .hypothesis: self
        case .confirmed(let text, let span): .hypothesis(text: text, audioEnd: span.end)
        }
    }
}

public enum UtteranceBoundary: Sendable, Equatable {
    case speechStart(TimeInterval)
    case speechEnd(TimeInterval)
}
