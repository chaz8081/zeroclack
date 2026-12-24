import Testing
@testable import ZclackCore

@Suite struct CleanupGuardTests {
    private func verdict(_ original: String, _ candidate: String) -> CleanupGuard.Verdict {
        CleanupGuard.verdict(original: original, candidate: candidate, maxChangeRatio: 0.35)
    }

    @Test func acceptsPunctuationAndCapitalFixes() {
        #expect(verdict("hello there how are you", "Hello there, how are you?") == .accepted)
    }

    @Test func acceptsRemovingARepeatedRestart() {
        #expect(verdict("I want, I want to go to the store.", "I want to go to the store.") == .accepted)
    }

    @Test func shortRestartRemovalsDoNotCountAsChanges() {
        // Against the true original these change 38%, 50% and 64% of words.
        #expect(verdict("I want to, I want to say thanks.", "I want to say thanks.") == .accepted)
        #expect(verdict("We should, we should, we should go now.", "We should go now.") == .accepted)
        #expect(verdict("I think, I think, I think it works.", "I think it works.") == .accepted)
        #expect(verdict("at 3, at 3 o'clock", "at 3 o'clock") == .accepted)
        // Keeping the restart is still fine.
        #expect(verdict("we should, we should go now", "We should, we should go now.") == .accepted)
    }

    @Test func restartCollapseStillChecksTheTrueOriginal() {
        // The negation set comes from the true original: {don't} vs {}.
        #expect(verdict("I don't, I don't want to go", "I want to go") == .rejected("negation changed"))
        // A repeat across a sentence end is not a restart.
        guard case .rejected = verdict("Go home. Go home. Go home now.", "Go home now.")
        else { Issue.record("expected a rejection"); return }
    }

    @Test func aRewriteAfterARestartIsStillRejected() {
        guard case .rejected(let reason) = verdict(
            "I was, I was thinking we could maybe go to the park later today", "Let's go to the park today.")
        else { Issue.record("expected a rejection"); return }
        #expect(reason.contains("changed"))
    }

    @Test func collapsingRestartsKeepsTheLastOccurrence() {
        let collapse = { CleanupGuard.collapsingRestarts(CleanupGuard.words($0)).map(\.normalized) }
        #expect(collapse("I want to, I want to say thanks.") == ["i", "want", "to", "say", "thanks"])
        #expect(collapse("we, we, we go") == ["we", "go"])
        #expect(collapse("a b c d, a b c d e") == ["a", "b", "c", "d", "e"])
        #expect(collapse("Stop. Stop.") == ["stop", "stop"])
    }

    @Test func rejectsRewrites() {
        guard case .rejected(let reason) = verdict(
            "I was thinking we could maybe go to the park later today", "Let's go to the park today.")
        else { Issue.record("expected a rejection"); return }
        #expect(reason.contains("changed"))
    }

    @Test func rejectsChangedOrDroppedNumbers() {
        #expect(verdict("Meet at 5 on Friday.", "Meet at 6 on Friday.") == .rejected("numbers changed"))
        #expect(verdict("I have 2 cats and 3 dogs.", "I have cats and dogs.") == .rejected("numbers changed"))
    }

