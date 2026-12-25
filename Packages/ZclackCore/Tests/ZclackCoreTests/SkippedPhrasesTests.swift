import Testing
@testable import ZclackCore

@Suite struct SkippedPhrasesTests {
    private func restored(_ text: String, heard: String) -> String {
        SkippedPhrases.restored(in: text, from: heard.split(separator: " ").map(String.init))
    }

    @Test(arguments: [
        // In the middle, at the end, at the start.
        ("We'll be quite comfortable. Guided by you, we stroll.",
         "We'll be quite comfortable here, I told Conseil. Guided by you, we stroll.",
         "We'll be quite comfortable. Here, I told Conseil. Guided by you, we stroll."),
        ("Of injustice and inhuman hate.",
         "Of injustice and inhuman hate. They are all sketches, you see.",
         "Of injustice and inhuman hate. They are all sketches, you see."),
        ("And then we left.", "It was very late and then we left.", "It was very late and then we left."),
        // Pass 2 ran the sentences together.
        ("We met on Monday the budget is fine.",
         "We met on Monday. Everyone was there. The budget is fine.",
         "We met on Monday. Everyone was there. The budget is fine."),
        // A word that happens to match does not hide the phrase, and what is left of it goes.
        ("Bring the milk and the bread.",
         "Bring the milk, take the car to the garage and the bread.",
         "Bring the milk take the car to the garage and the bread."),
    ])
    func aSkippedPhraseComesBack(text: String, heard: String, expected: String) {
        #expect(restored(text, heard: heard) == expected)
    }

    @Test(arguments: [
        ("The report is ready.", "The report is ready."),
        ("The report is ready.", "The report it is ready now."), // two words: trust pass 2
        ("We need 1234 chairs.", "We need one two three four big chairs."),
        ("Open www.example.com now.", "Open w w w dot example dot com now."),
        ("So we should go.", "So um uh um we should go."),
        ("I want to say thanks.", "I want to I want to say thanks."),
        ("I want to drive there.", "I want to go I want to drive there."),
        ("Something else entirely was said.", ""),
        ("", ""),
    ])
    func pass2IsTrustedOtherwise(text: String, heard: String) {
        #expect(restored(text, heard: heard) == text)
    }

    // MARK: In the merge

    private func final(_ text: String, _ start: Double, _ end: Double) -> TranscriptEvent {
        let span = TimeSpan(start: start, end: end)
        return .pass1(Pass1Result(
            text: text, words: TimedTokenizer.words(from: [.init(text: text, span: span)], fallback: span),
            span: span, isFinal: true))
    }

    private let short = ConfirmedSegment(
        index: 0, text: "Inhuman hate.", coverage: TimeSpan(start: 0, end: 10))
    private let whole = "Inhuman hate. They are all sketches, you see."

    @Test func theOrderOfThePassesDoesNotMatter() {
        for pass1First in [true, false] {
            var merger = TranscriptMerger(pass1FinalIsConfirmed: false)
            let heard = final(whole, 0, 9)
            let changed = pass1First
                ? [merger.apply(heard), merger.apply(.pass2(short))] : [merger.apply(.pass2(short)), merger.apply(heard)]
            #expect(changed.last?.map(\.text) == [whole])
            #expect(merger.snapshot.text == whole)
        }
    }

    @Test func aRestoredPhraseNeedsCleaningAgain() {
        var merger = TranscriptMerger(pass1FinalIsConfirmed: false)
        merger.apply(.pass2(short))
        merger.applyCleaned(index: 0, text: "Inhuman hate!")
        #expect(merger.apply(final("Inhuman hate.", 0, 2)).isEmpty) // nothing missing: stays cleaned
        #expect(merger.snapshot.text == "Inhuman hate!")
        merger.apply(final("They are all sketches, you see.", 2, 9))
        #expect(merger.snapshot.text == whole)
    }

    @Test func aBetterSecondHearingTakesThePlaceOfTheRestoredText() {
        var merger = TranscriptMerger(pass1FinalIsConfirmed: false)
        merger.apply(final(whole, 0, 9))
        merger.apply(.pass2(short))
        let again = "Inhuman hate. They're all sketches, you see. Good."
        #expect(merger.apply(.pass2(.init(index: 0, text: again, coverage: TimeSpan(start: 0, end: 12)))).map(\.text) == [again])
        #expect(merger.snapshot.text == again)
    }

    @Test func wordsOutsideTheSegmentAreNotPutIntoIt() {
        var merger = TranscriptMerger(pass1FinalIsConfirmed: false)
        merger.apply(.pass2(short))
        #expect(merger.apply(final("They are all sketches, you see.", 10.5, 14)).isEmpty)
        #expect(merger.snapshot.text == whole) // shown after it, as before
    }
}
