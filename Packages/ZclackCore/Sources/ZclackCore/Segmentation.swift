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

/// One closed utterance, ready for pass 2, or several with short pauses in between.
public struct SegmentJob: Sendable, Equatable {
    /// A job with the index of an earlier one takes its place: the same speech and what followed.
    public let index: Int
    /// Speech span reported by the detector (or the forced cut).
    public let span: TimeSpan
    /// The audio range in `samples`: the span plus padding, clipped to earlier cuts and the buffer.
    public let coverage: TimeSpan
    /// Padded audio for pass 2. The silence between two joined utterances is left out.
    public let samples: [Float]
    /// When this job takes the place of an earlier one: the part of `samples` that is new.
    public var newSamples: [Float]? = nil
}

/// Turns detector boundaries into padded, non-overlapping audio segments.
///
/// With a `joinLimit`, an utterance that follows a pause is joined to the segment before while
/// both fit in that many seconds: the job has the earlier job's index and the audio of both, with
/// the pause shortened to the padding around it. Pass 2 then hears the sentence as a whole. Cut at
/// the pause, it ends the first half with a period, starts the second with a capital, and mishears
/// words at the cut (ADR-020).
public struct SegmentCutter: Sendable {
    public let padding: TimeInterval
    /// Spec §4.2: an utterance still open this long is force-cut at its quietest frame.
    public let maxDuration: TimeInterval
    /// The most audio, in seconds, a joined segment may hold; 0 never joins.
    public let joinLimit: TimeInterval
    private var openStart: TimeInterval?
    private var latest: SegmentJob?
    private var lastCutEnd: TimeInterval = 0
    private var lastForcedCut: TimeInterval?
    private var nextIndex = 0

    public init(padding: TimeInterval = 0.2, maxDuration: TimeInterval = 20, joinLimit: TimeInterval = 0) {
        precondition(maxDuration > 0, "maxDuration must be positive")
        self.joinLimit = joinLimit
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
        lastForcedCut = cut
        return job
    }

    /// Shorter utterances are dropped. A forced cut can land inside the pause Silero only
    /// reports later, timed back near its start, so the speechEnd that follows can fall at or
    /// before the cut: that "utterance" is silence pass 1 already covered.
    private static let minimumSpan: TimeInterval = 0.01

    /// What is left of an utterance after a forced cut goes to pass 2 only when it is this long.
    /// The cut lands in the quietest place, so a shorter rest is mostly silence, for which
    /// Parakeet writes "Yeah." or "Oh." (ADR-024). Until more speech follows, pass 1's words stay.
    private static let minimumRest: TimeInterval = 1

    private mutating func close(at end: TimeInterval, buffer: SampleBuffer, padEnd: Bool) -> SegmentJob? {
        guard let start = openStart else { return nil }
        openStart = nil
        guard end - start >= Self.minimumSpan else { return nil }
        let from = max(start - padding, lastCutEnd)
        // Never inverted, so lastCutEnd never moves back and coverages never overlap.
        let to = max(min(padEnd ? end + padding : end, buffer.duration), from)
        lastCutEnd = to
        let audio = buffer.slice(from: from, to: to)
        let job: SegmentJob
        if let latest, let (joined, new) = join(audio, from: from, to: latest, buffer: buffer) {
            job = SegmentJob(
                index: latest.index,
                span: TimeSpan(start: latest.span.start, end: end),
                coverage: TimeSpan(start: latest.coverage.start, end: to),
                samples: joined,
                newSamples: new
            )
        } else {
            job = SegmentJob(
                index: nextIndex,
                span: TimeSpan(start: start, end: end),
                coverage: TimeSpan(start: from, end: to),
                samples: audio
            )
            nextIndex += 1
        }
        if joinLimit > 0 { latest = job }
        return start == lastForcedCut && end - start < Self.minimumRest ? nil : job
    }

    /// `previous`'s audio with `audio` after it, and the part that is new; nil when that is longer
    /// than `joinLimit`. The pause in between is left out, unless something can be heard in it: the
    /// detector misses quiet words, and pass 2 must hear them, because its text replaces everything
    /// pass 1 heard up to the end of the segment.
    private func join(
        _ audio: [Float], from start: TimeInterval, to previous: SegmentJob, buffer: SampleBuffer
    ) -> (joined: [Float], new: [Float])? {
        let room = Int(joinLimit * Double(AudioChunk.sampleRate)) - previous.samples.count - audio.count
        guard room >= 0 else { return nil }
        let pause = buffer.slice(from: previous.coverage.end, to: start)
        guard Self.hasSound(pause, comparedTo: previous.samples.suffix(3 * AudioChunk.sampleRate) + audio) else {
            return (previous.samples + audio, audio)
        }
        return pause.count <= room ? (previous.samples + pause + audio, pause + audio) : nil
    }

    /// Whether at least 0.1 s of `pause` stands out from the room noise and is not far quieter
    /// than the speech around it. Quick to say yes: that only keeps a pause at full length.
    static func hasSound(_ pause: [Float], comparedTo speech: [Float]) -> Bool {
        let quiet = frameEnergies(pause)
        let loud = frameEnergies(speech).sorted()
        guard !quiet.isEmpty, !loud.isEmpty else { return false }
        let noise = min(quiet.sorted()[quiet.count / 10], loud[loud.count / 10])
        // 9 dB above the noise, and at most 25 dB below the speech.
        let threshold = max(noise * 8, loud[loud.count * 3 / 4] * 0.003)
        return quiet.count { $0 > threshold } >= 5
    }

    /// The mean energy of each 20 ms of `samples`.
    private static func frameEnergies(_ samples: [Float]) -> [Float] {
        let frame = AudioChunk.sampleRate / 50
        return stride(from: 0, to: samples.count - frame + 1, by: frame).map { start in
            samples[start..<(start + frame)].reduce(0) { $0 + $1 * $1 } / Float(frame)
        }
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
