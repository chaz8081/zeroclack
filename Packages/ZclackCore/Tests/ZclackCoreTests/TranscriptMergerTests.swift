import Testing
@testable import ZclackCore

@Suite struct TranscriptMergerTests {
    private func w(_ text: String, _ start: Double, _ end: Double) -> TimedWord {
        TimedWord(text: text, span: TimeSpan(start: start, end: end))
    }
    private func pass1(_ words: [TimedWord], final: Bool) -> TranscriptEvent {
        let span = TimeSpan(start: words.first?.span.start ?? 0, end: words.last?.span.end ?? 0)
        return .pass1(Pass1Result(text: words.joinedText, words: words, span: span, isFinal: final))
    }
    private func seg(_ index: Int, _ text: String, _ start: Double, _ end: Double) -> TranscriptEvent {
        .pass2(ConfirmedSegment(index: index, text: text, coverage: TimeSpan(start: start, end: end)))
    }
    private func merged(
        _ events: [TranscriptEvent], fallback: Bool = false, joinsSeams: Bool = false, dropsRestarts: Bool = false
    ) -> TranscriptSnapshot {
        var merger = TranscriptMerger(
            pass1FinalIsConfirmed: fallback, joinsSentencesAtSeams: joinsSeams, dropsRestartsAtSeams: dropsRestarts)
        events.forEach { merger.apply($0) }
        return merger.snapshot
    }

    @Test func volatileTextIsTentative() {
        let snapshot = merged([pass1([w("hello", 0, 0.4), w("world", 0.5, 0.9)], final: false)])
        #expect(snapshot.runs == [.init(text: "hello world", style: .tentative)])
    }

    @Test func newerVolatileReplacesOlder() {
        let snapshot = merged([
            pass1([w("hell", 0, 0.4)], final: false),
            pass1([w("hello", 0, 0.4), w("there", 0.5, 0.9)], final: false),
        ])
        #expect(snapshot.text == "hello there")
    }

    @Test func finalDropsVolatileWordsItCovers() {
        let snapshot = merged([
            pass1([w("hello", 0, 0.4), w("wor", 0.5, 0.9)], final: false),
            pass1([w("Hello", 0, 0.4), w("world.", 0.5, 1.0)], final: true),
        ])
        #expect(snapshot.text == "Hello world.")
    }

    @Test func finalThenVolatileReadsInOrder() {
        let snapshot = merged([
            pass1([w("Hello", 0, 0.4), w("world.", 0.5, 1.0)], final: true),
            pass1([w("how", 1.2, 1.4), w("are", 1.5, 1.8)], final: false),
        ])
        #expect(snapshot.runs == [.init(text: "Hello world. how are", style: .tentative)])
    }

    @Test func pass2ReplacesWordsWhoseMidpointItCovers() {
        let snapshot = merged([
            pass1([w("I", 0, 0.4), w("scream", 0.4, 1.0), w("today", 1.1, 1.5)], final: true),
            seg(0, "Ice cream", 0, 1.05),
        ])
        #expect(snapshot.runs == [.init(text: "Ice cream", style: .confirmed), .init(text: "today", style: .tentative)])
    }

    @Test func straddlingWordsAreAssignedByMidpoint() {
        let kept = merged([pass1([w("late", 0.9, 1.3)], final: true), seg(0, "Early.", 0, 1.0)])
        #expect(kept.text == "Early. late")
        let replaced = merged([pass1([w("early", 0.8, 1.1)], final: true), seg(0, "Early.", 0, 1.0)])
        #expect(replaced.text == "Early.")
    }

    @Test func outOfOrderSegmentsLandInTimeOrder() {
        let snapshot = merged([seg(1, "Second.", 2, 3), seg(0, "First.", 0, 1)])
        #expect(snapshot.runs == [.init(text: "First. Second.", style: .confirmed)])
    }

    @Test func emptySegmentRemovesTheWordsItCovers() {
        let snapshot = merged([pass1([w("uh", 0.2, 0.4)], final: true), seg(0, "", 0, 1)])
        #expect(snapshot.isEmpty)
    }

    @Test func duplicatedSeamTokensAreDropped() {
        // Touching coverages (a forced cut) and no sentence end: "the" straddled the cut.
        let snapshot = merged([seg(0, "we went to the", 0, 1), seg(1, "the store", 1, 2)])
        #expect(snapshot.text == "we went to the store")
    }

