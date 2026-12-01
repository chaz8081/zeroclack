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

    @Test func editDistanceCountsWordChanges() {
        #expect(CleanupGuard.editDistance(["a", "b", "c"], ["a", "c"]) == 1)
        #expect(CleanupGuard.editDistance([], ["a"]) == 1)
        #expect(CleanupGuard.editDistance(["a", "b"], ["b", "a"]) == 2)
    }
}
