import Testing
@testable import ZclackCore

@Test func punctuationIdenticalTextIsPerfect() {
    let r = PunctuationScore.compute(reference: "Hi Sam, thanks. Can we go?", hypothesis: "Hi Sam, thanks. Can we go?")
    #expect(r.errors.isEmpty)
    #expect(r.counts[.comma] == .init(truePositives: 1))
    #expect(r.counts[.period] == .init(truePositives: 1))
    #expect(r.counts[.question] == .init(truePositives: 1))
    #expect(r.total.f1 == 1)
}

@Test func punctuationFalseSentenceBreak() {
    let r = PunctuationScore.compute(
        reference: "Hi Sam, thanks for the draft.", hypothesis: "Hi Sam. Thanks for the draft.")
    #expect(r.errors.map(\.kind) == [.falseBreak])
    #expect(r.errors.first?.reference == .comma)
    #expect(r.errors.first?.hypothesis == .period)
    #expect(r.counts[.comma] == .init(falseNegatives: 1))
    #expect(r.counts[.period] == .init(truePositives: 1, falsePositives: 1))
    #expect(r.errors.first?.hypothesisExcerpt == "Hi Sam. ‸ Thanks for the")
}

@Test func punctuationMissingAndExtraCommas() {
    #expect(PunctuationScore.compute(reference: "Red, blue, and green.", hypothesis: "Red, blue and green.")
        .errors.map(\.kind) == [.missingComma])
    #expect(PunctuationScore.compute(reference: "I think we go.", hypothesis: "I think, we go.")
        .errors.map(\.kind) == [.extraComma])
}

@Test func punctuationRunOn() {
    let r = PunctuationScore.compute(reference: "It broke. Start without me.", hypothesis: "It broke, start without me.")
    #expect(r.errors.map(\.kind) == [.runOn])
}

@Test func punctuationQuestionMarks() {
    #expect(PunctuationScore.compute(reference: "Can we go? Yes.", hypothesis: "Can we go. Yes.")
        .errors.map(\.kind) == [.question])
    #expect(PunctuationScore.compute(reference: "We go. Yes.", hypothesis: "We go? Yes.")
        .errors.map(\.kind) == [.question])
}

@Test func punctuationIgnoresAbbreviationsAndNumberFormatting() {
    #expect(PunctuationScore.compute(reference: "Call Dr. Patel at 3:30, then e.g. eat.",
                                     hypothesis: "Call doctor Patel at three thirty, then e.g. eat.").errors.isEmpty)
    #expect(PunctuationScore.compute(reference: "It costs 2,450 dollars, with a 15 percent tip.",
                                     hypothesis: "It costs $2,450, with a 15% tip.").errors.isEmpty)
}

@Test func punctuationOfADeletedWordMovesToThePreviousWord() {
    // "bread" was not recognized; the comma after it lands after "sourdough".
    #expect(PunctuationScore.compute(reference: "A loaf of sourdough bread, please.",
                                     hypothesis: "A loaf of sourdough, please.").errors.isEmpty)
    // An inserted word's mark counts at the boundary before it.
    #expect(PunctuationScore.compute(reference: "Revenue dropped about 12 percent.",
                                     hypothesis: "Revenue dropped by about 12%.").errors.isEmpty)
}

@Test func punctuationLowercaseSentenceStartIsReportedButNotScored() {
    let r = PunctuationScore.compute(reference: "Never do it. Always hash.", hypothesis: "never do it. always hash.")
    #expect(r.errors.map(\.kind) == [.lowercaseStart, .lowercaseStart])
    #expect(r.total.f1 == 1)
}

@Test func punctuationMarksErrorsAtSegmentSeams() {
    let reference = "Hi Sam, thanks for the draft. I will look today."
    let segments = ["Hi Sam.", "Thanks for the draft.", "I will look today."]
    let seams = PunctuationScore.referenceSeams(reference: reference, segments: segments)
    #expect(seams == [1, 5])
    let r = PunctuationScore.compute(reference: reference, hypothesis: segments.joined(separator: " "), referenceSeams: seams)
    #expect(r.errors.map(\.kind) == [.falseBreak])
    #expect(r.errors.first?.atSeam == true)
    #expect(r.seams == 2)
}

@Test func punctuationResultsAggregate() {
    let a = PunctuationScore.compute(reference: "A, b.", hypothesis: "A b.")
    let b = PunctuationScore.compute(reference: "C, d.", hypothesis: "C, d.")
    let sum = a + b
    #expect(sum.counts[.comma] == .init(truePositives: 1, falseNegatives: 1))
    #expect(sum.counts[.period] == .init(truePositives: 2))
    #expect(sum.errors.count == 1)
    #expect(abs(sum.total.recall - 0.75) < 1e-9)
    #expect(sum.total.precision == 1)
}