    @Test func repeatsAfterASentenceEndAreKeptAtAForcedCut() {
        let snapshot = merged([seg(0, "Should we go? No.", 0, 1), seg(1, "No, we should stay.", 1, 2)])
        #expect(snapshot.text == "Should we go? No. No, we should stay.")
        let question = merged([seg(0, "Really?", 0, 1), seg(1, "Really.", 1, 2)])
        #expect(question.text == "Really? Really.")
        let exclaim = merged([seg(0, "Go!", 0, 1), seg(1, "go now", 1, 2)])
        #expect(exclaim.text == "Go! go now")
    }

    @Test func repeatsAcrossAGapBetweenSegmentsAreKept() {
        // Coverages touch only at a forced cut or when detector boundaries are closer than
        // 2 × padding. A gap means neither happened: no word can be in both segments.
        let snapshot = merged([seg(0, "we went to the", 0, 1), seg(1, "the the store", 1.2, 2)])
        #expect(snapshot.text == "we went to the the the store")
    }

    @Test func forcedCutDedupeIgnoresCaseAndCommas() {
        let snapshot = merged([seg(0, "I think that,", 0, 1), seg(1, "That works", 1.000_5, 2)])
        #expect(snapshot.text == "I think that, works")
    }

    @Test func pass2BeforeThePass1FinalItCoversStillHidesItsWords() {
        let snapshot = merged([
            seg(0, "Ice cream", 0, 1.05),
            pass1([w("I", 0, 0.4), w("scream", 0.4, 1.0), w("today", 1.1, 1.5)], final: true),
        ])
        #expect(snapshot.runs == [.init(text: "Ice cream", style: .confirmed), .init(text: "today", style: .tentative)])
    }

    @Test func coveredVolatileWordIsHidden() {
        let snapshot = merged([
            seg(0, "Ice cream", 0, 1.05),
            pass1([w("scream", 0.4, 1.0), w("to", 1.1, 1.3)], final: false),
        ])
        #expect(snapshot.runs == [.init(text: "Ice cream", style: .confirmed), .init(text: "to", style: .tentative)])
    }

    @Test func seamOverlapIgnoresCaseAndPunctuation() {
        #expect(TranscriptMerger.seamOverlap(["a", "b", "c"], ["b", "c", "d"]) == 2)
        #expect(TranscriptMerger.seamOverlap(["Hello", "there."], ["There,", "friend"]) == 1)
        #expect(TranscriptMerger.seamOverlap(["x"], ["y"]) == 0)
        #expect(TranscriptMerger.seamOverlap([], ["y"]) == 0)
        #expect(TranscriptMerger.seamOverlap(["—"], ["—"]) == 0) // punctuation-only tokens never match
    }

    @Test func uncoveredFinalWordBeforeALaterSegmentIsConfirmed() {
        // "um" fell in a gap pass 2 never heard (silence to the detector, or a skipped segment):
        // nothing will refine it once a later segment has arrived.
        let snapshot = merged([
            pass1([w("Hello.", 0, 0.5), w("um", 1.5, 1.7), w("Bye.", 3.0, 3.4)], final: true),
            seg(0, "Hello.", 0, 1.0),
            seg(2, "Bye.", 2.8, 3.6),
        ])
        #expect(snapshot.runs == [.init(text: "Hello. um Bye.", style: .confirmed)])
    }

    @Test func finalWordAfterTheLastCoverageStaysTentative() {
        let snapshot = merged([
            pass1([w("Hello.", 0, 0.5), w("again", 1.5, 1.9)], final: true),
            seg(0, "Hello.", 0, 1.0),
        ])
        #expect(snapshot.runs == [.init(text: "Hello.", style: .confirmed), .init(text: "again", style: .tentative)])
    }

    @Test func volatileWordBeforeTheLastCoverageStaysTentative() {
        let snapshot = merged([
            seg(1, "Later.", 2.0, 3.0),
            pass1([w("maybe", 1.0, 1.4)], final: false),
        ])
        #expect(snapshot.runs == [.init(text: "maybe", style: .tentative), .init(text: "Later.", style: .confirmed)])
    }

