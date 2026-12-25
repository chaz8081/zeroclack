import Testing
@testable import ZclackCore

@Suite struct SecondHearingTests {
    /// Parakeet's texts for a public recording: a phrase of the first hearing is gone.
    @Test(arguments: [
        ("We'll be quite comfortable here, I told Conseil.", "Guided by you, how we might stroll towards death.",
            "We'll be quite comfortable. Guided by you, how we might stroll towards death."),
        ("They are all sketches.", "", "Yes."),
    ])
    func aLostPhraseIsNoticed(before: String, new: String, together: String) {
        #expect(!SecondHearing.keepsTheWords(of: before, then: new, in: together))
    }

    @Test(arguments: [
        ("They remain divine regardless of the eyes.", "Men's opinion.", "They remain divine regardless of men's opinion."),
        ("I'd like to send the.", "The report.", "I'd like to send the report."),
        ("Meet me at 3.", "30 on Friday.", "Meet me at 3:30 on Friday."),
        ("Add two avocados.", "And milk.", "Add 2 avocados and milk."),
        ("Same words.", "", "Same words, and more of them than before."),
        // Words that only the new speech has, heard alone: invented, or left to the merge.
        ("Yes.", "I think it must have been a little bit more than a little", "Yes. I think it must have been."),
        ("Send it to the.", "A. I think that's a good thing.", "Send it to them."),
    ])
    func aCorrectionIsNot(before: String, new: String, together: String) {
        #expect(SecondHearing.keepsTheWords(of: before, then: new, in: together))
    }

    @Test func aMatchingWordInsideALostSentenceDoesNotHideIt() {
        let old = ["a", "b", "x", "the", "y", "z", "w", "c"]
        #expect(WordAlignment.mostWordsLost(from: old, to: ["a", "b", "the", "c"]) == 3)
        #expect(WordAlignment.mostWordsLost(from: old, to: old) == 0)
        #expect(WordAlignment.mostWordsLost(from: [], to: ["a"]) == 0)
    }

    @Test func gapsReachToTheMatchingWordsAroundThem() {
        // "x" may be what is left of "c": it belongs to the gap.
        #expect(WordAlignment.gaps(
            from: ["a", "b", "c", "d", "e", "f", "g"], to: ["a", "b", "x", "g"], atLeast: 3)
            == [.init(old: 2..<6, new: 2..<3, lost: 3)])
        #expect(WordAlignment.gaps(
            from: ["a", "1", "2", "3", "b", "c", "d", "4", "5", "6"], to: ["a", "b", "c", "d"], atLeast: 3)
            == [.init(old: 1..<4, new: 1..<1, lost: 3), .init(old: 7..<10, new: 4..<4, lost: 3)])
    }
}
