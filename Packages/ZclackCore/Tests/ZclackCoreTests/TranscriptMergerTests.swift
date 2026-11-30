import Testing
@testable import ZclackCore

@Suite struct TranscriptMergerTests {
    private func w(_ text: String, _ start: Double, _ end: Double) -> TimedWord {
        TimedWord(text: text, span: TimeSpan(start: start, end: end))
    }
    private func pass1(_ words: [TimedWord], final: Bool) -> TranscriptEvent {
        let span = TimeSpan(start: words.first?.span.start ?? 0, end: words.last?.span.end ?? 0)
        return .pass1(Pass1Result(text: words.joinedText, words: words, span: span, isFinal: final))
    }
    private func seg(_ index: Int, _ text: String, _ start: Double, _ end: Double) -> TranscriptEvent {
        .pass2(ConfirmedSegment(index: index, text: text, coverage: TimeSpan(start: start, end: end)))
    }
    private func merged(_ events: [TranscriptEvent], fallback: Bool = false) -> TranscriptSnapshot {
        var merger = TranscriptMerger(pass1FinalIsConfirmed: fallback)
        events.forEach { merger.apply($0) }
        return merger.snapshot
    }

    @Test func volatileTextIsTentative() {
        let snapshot = merged([pass1([w("hello", 0, 0.4), w("world", 0.5, 0.9)], final: false)])
        #expect(snapshot.runs == [.init(text: "hello world", style: .tentative)])
    }

    @Test func newerVolatileReplacesOlder() {
        let snapshot = merged([
            pass1([w("hell", 0, 0.4)], final: false),
            pass1([w("hello", 0, 0.4), w("there", 0.5, 0.9)], final: false),
        ])
        #expect(snapshot.text == "hello there")
    }

    @Test func finalDropsVolatileWordsItCovers() {
        let snapshot = merged([
            pass1([w("hello", 0, 0.4), w("wor", 0.5, 0.9)], final: false),
            pass1([w("Hello", 0, 0.4), w("world.", 0.5, 1.0)], final: true),
        ])
        #expect(snapshot.text == "Hello world.")
    }

    @Test func finalThenVolatileReadsInOrder() {
        let snapshot = merged([
            pass1([w("Hello", 0, 0.4), w("world.", 0.5, 1.0)], final: true),
            pass1([w("how", 1.2, 1.4), w("are", 1.5, 1.8)], final: false),
        ])
        #expect(snapshot.runs == [.init(text: "Hello world. how are", style: .tentative)])
    }

    @Test func pass2ReplacesWordsWhoseMidpointItCovers() {
        let snapshot = merged([
            pass1([w("I", 0, 0.4), w("scream", 0.4, 1.0), w("today", 1.1, 1.5)], final: true),
            seg(0, "Ice cream", 0, 1.05),
        ])
        #expect(snapshot.runs == [.init(text: "Ice cream", style: .confirmed), .init(text: "today", style: .tentative)])
    }

    @Test func straddlingWordsAreAssignedByMidpoint() {
        let kept = merged([pass1([w("late", 0.9, 1.3)], final: true), seg(0, "Early.", 0, 1.0)])
        #expect(kept.text == "Early. late")
        let replaced = merged([pass1([w("early", 0.8, 1.1)], final: true), seg(0, "Early.", 0, 1.0)])
        #expect(replaced.text == "Early.")
    }

    @Test func outOfOrderSegmentsLandInTimeOrder() {
        let snapshot = merged([seg(1, "Second.", 2, 3), seg(0, "First.", 0, 1)])
        #expect(snapshot.runs == [.init(text: "First. Second.", style: .confirmed)])
    }

    @Test func emptySegmentRemovesTheWordsItCovers() {
        let snapshot = merged([pass1([w("uh", 0.2, 0.4)], final: true), seg(0, "", 0, 1)])
        #expect(snapshot.isEmpty)
    }

    @Test func duplicatedSeamTokensAreDropped() {
        let snapshot = merged([seg(0, "we went to the", 0, 1), seg(1, "the store", 1, 2)])
        #expect(snapshot.text == "we went to the store")
    }

    @Test func seamOverlapIgnoresCaseAndPunctuation() {
        #expect(TranscriptMerger.seamOverlap(["a", "b", "c"], ["b", "c", "d"]) == 2)
        #expect(TranscriptMerger.seamOverlap(["Hello", "there."], ["There,", "friend"]) == 1)
        #expect(TranscriptMerger.seamOverlap(["x"], ["y"]) == 0)
        #expect(TranscriptMerger.seamOverlap([], ["y"]) == 0)
        #expect(TranscriptMerger.seamOverlap(["—"], ["—"]) == 0) // punctuation-only tokens never match
    }

    @Test func fallbackModeTreatsPass1FinalAsConfirmed() {
        let snapshot = merged([
            pass1([w("Done.", 0, 0.5)], final: true),
            pass1([w("and", 0.6, 0.8)], final: false),
        ], fallback: true)
        #expect(snapshot.runs == [.init(text: "Done.", style: .confirmed), .init(text: "and", style: .tentative)])
    }
}