    @Test func finalizeConfirmsEveryRemainingWordWithoutChangingText() {
        var merger = TranscriptMerger(pass1FinalIsConfirmed: false)
        merger.apply(pass1([w("Hello.", 0, 0.5)], final: true))
        merger.apply(seg(0, "Hello.", 0, 1.0))
        merger.apply(pass1([w("again", 1.5, 1.9)], final: true))
        merger.apply(pass1([w("and", 2.0, 2.2)], final: false))
        let before = merger.snapshot
        #expect(!merger.isFinished)
        merger.finalize()
        #expect(merger.isFinished)
        #expect(merger.snapshot.text == before.text)
        #expect(merger.snapshot.runs == [.init(text: "Hello. again and", style: .confirmed)])
    }

    @Test func fallbackModeTreatsPass1FinalAsConfirmed() {
        let snapshot = merged([
            pass1([w("Done.", 0, 0.5)], final: true),
            pass1([w("and", 0.6, 0.8)], final: false),
        ], fallback: true)
        #expect(snapshot.runs == [.init(text: "Done.", style: .confirmed), .init(text: "and", style: .tentative)])
    }

    @Test func cleanedTextReplacesTheSegmentText() {
        var merger = TranscriptMerger(pass1FinalIsConfirmed: false)
        merger.apply(seg(0, "Um, so we go.", 0, 1))
        merger.applyCleaned(index: 0, text: "So we go.")
        #expect(merger.snapshot.text == "So we go.")
    }

    @Test func cleanedLineBreaksSurvive() {
        var merger = TranscriptMerger(pass1FinalIsConfirmed: false)
        merger.apply(seg(0, "Thanks. New paragraph. Best, Sam", 0, 1))
        merger.applyCleaned(index: 0, text: "Thanks.\n\nBest, Sam")
        #expect(merger.snapshot.text == "Thanks.\n\nBest, Sam")
    }

    @Test func cleanedTextForAnUnknownSegmentIsIgnored() {
        var merger = TranscriptMerger(pass1FinalIsConfirmed: false)
        merger.applyCleaned(index: 3, text: "Nothing")
        #expect(merger.snapshot.isEmpty)
    }

    @Test func contextIsTheEarlierSegmentsCleanedText() {
        var merger = TranscriptMerger(pass1FinalIsConfirmed: false)
        merger.apply(seg(0, "Um, first.", 0, 1))
        merger.apply(seg(1, "second", 1.5, 2))
        merger.apply(seg(2, "third", 2.5, 3))
        merger.applyCleaned(index: 0, text: "First.")
        #expect(merger.contextBefore(segmentIndex: 2) == "First. second")
        #expect(merger.contextBefore(segmentIndex: 0) == "")
        #expect(merger.contextBefore(segmentIndex: 2, maxCharacters: 6) == "second")
    }
    @Test func seamDedupeComparesOnlyTheTextNextToTheSeamAcrossALineBreak() {
        // Touching coverages (a forced cut): the seam word may repeat.
        let left = merged([seg(0, "Hello there\nnext", 0, 1), seg(1, "next steps", 1, 2)])
        #expect(left.text == "Hello there\nnext steps")
        let right = merged([seg(0, "we said hello", 0, 1), seg(1, "hello\nWorld is big", 1, 2)])
        #expect(right.text == "we said hello\nWorld is big")
    }

    @Test func noSpaceIsAddedNextToALineBreak() {
        var merger = TranscriptMerger(pass1FinalIsConfirmed: false)
        merger.apply(seg(0, "Thanks.\n", 0, 1))
        merger.apply(seg(1, "\nBye.", 1.5, 2))
        merger.apply(seg(2, "Done.", 2.5, 3))
        #expect(merger.snapshot.text == "Thanks.\n\nBye. Done.")
        merger.apply(pass1([w("more", 3.5, 4)], final: true))
        merger.applyCleaned(index: 2, text: "Done.\n")
        #expect(merger.snapshot.text == "Thanks.\n\nBye. Done.\nmore")
    }

    @Test func seamBreakBeforeAConjunctionIsJoinedWhenEnabled() {
        let events = [seg(0, "The ID is missing.", 0, 1.2), seg(1, "But it should work.", 2, 3)]
        #expect(merged(events, joinsSeams: true).text == "The ID is missing, but it should work.")
        #expect(merged(events).text == "The ID is missing. But it should work.")
    }

