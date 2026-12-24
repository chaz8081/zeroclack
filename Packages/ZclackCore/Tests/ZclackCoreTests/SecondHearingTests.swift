import Testing
@testable import ZclackCore

@Suite struct SecondHearingTests {
    /// Parakeet's texts for public recordings: the first two lost a sentence.
    @Test(arguments: [
        (["We'll be quite comfortable here, I told Conseil.", "Guided by you, how we might stroll towards death."],
            "We'll be quite comfortable. Guided by you, how we might stroll towards death."),
        (["In the exhibition of injustice and inhuman hate.", "They are all sketches made about the Villa d'Este, you see."],
            "In the exhibition of injustice and inhuman hate."),
        (["", "They are all sketches."], "Yes."),
    ])
    func aLostPhraseIsNoticed(parts: [String], together: String) {
        #expect(!SecondHearing.keepsTheWords(of: parts, in: together))
    }

    @Test(arguments: [
        (["They remain divine regardless of the eyes.", "Men's opinion."], "They remain divine regardless of men's opinion."),
        (["I'd like to send the.", "The report."], "I'd like to send the report."),
        (["Meet me at 3.", "30 on Friday."], "Meet me at 3:30 on Friday."),
        (["Add two avocados.", "And milk."], "Add 2 avocados and milk."),
        (["Same words.", ""], "Same words, and more of them than before."),
    ])
    func aCorrectionIsNot(parts: [String], together: String) {
        #expect(SecondHearing.keepsTheWords(of: parts, in: together))
    }

    @Test func aMatchingWordInsideALostSentenceDoesNotHideIt() {
        let old = ["a", "b", "x", "the", "y", "z", "w", "c"]
        #expect(SecondHearing.mostWordsLostInOnePlace(from: old, to: ["a", "b", "the", "c"]) == 3)
        #expect(SecondHearing.mostWordsLostInOnePlace(from: old, to: old) == 0)
        #expect(SecondHearing.mostWordsLostInOnePlace(from: [], to: ["a"]) == 0)
    }
}
