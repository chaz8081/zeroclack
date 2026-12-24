import Testing
@testable import ZclackCore

@Suite struct SegmentCoverageTests {
    /// Constant 0.5 tone with optional digital silence over `quiet` (seconds).
    private func tone(seconds: Double, quiet: ClosedRange<Double>? = nil) -> SampleBuffer {
        let rate = Double(AudioChunk.sampleRate)
        let samples: [Float] = (0..<Int(seconds * rate)).map { index in
            if let quiet, quiet.contains(Double(index) / rate) { return 0 }
            return 0.5
        }
        var buffer = SampleBuffer()
        for chunk in AudioChunk.split(samples) { buffer.append(chunk) }
        return buffer
    }

    @Test func coverageIsThePaddedAudioSentToPass2() throws {
        var cutter = SegmentCutter(padding: 0.2)
        let buffer = tone(seconds: 3)
        _ = cutter.handle(.speechStart(1.0), buffer: buffer)
        let job = cutter.handle(.speechEnd(2.0), buffer: buffer)
        let coverage = try #require(job?.coverage)
        #expect(abs(coverage.start - 0.8) < 1e-9 && abs(coverage.end - 2.2) < 1e-9)
        #expect(job?.samples.count == 22_400)
    }

    @Test func quietestTimeFindsTheSilentFrame() {
        // Frames align to 1.5 s, so 1.80, 1.82, 1.84, 1.86 and 1.88 are all digital silence
        // (the frame at 1.90 holds one zero sample, then tone). The middle one is 1.84–1.86.
        let buffer = tone(seconds: 3, quiet: 1.80...1.90)
        let time = buffer.quietestTime(from: 1.5, to: 2.0)
        #expect(abs(time - 1.85) < 0.000_1)
    }

    @Test func quietestTimeOnASingleQuietestFramePicksItsCenter() {
        // 20 ms of silence aligned to the frames: exactly one frame (1.80–1.82) is silent.
        let rate = Double(AudioChunk.sampleRate)
        let samples: [Float] = (0..<48_000).map { (28_800..<29_120).contains($0) ? 0 : 0.5 }
        var buffer = SampleBuffer()
        for chunk in AudioChunk.split(samples) { buffer.append(chunk) }
        #expect(abs(buffer.quietestTime(from: 1.5, to: 2.0) - 28_960 / rate) < 0.000_1)
    }

    @Test func quietestTimeTieBreaksToTheMiddleOfTheFirstSilentRun() {
        // Two silent runs: 1.60–1.66 (3 frames) and 1.80–1.90 (5 frames). The first run wins
        // even though the second is longer; its middle frame is 1.62–1.64.
        let samples: [Float] = (0..<48_000).map {
            (25_600..<26_560).contains($0) || (28_800..<30_400).contains($0) ? 0 : 0.5
        }
        var buffer = SampleBuffer()
        for chunk in AudioChunk.split(samples) { buffer.append(chunk) }
        #expect(abs(buffer.quietestTime(from: 1.5, to: 2.0) - 1.63) < 0.000_1)
        // An even run (1.60–1.64, 2 frames) picks the earlier of its two middle frames.
        let even: [Float] = (0..<48_000).map { (25_600..<26_240).contains($0) ? 0 : 0.5 }
        var evenBuffer = SampleBuffer()
        for chunk in AudioChunk.split(even) { evenBuffer.append(chunk) }
        #expect(abs(evenBuffer.quietestTime(from: 1.5, to: 2.0) - 1.61) < 0.000_1)
    }

    @Test func quietestTimeOnTooShortRangeReturnsEnd() {
        #expect(tone(seconds: 1).quietestTime(from: 0.5, to: 0.51) == 0.51)
    }