    @Test func seamJoinUsesCleanedTextAndOnlyAdjacentSegments() {
        var merger = TranscriptMerger(pass1FinalIsConfirmed: false, joinsSentencesAtSeams: true)
        merger.apply(seg(0, "It is closed.", 0, 1))
        merger.apply(seg(1, "Um, and the garage reopens.", 2, 3))
        merger.applyCleaned(index: 1, text: "And the garage reopens.")
        #expect(merger.snapshot.text == "It is closed, and the garage reopens.")
        // A pass-1 word between the segments: they are not adjacent, nothing is joined.
        merger.apply(pass1([w("Yes.", 3.2, 3.5)], final: true))
        merger.apply(seg(2, "And done.", 3.6, 4))
        #expect(merger.snapshot.text == "It is closed, and the garage reopens. Yes. And done.")
    }

    @Test func seamJoinSkipsAnEmptyCleanedSegment() {
        var merger = TranscriptMerger(pass1FinalIsConfirmed: false, joinsSentencesAtSeams: true)
        merger.apply(seg(0, "It works.", 0, 1))
        merger.apply(seg(1, "Um.", 1.5, 2))
        merger.applyCleaned(index: 1, text: "")
        merger.apply(seg(2, "And it is fast.", 2.5, 3))
        #expect(merger.snapshot.text == "It works, and it is fast.")
    }
}

extension TranscriptMergerTests {
    @Test func restartSplitAtAPauseIsDroppedWhenEnabled() {
        let events = [seg(0, "Thanks for coming. I want to.", 0, 1), seg(1, "I want to say thanks.", 2, 3)]
        #expect(merged(events, dropsRestarts: true).text == "Thanks for coming. I want to say thanks.")
        #expect(merged(events).text == "Thanks for coming. I want to. I want to say thanks.")
    }

    @Test func aSegmentThatIsOnlyTheRestartGoesAndTheSeamBeforeItStillJoins() {
        let events = [seg(0, "It is closed.", 0, 1), seg(1, "And the.", 2, 3), seg(2, "And the garage reopens.", 4, 5)]
        let snapshot = merged(events, joinsSeams: true, dropsRestarts: true)
        #expect(snapshot.text == "It is closed, and the garage reopens.")
        #expect(snapshot.runs.count == 1)
        #expect(merged([seg(0, "I want to.", 0, 1), seg(1, "I want to go.", 2, 3)], dropsRestarts: true).text == "I want to go.")
    }

    @Test func restartDropThenSeamJoin() {
        let events = [seg(0, "We met. And.", 0, 1), seg(1, "And then we left.", 2, 3)]
        #expect(merged(events, joinsSeams: true, dropsRestarts: true).text == "We met, and then we left.")
    }

    @Test func restartDropNeedsAdjacentSegmentsAndASentenceStart() {
        // A pass-1 word between the segments.
        var merger = TranscriptMerger(pass1FinalIsConfirmed: false, dropsRestartsAtSeams: true)
        merger.apply(seg(0, "I want to.", 0, 1))
        merger.apply(pass1([w("well", 1.2, 1.5)], final: true))
        merger.apply(seg(1, "I want to go.", 2, 3))
        #expect(merger.snapshot.text == "I want to. well I want to go.")
        // The previous segment continues a sentence begun before it: "the dog" is no restart.
        let continued = [seg(0, "I saw", 0, 1), seg(1, "the dog.", 2, 3), seg(2, "The dog ran away.", 4, 5)]
        #expect(merged(continued, dropsRestarts: true).text == "I saw the dog. The dog ran away.")
    }

    @Test func restartDropUsesCleanedTextAndSkipsAnEmptySegment() {
        var merger = TranscriptMerger(pass1FinalIsConfirmed: false, dropsRestartsAtSeams: true)
        merger.apply(seg(0, "Um, we should.", 0, 1))
        merger.apply(seg(1, "Um.", 1.5, 2))
        merger.apply(seg(2, "We should go.", 2.5, 3))
        #expect(merger.snapshot.text == "Um, we should. Um. We should go.")
        merger.applyCleaned(index: 0, text: "We should.")
        merger.applyCleaned(index: 1, text: "")
        #expect(merger.snapshot.text == "We should go.")
    }

