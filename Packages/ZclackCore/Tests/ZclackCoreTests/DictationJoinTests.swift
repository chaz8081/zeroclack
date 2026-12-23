import Testing
@testable import ZclackCore

@Suite struct DictationJoinTests {
    @Test(arguments: [
        ("First one.", "Second one.", "First one. Second one."),
        ("Really?", "Yes.", "Really? Yes."),
        ("She said \"stop.\"", "The end.", "She said \"stop.\" The end."),
        ("(See below.)", "The rest.", "(See below.) The rest."),
        ("Three things:", "The first.", "Three things: The first."),
        ("At 6 p.m.", "The report is due.", "At 6 p.m. The report is due."),
        // In the middle of a sentence, words that are never names lose their capital.
        ("I think we should", "Move it.", "I think we should Move it."),
        ("I think", "The report is late.", "I think the report is late."),
        ("Well,", "It\u{2019}s late.", "Well, it\u{2019}s late."),
        ("He said \"no\"", "And left.", "He said \"no\" and left."),
        ("I like", "A.", "I like a."),
        ("Then", "I left.", "Then I left."),
        ("Ask", "Sam about it.", "Ask Sam about it."),
        ("Ask", "Will about it.", "Ask Will about it."),
        ("Read", "THE manual.", "Read THE manual."),
        ("Read", "The-one.", "Read The-one."),
        ("Pay", "5 dollars.", "Pay 5 dollars."),
        // Nothing to add.
        ("First.\n", "The second.", "First.\nThe second."),
        ("First. ", "The second.", "First. The second."),
        ("First (", "The second.", "First (The second."),
        ("First.", "\nThe second.", "First.\nThe second."),
        ("First", ", then second.", "First, then second."),
        ("", "The first.", "The first."),
        ("First.", "", "First."),
    ])
    func joins(_ earlier: String, _ next: String, _ expected: String) {
        #expect(earlier + DictationJoin.joined(next, after: DictationJoin.ending(of: earlier)) == expected)
    }

    @Test func onlyTheStartOfTheTextChanges() {
        for ending in [DictationJoin.Ending.sentence, .midSentence, .open] {
            let joined = DictationJoin.joined("The API works. The end.", after: ending)
            #expect(joined.hasSuffix("he API works. The end."))
        }
    }
}