    @Test func rejectsDroppedOrRewrittenNegations() {
        #expect(verdict("I don't want to go.", "I want to go.") == .rejected("negation changed"))
        // 2 of 9 words differ (under 35%), so the negation rule is what rejects it.
        #expect(verdict("I do not agree with the plan at all.", "I don't agree with the plan at all.")
            == .rejected("negation changed"))
    }

    @Test func rejectsDroppedOrAddedNames() {
        #expect(verdict("Tell Priya the deck is ready.", "Tell her the deck is ready.") == .rejected("name dropped: Priya"))
        #expect(verdict("tell her the deck is ready", "Tell Priya the deck is ready.") == .rejected("name added: Priya"))
    }

    @Test func aNameThatStartsASentenceIsStillKept() {
        #expect(verdict("so Sam called.", "Sam called.") == .accepted)
    }

    @Test func pronounIIsNotAName() {
        #expect(verdict("and i agree", "And I agree.") == .accepted)
    }

    @Test func rejectsEmptyOrPaddedOutput() {
        #expect(verdict("hello", "") == .rejected("empty output"))
        #expect(verdict("Thanks.", "Thanks so much for everything!") == .rejected("added words"))
    }

    /// Apple Intelligence did the first two to real dictations (ADR-024).
    @Test(arguments: [
        ("It was slow over the weekend, but it should.", "It was slow over the weekend, but it should be up."),
        ("Why should he not be as other men?", "Why should he not be as other men so?"),
        ("Put the book on desk by the door.", "Put the book on the desk by the door."),
        ("I want to, I want to say thanks to the team.", "I want to say many thanks to the team."),
    ])
    func rejectsWordsNobodySaid(before: String, after: String) {
        #expect(verdict(before, after) == .rejected("added words"))
    }

    @Test(arguments: [
        ("Send me a update by noon please.", "Send me an update by noon, please."),
        ("We need twenty five chairs for the room.", "We need 25 chairs for the room."),
    ])
    func acceptsACorrectedWord(before: String, after: String) {
        #expect(verdict(before, after) == .accepted)
    }

    @Test func rejectsNumbersThatLoseTheirPunctuationOrSign() {
        #expect(verdict("It costs 3.5 dollars today.", "It costs 35 dollars today.") == .rejected("numbers changed"))
        #expect(verdict("The low was -5 degrees today.", "The low was 5 degrees today.") == .rejected("numbers changed"))
        #expect(verdict("Meet me at 3:30 by the door.", "Meet me at 330 by the door.") == .rejected("numbers changed"))
        #expect(verdict("It went up 50% this year.", "It went up 50 this year.") == .rejected("numbers changed"))
        #expect(verdict("It costs $5 at the store.", "It costs 5 at the store.") == .rejected("numbers changed"))
    }

    @Test func sentencePunctuationAfterANumberIsNotPartOfIt() {
        #expect(verdict("we leave at 5", "We leave at 5.") == .accepted)
        #expect(verdict("it costs 3.5, i think", "It costs 3.5, I think.") == .accepted)
    }

    @Test func aNumberWordAndItsDigitsAreTheSameNumber() {
        #expect(verdict("I have two cats at home.", "I have 2 cats at home.") == .accepted)
        #expect(verdict("We need five boxes today.", "We need 5 boxes today.") == .accepted)
        #expect(verdict("We need five boxes today.", "We need 6 boxes today.") == .rejected("numbers changed"))
        #expect(verdict("My flight lands at six forty five PM today.", "My flight lands at 6:45 p.m. today.") == .accepted)
        #expect(verdict("We invited twenty five people today.", "We invited 25 people today.") == .accepted)
        #expect(verdict("We invited twenty five people today.", "We invited 26 people today.") == .rejected("numbers changed"))
    }

    @Test func aDigitOrdinalOpenerCountsAsAnOpener() {
        #expect(verdict("1st, we test the build today.", "We test the build today.") == .accepted)
        #expect(verdict("First, we test the build today.", "1st, we test the build today.") == .accepted)
        #expect(verdict("1st, we test the build today.", "2nd, we test the build today.") == .rejected("numbers changed"))
    }

    @Test func rejectsChangedNumberWords() {
        #expect(verdict("I have two cats at home.", "I have three cats at home.") == .rejected("numbers changed"))
        #expect(verdict("Do it twice before lunch today.", "Do it once before lunch today.") == .rejected("numbers changed"))
    }

    @Test func aWordAfterAnAbbreviationOrInitialIsNotASentenceStart() {
        #expect(verdict("Please ask Mr. Lee about the budget today.", "Please ask him about the budget today.")
            == .rejected("name dropped: Lee"))
        #expect(CleanupGuard.names(CleanupGuard.words("So ask J. Smith and Dr. Patel.")).map(\.raw) == ["J", "Smith", "Dr", "Patel"])
    }

    @Test func aSentenceInitialNameIsStillAName() {
        #expect(verdict("Priya called about the budget today.", "She called about the budget today.")
            == .rejected("name dropped: Priya"))
        #expect(verdict("So we should leave now.", "We should leave now.") == .accepted)
        // Capitalized only because it starts the sentence: it appears lowercase elsewhere.
        #expect(CleanupGuard.names(CleanupGuard.words("Tomorrow works. We meet tomorrow.")).isEmpty)
    }

    @Test(arguments: [
        "Actually", "Yeah", "Yep", "Nope", "Like", "Right", "Anyway", "Honestly", "Basically", "Literally",
        "Alright", "Okay", "Oh", "Uh-huh", "Hmm", "Well", "Look", "Listen", "See", "Seriously", "Obviously",
        "Frankly", "Finally", "Also", "Plus", "Besides",
    ])
    func aDroppedDiscourseOpenerIsNotADroppedName(_ opener: String) {
        #expect(verdict("\(opener), we should go to the store now.", "We should go to the store now.") == .accepted)
    }

    @Test func aDroppedOrdinalOpenerIsNotAChangedNumber() {
        #expect(verdict("First, we test the build today.", "We test the build today.") == .accepted)
        #expect(verdict("Done.\nSecond, we ship it to the team.", "Done.\nWe ship it to the team.") == .accepted)
        // Changed or added, an opener ordinal still counts.
        #expect(verdict("First, we test the build today.", "Second, we test the build today.") == .rejected("numbers changed"))
        #expect(verdict("We test the build today.", "Third, we test the build today.") == .rejected("added words"))
        // Anywhere else, an ordinal is a number.
        #expect(verdict("It is due the third of May.", "It is due the fourth of May.") == .rejected("numbers changed"))
        #expect(verdict("Then third, we ship it today.", "Then we ship it today.") == .rejected("numbers changed"))
        #expect(verdict("First we test the build today.", "We test the build today.") == .rejected("numbers changed"))
    }

    @Test func aLineBreakStartsASentence() {
        #expect(CleanupGuard.names(CleanupGuard.words("Hi Sam,\nThanks for coming.")).map(\.raw) == ["Sam"])
    }

    @Test func rejectsChangedLineBreaks() {
        #expect(verdict("Hi Sam,\nThanks for coming.", "Hi Sam, thanks for coming.") == .rejected("line breaks changed"))
        #expect(verdict("Done.\n\nNext we test.", "Done.\nNext we test.") == .rejected("line breaks changed"))
        #expect(verdict("Done.\n\nnext we test", "Done.\n\nNext we test.") == .accepted)
    }

    @Test func editDistanceCountsWordChanges() {
        #expect(CleanupGuard.editDistance(["a", "b", "c"], ["a", "c"]) == 1)
        #expect(CleanupGuard.editDistance([], ["a"]) == 1)
        #expect(CleanupGuard.editDistance(["a", "b"], ["b", "a"]) == 2)
    }
}