    @Test func restartChainsAcrossSegmentsAllGo() {
        let events = [seg(0, "I want to.", 0, 1), seg(1, "I want to.", 2, 3), seg(2, "I want to go.", 4, 5)]
        #expect(merged(events, dropsRestarts: true).text == "I want to go.")
        let longer = [seg(0, "Hi. We should.", 0, 1), seg(1, "We should.", 2, 3), seg(2, "We should go.", 4, 5)]
        #expect(merged(longer, dropsRestarts: true).text == "Hi. We should go.")
    }

    @Test func aShortAnswerToAQuestionIsKept() {
        let events = [seg(0, "Do we need tests?", 0, 1), seg(1, "We should.", 2, 3), seg(2, "We should also add docs.", 4, 5)]
        #expect(merged(events, dropsRestarts: true).text == "Do we need tests? We should. We should also add docs.")
        let inOne = [seg(0, "Can we ship? We can.", 0, 1), seg(1, "We can ship tomorrow.", 2, 3)]
        #expect(merged(inOne, dropsRestarts: true).text == "Can we ship? We can. We can ship tomorrow.")
        // A closing quote or a line break after the question changes nothing.
        for question in ["She asked \"can we ship?\"", "Can we ship?\n", "\u{201C}Can we ship?\u{201D}\n\n"] {
            let events = [seg(0, question, 0, 1), seg(1, "We can.", 2, 3), seg(2, "We can ship tomorrow.", 4, 5)]
            #expect(merged(events, dropsRestarts: true).text.contains("We can. We can ship tomorrow."), "\(question)")
        }
    }

    @Test func theSegmentAfterADropStartsASentence() {
        let events = [seg(0, "Done. we should", 0, 1), seg(1, "we should go now.", 2, 3)]
        #expect(merged(events, dropsRestarts: true).text == "Done. We should go now.")
        #expect(merged([seg(0, "we should,", 0, 1), seg(1, "we should go.", 2, 3)], dropsRestarts: true).text
            == "We should go.")
    }

    @Test func restartDropKeepsALineBreakBeforeIt() {
        let events = [seg(0, "Thanks.\nWe need to.", 0, 1), seg(1, "We need to go.", 2, 3)]
        #expect(merged(events, dropsRestarts: true).text == "Thanks.\nWe need to go.")
    }
}

/// The seam join runs on every snapshot, over text that grows with the dictation.
@Suite struct TranscriptMergerPerformanceTests {
    @Test func snapshotWithManyJoinedSeamsIsQuick() {
        var merger = TranscriptMerger(pass1FinalIsConfirmed: false, joinsSentencesAtSeams: true)
        for index in 0..<300 {
            let text = index.isMultiple(of: 2) ? "We checked the build on the main branch today." : "And the tests passed again."
            let start = Double(index) * 2
            merger.apply(.pass2(ConfirmedSegment(index: index, text: text, coverage: TimeSpan(start: start, end: start + 1))))
        }
        _ = merger.snapshot
        let clock = ContinuousClock()
        let start = clock.now
        let text = merger.snapshot.text
        let elapsed = clock.now - start
        #expect(elapsed < .milliseconds(100), "took \(elapsed)")
        #expect(text.components(separatedBy: "today, and the tests").count == 151)
    }
    @Test func snapshotWithManyDroppedRestartsIsQuick() {
        var merger = TranscriptMerger(pass1FinalIsConfirmed: false, joinsSentencesAtSeams: true, dropsRestartsAtSeams: true)
        for index in 0..<600 {
            let text = index.isMultiple(of: 2) ? "We checked the build today. We should." : "We should ship it on Friday."
            let start = Double(index) * 2
            merger.apply(.pass2(ConfirmedSegment(index: index, text: text, coverage: TimeSpan(start: start, end: start + 1))))
        }
        #expect(merger.snapshot.text.components(separatedBy: "today. We should ship").count == 301)
        // Later snapshots (one per transcript event) reuse the drop decisions.
        let clock = ContinuousClock()
        let start = clock.now
        let text = merger.snapshot.text
        let elapsed = clock.now - start
        // About 7 ms in a debug build and 3 ms in release on an M4 Max.
        #expect(elapsed < .milliseconds(50), "took \(elapsed)")
        #expect(!text.contains("We should. We should"))
    }
}
