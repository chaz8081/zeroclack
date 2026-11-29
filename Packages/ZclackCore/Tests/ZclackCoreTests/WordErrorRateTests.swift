import Testing
@testable import ZclackCore

@Test func identicalTextHasZeroErrors() {
    let r = WordErrorRate.compute(reference: "the cat sat", hypothesis: "the cat sat")
    #expect(r == WERResult(referenceWords: 3))
    #expect(r.rate == 0)
}

@Test func countsSubstitution() {
    let r = WordErrorRate.compute(reference: "the cat sat", hypothesis: "the bat sat")
    #expect(r == WERResult(substitutions: 1, referenceWords: 3))
    #expect(abs(r.rate - 1.0 / 3.0) < 1e-9)
}

@Test func countsDeletion() {
    #expect(WordErrorRate.compute(reference: "the cat sat", hypothesis: "the sat")
        == WERResult(deletions: 1, referenceWords: 3))
}

@Test func countsInsertion() {
    #expect(WordErrorRate.compute(reference: "the cat sat", hypothesis: "the cat sat down")
        == WERResult(insertions: 1, referenceWords: 3))
}

@Test func emptyReferenceWithWordsIsFullError() {
    let r = WordErrorRate.compute(reference: "", hypothesis: "hi")
    #expect(r == WERResult(insertions: 1, referenceWords: 0))
    #expect(r.rate == 1)
}

@Test func bothEmptyIsZero() {
    #expect(WordErrorRate.compute(reference: "", hypothesis: "").rate == 0)
}

@Test func formattingDifferencesAreNotErrors() {
    #expect(WordErrorRate.compute(reference: "Hello, world.", hypothesis: "hello world").errors == 0)
}

@Test func resultsAggregateAsCorpusWER() {
    let total = WERResult(substitutions: 1, referenceWords: 3) + WERResult(deletions: 1, referenceWords: 2)
    #expect(abs(total.rate - 2.0 / 5.0) < 1e-9)
}
