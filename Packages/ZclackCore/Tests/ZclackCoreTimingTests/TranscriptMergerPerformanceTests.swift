import Testing
@testable import ZclackCore

/// The seam join runs on every snapshot, over text that grows with the dictation.
@Suite struct TranscriptMergerPerformanceTests {
    @Test func snapshotWithManyJoinedSeamsIsQuick() {
        var merger = TranscriptMerger(pass1FinalIsConfirmed: false, joinsSentencesAtSeams: true)
        for index in 0..<300 {
            let text = index.isMultiple(of: 2) ? "We checked the build on the main branch today." : "And the tests passed again."
            let start = Double(index) * 2
            merger.apply(.pass2(ConfirmedSegment(index: index, text: text, coverage: TimeSpan(start: start, end: start + 1))))
        }
        _ = merger.snapshot
        var text = ""
        let elapsed = fastestRun { text = merger.snapshot.text }
        #expect(elapsed < .milliseconds(100), "took \(elapsed)")
        #expect(text.components(separatedBy: "today, and the tests").count == 151)
    }
    @Test func snapshotWithManyDroppedRestartsIsQuick() {
        var merger = TranscriptMerger(pass1FinalIsConfirmed: false, joinsSentencesAtSeams: true, dropsRestartsAtSeams: true)
        for index in 0..<600 {
            let text = index.isMultiple(of: 2) ? "We checked the build today. We should." : "We should ship it on Friday."
            let start = Double(index) * 2
            merger.apply(.pass2(ConfirmedSegment(index: index, text: text, coverage: TimeSpan(start: start, end: start + 1))))
        }
        #expect(merger.snapshot.text.components(separatedBy: "today. We should ship").count == 301)
        // Later snapshots (one per transcript event) reuse the drop decisions.
        var text = ""
        let elapsed = fastestRun { text = merger.snapshot.text }
        // About 7 ms in a debug build and 3 ms in release on an M4 Max.
        #expect(elapsed < .milliseconds(50), "took \(elapsed)")
        #expect(!text.contains("We should. We should"))
    }
}