    @Test func nonPositiveMaxDurationIsRejected() async {
        await #expect(processExitsWith: .failure) {
            _ = SegmentCutter(padding: 0.2, maxDuration: 0)
        }
    }

    @Test func noForceCutBeforeMaxDuration() {
        var cutter = SegmentCutter(padding: 0.2, maxDuration: 20)
        let buffer = tone(seconds: 19.9)
        _ = cutter.handle(.speechStart(0), buffer: buffer)
        #expect(cutter.forceCutIfNeeded(buffer: buffer) == nil)
        #expect(cutter.isOpen)
    }

    @Test func longUtteranceIsCutAtItsQuietestFrameAndContinues() throws {
        var cutter = SegmentCutter(padding: 0.2, maxDuration: 20)
        let buffer = tone(seconds: 21, quiet: 17.0...17.1)
        _ = cutter.handle(.speechStart(0), buffer: buffer)
        let firstCut = cutter.forceCutIfNeeded(buffer: buffer)
        let first = try #require(firstCut)
        // Silent frames 17.00–17.10 (aligned to the 15 s window start); the middle is 17.04–17.06.
        #expect(abs(first.span.end - 17.05) < 0.000_1)
        #expect(first.coverage.start == 0)
        #expect(first.coverage.end == first.span.end) // no padding at a forced cut
        #expect(cutter.isOpen)
        let restCut = cutter.finish(buffer: buffer)
        let rest = try #require(restCut)
        #expect(rest.index == 1)
        #expect(rest.coverage.start == first.coverage.end)
        #expect(rest.coverage.end == 21)
    }

    @Test func lateSpeechEndBeforeAForcedCutDropsTheSilentTail() throws {
        var cutter = SegmentCutter(padding: 0.2, maxDuration: 20)
        let buffer = tone(seconds: 21, quiet: 17.0...17.1)
        _ = cutter.handle(.speechStart(0), buffer: buffer)
        let firstJob = cutter.forceCutIfNeeded(buffer: buffer)
        let first = try #require(firstJob)
        let cut = first.coverage.end
        // Silero timed the end of speech back into the pause the cut landed in.
        #expect(cutter.handle(.speechEnd(cut - 0.55), buffer: buffer) == nil)
        #expect(!cutter.isOpen)
        // The next utterance is never allowed to reach back before the cut.
        _ = cutter.handle(.speechStart(cut - 0.15), buffer: buffer)
        let nextJob = cutter.handle(.speechEnd(18.0), buffer: buffer)
        let next = try #require(nextJob)
        #expect(next.index == 1)
        #expect(next.coverage.start == cut)
        #expect(abs(next.coverage.end - 18.2) < 1e-9)
    }

    @Test func speechEndAtTheForcedCutIsDropped() throws {
        var cutter = SegmentCutter(padding: 0.2, maxDuration: 20)
        let buffer = tone(seconds: 21, quiet: 17.0...17.1)
        _ = cutter.handle(.speechStart(0), buffer: buffer)
        let cutJob = cutter.forceCutIfNeeded(buffer: buffer)
        let cut = try #require(cutJob).coverage.end
        #expect(cutter.handle(.speechEnd(cut), buffer: buffer) == nil)
        #expect(!cutter.isOpen)
        #expect(cutter.finish(buffer: buffer) == nil)
    }

    /// Parakeet writes "Yeah." for a rest of near silence (ADR-024). Pass 1's words stay instead.
    @Test(arguments: [0.05, 0.3, 0.9])
    func aShortRestAfterAForcedCutIsNotSentToPass2(length: Double) throws {
        var cutter = SegmentCutter(padding: 0.2, maxDuration: 20)
        let buffer = tone(seconds: 21, quiet: 17.0...17.1)
        _ = cutter.handle(.speechStart(0), buffer: buffer)
        let cutJob = cutter.forceCutIfNeeded(buffer: buffer)
        let cut = try #require(cutJob).coverage.end
        #expect(cutter.handle(.speechEnd(cut + length), buffer: buffer) == nil)
        #expect(!cutter.isOpen)
    }

    @Test func aLongerRestAfterAForcedCutIsSentToPass2() throws {
        var cutter = SegmentCutter(padding: 0.2, maxDuration: 20)
        let buffer = tone(seconds: 21, quiet: 17.0...17.1)
        _ = cutter.handle(.speechStart(0), buffer: buffer)
        let cutJob = cutter.forceCutIfNeeded(buffer: buffer)
        let cut = try #require(cutJob).coverage.end
        let restJob = cutter.handle(.speechEnd(cut + 1.1), buffer: buffer)
        let rest = try #require(restJob)
        #expect(rest.span == TimeSpan(start: cut, end: cut + 1.1))
        #expect(rest.coverage.start == cut)
        #expect(abs(rest.coverage.end - (cut + 1.3)) < 1e-9)
    }

    @Test func aShortRestIsHeardWithTheSpeechThatFollowsIt() throws {
        var cutter = SegmentCutter(padding: 0.2, maxDuration: 20, joinLimit: 15)
        let buffer = tone(seconds: 25, quiet: 17.0...17.1)
        _ = cutter.handle(.speechStart(0), buffer: buffer)
        let cutJob = cutter.forceCutIfNeeded(buffer: buffer)
        let cut = try #require(cutJob).coverage.end
        #expect(cutter.handle(.speechEnd(cut + 0.5), buffer: buffer) == nil)
        _ = cutter.handle(.speechStart(20), buffer: buffer)
        let nextJob = cutter.handle(.speechEnd(22), buffer: buffer)
        let next = try #require(nextJob)
        #expect(next.coverage.start == cut)
        #expect(abs(next.coverage.end - 22.2) < 1e-9)
    }

    @Test func aShortUtteranceOfItsOwnIsStillSentToPass2() throws {
        var cutter = SegmentCutter(padding: 0.2, maxDuration: 20)
        let buffer = tone(seconds: 5)
        _ = cutter.handle(.speechStart(1), buffer: buffer)
        #expect(cutter.handle(.speechEnd(1.4), buffer: buffer) != nil)
    }

    @Test func coverageNeverRunsBackwards() throws {
        // A speechStart/speechEnd pair reported entirely inside audio already cut must not
        // produce an inverted coverage or move later coverage back.
        var cutter = SegmentCutter(padding: 0.2)
        let buffer = tone(seconds: 5)
        _ = cutter.handle(.speechStart(1.0), buffer: buffer)
        let firstJob = cutter.handle(.speechEnd(2.0), buffer: buffer)
        let first = try #require(firstJob)
        _ = cutter.handle(.speechStart(1.5), buffer: buffer)
        let staleJob = cutter.handle(.speechEnd(1.9), buffer: buffer)
        let stale = try #require(staleJob)
        #expect(stale.coverage.start == first.coverage.end)
        #expect(stale.coverage.end >= stale.coverage.start)
        #expect(stale.samples.isEmpty)
        _ = cutter.handle(.speechStart(2.2), buffer: buffer)
        let laterJob = cutter.handle(.speechEnd(3.0), buffer: buffer)
        let later = try #require(laterJob)
        #expect(later.coverage.start == first.coverage.end)
    }

    @Test func twoForcedCutsSplitAFortySecondUtteranceContiguously() throws {
        var cutter = SegmentCutter(padding: 0.2, maxDuration: 20)
        var jobs: [SegmentJob] = []
        let buffer = tone(seconds: 45, quiet: 17.0...17.1)
        _ = cutter.handle(.speechStart(0), buffer: buffer)
        while let job = cutter.forceCutIfNeeded(buffer: buffer) { jobs.append(job) }
        #expect(jobs.count == 2)
        let last = cutter.finish(buffer: buffer)
        jobs.append(try #require(last))
        #expect(jobs.map(\.index) == [0, 1, 2])
        #expect(jobs[0].coverage.start == 0)
        #expect(abs(jobs[0].coverage.end - 17.05) < 0.000_1)
        // The second cut searches 32.05–37.05 of constant tone: every frame ties, so it cuts at
        // the middle frame of the window, well past the first cut.
        #expect(jobs[1].coverage.end > jobs[0].coverage.end + 15)
        #expect(jobs[1].coverage.end <= jobs[0].coverage.end + 20)
        for (left, right) in zip(jobs, jobs.dropFirst()) {
            #expect(right.coverage.start == left.coverage.end)
            #expect(right.span.start == left.span.end)
        }
        #expect(jobs[2].coverage.end == 45)
    }

    // MARK: Joining across a pause (ADR-020)

    /// Tone from 1 to 2 s and 5 to 6 s; between them `pause` (quiet room noise unless given).
    private func twoUtterances(pause: Float = 0.001) -> SampleBuffer {
        let samples: [Float] = (0..<(7 * AudioChunk.sampleRate)).map { index in
            let time = Double(index) / Double(AudioChunk.sampleRate)
            if (1..<2).contains(time) || (5..<6).contains(time) { return index % 2 == 0 ? 0.3 : -0.3 }
            if (3..<3.5).contains(time) { return index % 2 == 0 ? pause : -pause }
            return index % 2 == 0 ? 0.001 : -0.001
        }
        var buffer = SampleBuffer()
        for chunk in AudioChunk.split(samples) { buffer.append(chunk) }
        return buffer
    }

    private func jobs(_ buffer: SampleBuffer, joinLimit: Double) -> [SegmentJob] {
        var cutter = SegmentCutter(padding: 0.2, joinLimit: joinLimit)
        return [UtteranceBoundary.speechStart(1), .speechEnd(2), .speechStart(5), .speechEnd(6)]
            .compactMap { cutter.handle($0, buffer: buffer) }
    }

    @Test func speechAfterAPauseIsHeardTogetherWithTheSpeechBefore() throws {
        let buffer = twoUtterances()
        let jobs = jobs(buffer, joinLimit: 15)
        try #require(jobs.count == 2)
        #expect(jobs.map(\.index) == [0, 0]) // the second takes the first one's place
        #expect(abs(jobs[1].coverage.start - 0.8) < 1e-9 && abs(jobs[1].coverage.end - 6.2) < 1e-9)
        #expect(jobs[1].span == TimeSpan(start: 1, end: 6))
        // Both utterances with their padding; the 2.6 s of silence in between is left out.
        #expect(jobs[1].samples == buffer.slice(from: 0.8, to: 2.2) + buffer.slice(from: 4.8, to: 6.2))
    }

    @Test func aPauseWithAQuietSoundIsHeardInFull() throws {
        // 20 dB below the speech: too quiet for the detector, but maybe a word.
        let buffer = twoUtterances(pause: 0.03)
        let jobs = jobs(buffer, joinLimit: 15)
        try #require(jobs.count == 2)
        #expect(jobs[1].index == 0)
        #expect(jobs[1].samples == buffer.slice(from: 0.8, to: 6.2))
    }

    @Test func utterancesThatDoNotFitTogetherStayApart() {
        #expect(jobs(twoUtterances(), joinLimit: 2.5).map(\.index) == [0, 1])
        #expect(jobs(twoUtterances(), joinLimit: 0).map(\.index) == [0, 1])
        // Together they fit only without the pause, and the pause must be heard: pass 1 keeps it.
        #expect(jobs(twoUtterances(pause: 0.03), joinLimit: 4).map(\.index) == [0, 1])
    }

    @Test func steadyNoiseInAPauseIsNotASound() {
        let speech = [Float](repeating: 0.3, count: 16_000)
        #expect(!SegmentCutter.hasSound([Float](repeating: 0.02, count: 16_000), comparedTo: speech + [Float](repeating: 0.02, count: 8_000)))
        #expect(!SegmentCutter.hasSound([], comparedTo: speech))
        #expect(!SegmentCutter.hasSound([Float](repeating: 0, count: 16_000), comparedTo: speech))
    }
}
