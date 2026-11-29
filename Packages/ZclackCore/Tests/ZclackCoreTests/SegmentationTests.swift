import Testing
@testable import ZclackCore

private func buffer(seconds: Double) -> SampleBuffer {
    var b = SampleBuffer()
    let count = Int(seconds * 16_000)
    for chunk in AudioChunk.split((0..<count).map(Float.init)) { b.append(chunk) }
    return b
}

@Test func sliceClampsToBufferAndKeepsPosition() {
    let b = buffer(seconds: 1.0)
    let slice = b.slice(from: 0.5, to: 2.0)
    #expect(slice.count == 8_000)
    #expect(slice.first == 8_000)
    #expect(b.slice(from: -1, to: 0.1).count == 1_600)
}

@Test func cutsPaddedSegment() {
    var cutter = SegmentCutter(padding: 0.2)
    let b = buffer(seconds: 2.0)
    #expect(cutter.handle(.speechStart(0.5), buffer: b) == nil)
    let job = cutter.handle(.speechEnd(1.0), buffer: b)
    #expect(job?.index == 0)
    #expect(job?.span == TimeSpan(start: 0.5, end: 1.0))
    #expect(job?.samples.count == 14_400) // 0.3 s ..< 1.2 s
}

@Test func paddingClampsAtZeroAndBufferEnd() {
    var cutter = SegmentCutter(padding: 0.2)
    let b = buffer(seconds: 1.0)
    _ = cutter.handle(.speechStart(0.1), buffer: b)
    let job = cutter.handle(.speechEnd(0.9), buffer: b)
    #expect(job?.samples.count == 16_000) // 0.0 s ..< 1.0 s
}

@Test func consecutiveSegmentsNeverOverlap() {
    var cutter = SegmentCutter(padding: 0.2)
    let b = buffer(seconds: 2.0)
    _ = cutter.handle(.speechStart(0.5), buffer: b)
    _ = cutter.handle(.speechEnd(1.0), buffer: b)          // cut ends at 1.2 s
    _ = cutter.handle(.speechStart(1.1), buffer: b)
    let second = cutter.handle(.speechEnd(1.5), buffer: b)  // starts at 1.2 s, not 0.9 s
    #expect(second?.index == 1)
    #expect(second?.samples.count == 8_000)
    #expect(second?.samples.first == 19_200)
}

@Test func endWithoutStartIsIgnored() {
    var cutter = SegmentCutter()
    #expect(cutter.handle(.speechEnd(1.0), buffer: buffer(seconds: 1.0)) == nil)
}

@Test func finishClosesOpenSegment() {
    var cutter = SegmentCutter(padding: 0.2)
    let b = buffer(seconds: 1.0)
    _ = cutter.handle(.speechStart(0.4), buffer: b)
    let job = cutter.finish(buffer: b)
    #expect(job?.span == TimeSpan(start: 0.4, end: 1.0))
    #expect(cutter.finish(buffer: b) == nil)
}
