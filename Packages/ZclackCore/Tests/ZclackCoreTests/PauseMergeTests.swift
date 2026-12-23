import Testing
@testable import ZclackCore

/// Talk, pause, talk again: what each pass reports then, with timings from real recordings
/// (`zclack-spike pauses`). Apple gives the whole pause to a word next to it, and gives every word
/// of an unfinished result the same span.
@Suite struct PauseMergeTests {
    private func w(_ text: String, _ start: Double, _ end: Double) -> TimedWord {
        TimedWord(text: text, span: TimeSpan(start: start, end: end))
    }
    private func final(_ words: [TimedWord]) -> TranscriptEvent {
        let span = TimeSpan(start: words.first!.span.start, end: words.last!.span.end)
        return .pass1(Pass1Result(text: words.map(\.text).joined(separator: " "), words: words, span: span, isFinal: true))
    }
    /// An unfinished result as Apple sends it: every word has the span of the whole result.
    private func unfinished(_ text: String, _ start: Double, _ end: Double) -> TranscriptEvent {
        let span = TimeSpan(start: start, end: end)
        let words = text.split(separator: " ").map { TimedWord(text: String($0), span: span) }
        return .pass1(Pass1Result(text: text, words: words, span: span, isFinal: false))
    }
    private func seg(_ index: Int, _ text: String, _ start: Double, _ end: Double) -> TranscriptEvent {
        .pass2(ConfirmedSegment(index: index, text: text, coverage: TimeSpan(start: start, end: end)))
    }
    private func snapshot(_ events: [TranscriptEvent]) -> TranscriptSnapshot {
        var merger = TranscriptMerger(pass1FinalIsConfirmed: false, joinsSentencesAtSeams: true, dropsRestartsAtSeams: true)
        events.forEach { merger.apply($0) }
        return merger.snapshot
    }

    @Test func wordStretchedBackOverAPauseIsNotRepeated() {
        let result = snapshot([
            seg(0, "Call the office at extension 4417.", 0.21, 4.65),
            seg(1, "and ask whether it can move.", 5.84, 9.40),
            final([w("extension", 2.34, 3.0), w("4417", 3.0, 4.14), w("and", 4.14, 6.36), w("ask", 6.36, 6.84)]),
        ])
        #expect(result.text == "Call the office at extension 4417, and ask whether it can move.")
    }

    @Test func wordStretchedForwardOverAPauseIsNotRepeated() {
        let events = [
            seg(0, "Run it on the main branch, then push", 0.21, 3.88),
            final([w("then", 2.94, 3.06), w("push.", 3.06, 4.86)]),
        ]
        // Also when nothing follows: stopping after a pause.
        #expect(snapshot(events).text == "Run it on the main branch, then push")
        #expect(snapshot(events + [seg(1, "with force.", 5.33, 9.77)]).text == "Run it on the main branch, then push with force.")
    }

    @Test func aStretchedNumberIsNotRepeatedInItsOtherSpelling() {
        let result = snapshot([
            seg(0, "Add milk, eggs, spinach.", 36.0, 42.8),
            seg(1, "Two avocados and a loaf.", 44.9, 47.0),
            final([w("spinach,", 41.9, 42.54), w("2", 42.54, 45.30), w("avocados", 45.30, 45.9)]),
        ])
        #expect(result.text == "Add milk, eggs, spinach. Two avocados and a loaf.")
    }

    @Test func wordOnlyPass1HeardInAPauseIsKept() {
        // Reaches back into the segment before, as Apple times it, but pass 2 has no such word there.
        let result = snapshot([
            seg(0, "Are you sure?", 0, 2.0),
            final([w("sure?", 0.8, 1.7), w("yes", 1.7, 3.2)]),
        ])
        #expect(result.text == "Are you sure? yes")
    }

    @Test func finalResultReplacesTheUnfinishedOneThatRanOnIntoThePause() {
        // The unfinished sentence was timed up to 6.70, past the midpoint of the pause; the final
        // one ends where the speech did. It is the same sentence.
        let result = snapshot([
            seg(0, "It is fixed. It's not ready yet.", 0.21, 5.16),
            unfinished("It's not ready yet.", 3.78, 6.70),
            final([w("It's", 3.78, 4.08), w("not", 4.08, 4.14), w("ready", 4.14, 4.26), w("yet.", 4.26, 4.86)]),
        ])
        #expect(result.text == "It is fixed. It's not ready yet.")
    }

    @Test func unfinishedWordsPass2ConfirmedAreNotShownAgainDuringThePause() {
        let result = snapshot([
            seg(0, "It is fixed. It's not ready yet.", 0.21, 5.16),
            unfinished("It's not ready yet", 3.78, 9.0),
        ])
        #expect(result.runs == [.init(text: "It is fixed. It's not ready yet.", style: .confirmed)])
    }

    @Test func newWordsAfterThePauseShowAtOnce() {
        // The unfinished result still starts with the words before the pause, and one of them differs.
        let result = snapshot([
            seg(0, "I'm running late because of", 0.21, 2.86),
            unfinished("I'm running laid because of traffic on the", 0.0, 5.2),
        ])
        #expect(result.runs == [
            .init(text: "I'm running late because of", style: .confirmed), .init(text: "traffic on the", style: .tentative),
        ])
    }

    @Test func confirmedPrefixAllowsForWordsHeardDifferently() {
        func prefix(_ words: String, _ confirmed: String) -> Int {
            TranscriptMerger.confirmedPrefix(
                of: words.split(separator: " ").map(String.init), endOf: confirmed.split(separator: " ").map(String.init))
        }
        #expect(prefix("a b c d", "x a b c") == 3)
        #expect(prefix("a b c", "a b c") == 3)
        #expect(prefix("a x c d", "a b c") == 3) // one word differs
        #expect(prefix("a c d", "a b c") == 2) // one word is missing
        #expect(prefix("x y z", "a b c") == 0) // all new
        #expect(prefix("", "a") == 0)
        #expect(prefix("a", "") == 0)
    }

    @Test func aLongerHearingReplacesTheSegmentAndItsCleanedText() {
        var merger = TranscriptMerger(pass1FinalIsConfirmed: false)
        merger.apply(seg(0, "I'm late because of.", 0.2, 2.8))
        merger.applyCleaned(index: 0, text: "I am late because of.")
        merger.apply(seg(0, "I'm late because of traffic.", 0.2, 6.3))
        #expect(merger.snapshot.text == "I'm late because of traffic.")
        #expect(merger.currentText(ofSegment: 0) == "I'm late because of traffic.")
    }
}
