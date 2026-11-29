import Foundation

/// Session audio kept in RAM only, addressable by time.
public struct SampleBuffer: Sendable {
    public private(set) var samples: [Float] = []

    public init() {}

    public var duration: TimeInterval { Double(samples.count) / Double(AudioChunk.sampleRate) }

    public mutating func append(_ chunk: AudioChunk) {
        precondition(chunk.startSample == samples.count, "chunks must be contiguous")
        samples.append(contentsOf: chunk.samples)
    }

    public func slice(from start: TimeInterval, to end: TimeInterval) -> [Float] {
        let rate = Double(AudioChunk.sampleRate)
        let lo = max(0, min(samples.count, Int((start * rate).rounded())))
        let hi = max(lo, min(samples.count, Int((end * rate).rounded())))
        return Array(samples[lo..<hi])
    }
}

/// One closed utterance, ready for pass 2.
public struct SegmentJob: Sendable, Equatable {
    public let index: Int
    /// Speech span reported by the detector.
    public let span: TimeSpan
    /// Padded audio for pass 2.
    public let samples: [Float]
}

/// Turns detector boundaries into padded, non-overlapping audio segments.
public struct SegmentCutter: Sendable {
    public let padding: TimeInterval
    private var openStart: TimeInterval?
    private var lastCutEnd: TimeInterval = 0
    private var nextIndex = 0

    public init(padding: TimeInterval = 0.2) {
        self.padding = padding
    }

    public var isOpen: Bool { openStart != nil }

    public mutating func handle(_ boundary: UtteranceBoundary, buffer: SampleBuffer) -> SegmentJob? {
        switch boundary {
        case .speechStart(let time):
            if openStart == nil { openStart = time }
            return nil
        case .speechEnd(let time):
            return close(at: time, buffer: buffer)
        }
    }

    /// Closes an utterance still open when audio ends.
    public mutating func finish(buffer: SampleBuffer) -> SegmentJob? {
        close(at: buffer.duration, buffer: buffer)
    }

    private mutating func close(at end: TimeInterval, buffer: SampleBuffer) -> SegmentJob? {
        guard let start = openStart else { return nil }
        openStart = nil
        let from = max(start - padding, lastCutEnd)
        let to = min(end + padding, buffer.duration)
        lastCutEnd = to
        let job = SegmentJob(
            index: nextIndex,
            span: TimeSpan(start: start, end: end),
            samples: buffer.slice(from: from, to: to)
        )
        nextIndex += 1
        return job
    }
}
