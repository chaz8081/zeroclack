import Testing
@testable import ZclackCore

private func w(_ text: String, _ start: Double, _ end: Double) -> TimedWord {
    TimedWord(text: text, span: TimeSpan(start: start, end: end))
}

@Test func firstHypothesisCommitsNothing() {
    var la = LocalAgreement()
    #expect(la.insert([w("hello", 0, 0.5)]).isEmpty)
}

@Test func agreeingPrefixIsCommitted() {
    var la = LocalAgreement()
    _ = la.insert([w("hello", 0, 0.5), w("world", 0.5, 1.0)])
    let newly = la.insert([w("hello", 0, 0.5), w("world", 0.5, 1.0), w("again", 1.0, 1.4)])
    #expect(newly.map(\.text) == ["hello", "world"])
    #expect(la.committedEnd == 1.0)
}

@Test func divergenceStopsCommit() {
    var la = LocalAgreement()
    _ = la.insert([w("the", 0, 0.2), w("cat", 0.2, 0.5), w("sat", 0.5, 0.8)])
    let newly = la.insert([w("the", 0, 0.2), w("cat", 0.2, 0.5), w("sad", 0.5, 0.8), w("on", 0.8, 1.0)])
    #expect(newly.map(\.text) == ["the", "cat"])
}

@Test func comparisonIgnoresCaseAndPunctuation() {
    var la = LocalAgreement()
    _ = la.insert([w("Hello,", 0, 0.5), w("World", 0.5, 1.0)])
    let newly = la.insert([w("hello", 0, 0.5), w("world.", 0.5, 1.0)])
    #expect(newly.map(\.text) == ["hello", "world."])
}

@Test func wordsBeforeCommittedEndAreIgnored() {
    var la = LocalAgreement()
    _ = la.insert([w("a", 0, 0.5), w("b", 0.5, 1.0)])
    _ = la.insert([w("a", 0, 0.5), w("b", 0.5, 1.0), w("c", 1.0, 1.5)])
    let newly = la.insert([w("a", 0, 0.5), w("b", 0.5, 1.0), w("c", 1.0, 1.5), w("d", 1.5, 2.0)])
    #expect(newly.map(\.text) == ["c"])
    #expect(la.committed.map(\.text) == ["a", "b", "c"])
}

@Test func committedTailOverlapIsRemoved() {
    var la = LocalAgreement()
    _ = la.insert([w("hello", 0, 0.5), w("world", 0.5, 1.0)])
    _ = la.insert([w("hello", 0, 0.5), w("world", 0.5, 1.0)])
    // Re-decoded audio repeats "world" with a slightly earlier timestamp.
    #expect(la.insert([w("world", 0.95, 1.2), w("again", 1.2, 1.6)]).isEmpty)
    _ = la.insert([w("again", 1.2, 1.6), w("now", 1.6, 2.0)])
    #expect(la.committed.map(\.text) == ["hello", "world", "again"])
}

@Test func flushCommitsPendingHypothesis() {
    var la = LocalAgreement()
    _ = la.insert([w("a", 0, 0.5), w("b", 0.5, 1.0)])
    #expect(la.flush().map(\.text) == ["a", "b"])
    #expect(la.committed.count == 2)
    #expect(la.flush().isEmpty)
}

@Test func repeatAfterPauseIsKept() {
    var la = LocalAgreement()
    _ = la.insert([w("stop", 0, 0.4)])
    _ = la.insert([w("stop", 0, 0.4)])
    _ = la.insert([w("stop", 2.5, 2.9)])
    _ = la.insert([w("stop", 2.5, 2.9)])
    #expect(la.committed.map(\.text) == ["stop", "stop"])
}

@Test func immediateRepeatWithinOneSecondIsStripped_knownTradeoff() {
    var la = LocalAgreement()
    _ = la.insert([w("stop", 0, 0.4)])
    _ = la.insert([w("stop", 0, 0.4)])
    _ = la.insert([w("stop", 0.5, 0.9)])
    _ = la.insert([w("stop", 0.5, 0.9)])
    #expect(la.committed.map(\.text) == ["stop"])
}

@Test func defaultToleranceAbsorbsTimestampJitter() {
    var la = LocalAgreement()
    _ = la.insert([w("a", 0, 1.0)])
    _ = la.insert([w("a", 0, 1.0)])
    // "b" starts 0.15 s before committedEnd: still kept as fresh (tolerance 0.2).
    _ = la.insert([w("b", 0.85, 1.4)])
    let newly = la.insert([w("b", 0.85, 1.4)])
    #expect(newly.map(\.text) == ["b"])
}
