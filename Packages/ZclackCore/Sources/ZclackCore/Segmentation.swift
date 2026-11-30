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
    /// Speech span reported by the detector (or the forced cut).
    public let span: TimeSpan
    /// The audio range in `samples`: the span plus padding, clipped to earlier cuts and the buffer.
    public let coverage: TimeSpan
    /// Padded audio for pass 2.
    public let samples: [Float]
}

/// Turns detector boundaries into padded, non-overlapping audio segments.
public struct SegmentCutter: Sendable {
    public let padding: TimeInterval
    /// Spec §4.2: an utterance still open this long is force-cut at its quietest frame.
    public let maxDuration: TimeInterval
    private var openStart: TimeInterval?
    private var lastCutEnd: TimeInterval = 0
    private var nextIndex = 0

    public init(padding: TimeInterval = 0.2, maxDuration: TimeInterval = 20) {
        precondition(maxDuration > 0, "maxDuration must be positive")
        self.padding = padding
        self.maxDuration = maxDuration
    }

    public var isOpen: Bool { openStart != nil }

    public mutating func handle(_ boundary: UtteranceBoundary, buffer: SampleBuffer) -> SegmentJob? {
        switch boundary {
        case .speechStart(let time):
            if openStart == nil { openStart = time }
            return nil
        case .speechEnd(let time):
            return close(at: time, buffer: buffer, padEnd: true)
        }
    }

    /// Closes an utterance still open when audio ends.
    public mutating func finish(buffer: SampleBuffer) -> SegmentJob? {
        close(at: buffer.duration, buffer: buffer, padEnd: true)
    }

    /// If the open utterance has run for `maxDuration`, cuts it at the quietest frame in its
    /// last quarter and keeps the utterance open from the cut.
    public mutating func forceCutIfNeeded(buffer: SampleBuffer) -> SegmentJob? {
        guard let start = openStart, buffer.duration - start >= maxDuration else { return nil }
        let windowEnd = start + maxDuration
        let cut = buffer.quietestTime(from: windowEnd - maxDuration / 4, to: windowEnd)
        let job = close(at: cut, buffer: buffer, padEnd: false)
        openStart = cut
        return job
    }

    /// Shorter utterances are dropped. A forced cut can land inside the pause Silero only
    /// reports later, timed back near its start, so the speechEnd that follows can fall at or
    /// before the cut: that "utterance" is silence pass 1 already covered.
    private static let minimumSpan: TimeInterval = 0.01

    private mutating func close(at end: TimeInterval, buffer: SampleBuffer, padEnd: Bool) -> SegmentJob? {
        guard let start = openStart else { return nil }
        openStart = nil
        guard end - start >= Self.minimumSpan else { return nil }
        let from = max(start - padding, lastCutEnd)
        // Never inverted, so lastCutEnd never moves back and coverages never overlap.
        let to = max(min(padEnd ? end + padding : end, buffer.duration), from)
        assert(to >= lastCutEnd)
        lastCutEnd = to
        let job = SegmentJob(
            index: nextIndex,
            span: TimeSpan(start: start, end: end),
            coverage: TimeSpan(start: from, end: to),
            samples: buffer.slice(from: from, to: to)
        )
        nextIndex += 1
        return job
    }
}

extension SampleBuffer {
    /// Center of the quietest `frame`-long window (lowest energy) in [start, end), with frames
    /// aligned to `start`. When consecutive frames tie for the lowest energy (digital silence),
    /// returns the center of the middle frame of the first such run (the earlier of the two
    /// middle frames for an even run), so the cut sits inside the pause rather than at its edge.
    /// Returns `end` when the range holds less than one frame.
    public func quietestTime(from start: TimeInterval, to end: TimeInterval, frame: TimeInterval = 0.02) -> TimeInterval {
        let rate = Double(AudioChunk.sampleRate)
        let frameSamples = max(1, Int((frame * rate).rounded()))
        let lo = max(0, Int((start * rate).rounded()))
        let hi = min(samples.count, Int((end * rate).rounded()))
        guard hi - lo >= frameSamples else { return end }
        var runStart = lo
        var runLength = 0
        var extendingRun = false
        var bestEnergy = Float.infinity
        var index = lo
        while index + frameSamples <= hi {
            var energy: Float = 0
            for sample in samples[index..<(index + frameSamples)] { energy += sample * sample }
            if energy < bestEnergy {
                bestEnergy = energy
                runStart = index
                runLength = 1
                extendingRun = true
            } else if energy == bestEnergy, extendingRun {
                runLength += 1
            } else {
                extendingRun = false
            }
            index += frameSamples
        }
        let middle = runStart + (runLength - 1) / 2 * frameSamples
        return Double(middle + frameSamples / 2) / rate
    }
}
