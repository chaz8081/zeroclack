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
        let buffer = tone(seconds: 3, quiet: 1.80...1.90)
        let time = buffer.quietestTime(from: 1.5, to: 2.0)
        #expect(abs(time - 1.81) < 0.000_1)
    }

    @Test func quietestTimeOnTooShortRangeReturnsEnd() {
        #expect(tone(seconds: 1).quietestTime(from: 0.5, to: 0.51) == 0.51)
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
        #expect(abs(first.span.end - 17.01) < 0.000_1)
        #expect(first.coverage.start == 0)
        #expect(first.coverage.end == first.span.end) // no padding at a forced cut
        #expect(cutter.isOpen)
        let restCut = cutter.finish(buffer: buffer)
        let rest = try #require(restCut)
        #expect(rest.index == 1)
        #expect(rest.coverage.start == first.coverage.end)
        #expect(rest.coverage.end == 21)
    }
}
