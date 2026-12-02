import Foundation
import Synchronization
import Testing
@testable import ZclackCore

private struct ModelFailure: Error {}

private struct FakeModel: TextCleaner {
    let respond: @Sendable (String, CleanupContext) async throws -> String
    func clean(_ text: String, context: CleanupContext) async throws -> String {
        try await respond(text, context)
    }
}

private final class Flag: Sendable {
    private let value = Mutex(false)
    func set() { value.withLock { $0 = true } }
    var isSet: Bool { value.withLock { $0 } }
}

private final class Seen: Sendable {
    private let contexts = Mutex<[CleanupContext]>([])
    func add(_ context: CleanupContext) { contexts.withLock { $0.append(context) } }
    var all: [CleanupContext] { contexts.withLock { $0 } }
}

@Suite struct CleanupPipelineTests {
    @Test func rulesOnly() async {
        let outcome = await CleanupPipeline(rules: true, model: nil).clean("um, so we go", context: CleanupContext())
        #expect(outcome == CleanupOutcome(text: "So we go", source: .rules, rejection: nil))
    }

    @Test func nothingEnabledLeavesTextAlone() async {
        let pipeline = CleanupPipeline(rules: false, model: nil)
        #expect(!pipeline.isActive)
        let outcome = await pipeline.clean("um, so", context: CleanupContext())
        #expect(outcome == CleanupOutcome(text: "um, so", source: .none, rejection: nil))
    }

    @Test func acceptedModelOutputIsUsed() async {
        let model = FakeModel { _, _ in "I want to go to the store." }
        let outcome = await CleanupPipeline(rules: true, model: model)
            .clean("I want, I want to go to the store.", context: CleanupContext())
        #expect(outcome == CleanupOutcome(text: "I want to go to the store.", source: .model, rejection: nil))
    }

    @Test func modelOutputThatChangesMeaningFallsBackToRules() async {
        let model = FakeModel { _, _ in "I want to go." }
        let outcome = await CleanupPipeline(rules: true, model: model).clean("I don't want to go.", context: CleanupContext())
        #expect(outcome.text == "I don't want to go.")
        #expect(outcome.source == .rules)
        #expect(outcome.rejection == "negation changed")
    }

    @Test func slowModelTimesOutWithinTheBudget() async {
        let model = FakeModel { text, _ in
            try await Task.sleep(for: .seconds(5))
            return text
        }
        let clock = ContinuousClock()
        let start = clock.now
        let outcome = await CleanupPipeline(rules: true, model: model, budget: .milliseconds(50))
            .clean("um, hello there", context: CleanupContext())
        #expect(clock.now - start < .seconds(1))
        #expect(outcome == CleanupOutcome(text: "Hello there", source: .rules, rejection: "timed out"))
    }

    private static func words(_ count: Int) -> String {
        (0..<count).map { "word\($0)" }.joined(separator: " ") + "."
    }

    @Test func budgetScalesWithLength() {
        let pipeline = CleanupPipeline(rules: true, model: nil)
        #expect(pipeline.budget(for: Self.words(10)) == .milliseconds(800))
        #expect(pipeline.budget(for: Self.words(40)) == .milliseconds(800))
        #expect(pipeline.budget(for: Self.words(41)) == .milliseconds(810))
        #expect(pipeline.budget(for: Self.words(100)) == .milliseconds(1400))
        #expect(pipeline.budget(for: Self.words(300)) == .seconds(2))
        let custom = CleanupPipeline(
            rules: true, model: nil, budget: .milliseconds(100), perWordBudget: .milliseconds(1), maxBudget: .milliseconds(150))
        #expect(custom.budget(for: Self.words(90)) == .milliseconds(150))
        // A base budget above the cap is never cut down.
        let generous = CleanupPipeline(rules: true, model: nil, budget: .seconds(10))
        #expect(generous.budget(for: Self.words(5)) == .seconds(10))
    }

    @Test func aLongSegmentGetsTheLongerBudget() async {
        let model = FakeModel { text, _ in
            try await Task.sleep(for: .milliseconds(1200))
            return text.replacingOccurrences(of: "the the", with: "the")
        }
        let text = "We tested the the build. " + Self.words(95)
        let outcome = await CleanupPipeline(rules: true, model: model).refine(text, context: CleanupContext())
        #expect(outcome.source == .model)
        #expect(outcome.text.hasPrefix("We tested the build. "))
    }

    @Test func aShortSegmentKeepsTheBaseBudget() async {
        let model = FakeModel { text, _ in
            try await Task.sleep(for: .milliseconds(1200))
            return text
        }
        let clock = ContinuousClock()
        let start = clock.now
        let outcome = await CleanupPipeline(rules: true, model: model).refine(Self.words(10), context: CleanupContext())
        let elapsed = clock.now - start
        // "timed out" already shows the 1.2 s model call did not get to finish (no longer budget).
        #expect(outcome == CleanupOutcome(text: Self.words(10), source: .rules, rejection: "timed out"))
        #if DEBUG
        // Debug builds run alongside other suites; a loaded machine adds wake-up delay.
        let upper = Duration.milliseconds(1500)
        #else
        let upper = Duration.milliseconds(1100)
        #endif
        #expect(elapsed >= .milliseconds(750) && elapsed < upper, "took \(elapsed)")
    }

    @Test func failingModelFallsBackToRules() async {
        let model = FakeModel { _, _ in throw ModelFailure() }
        let outcome = await CleanupPipeline(rules: true, model: model).clean("hello there", context: CleanupContext())
        #expect(outcome.source == .rules)
        #expect(outcome.text == "Hello there")
        #expect(outcome.rejection?.contains("ModelFailure") == true)
    }

    @Test func modelOutputIsRuleCleanedAgain() async {
        let model = FakeModel { _, _ in "i think so" }
        let outcome = await CleanupPipeline(rules: true, model: model).clean("I think so", context: CleanupContext())
        #expect(outcome == CleanupOutcome(text: "I think so", source: .model, rejection: nil))
    }

    @Test func modelGetsTheContextAndRulesRespectContinuation() async {
        let seen = Seen()
        let model = FakeModel { text, context in
            seen.add(context)
            return text
        }
        let context = CleanupContext(previousText: "and then we")
        #expect(context.continuesSentence)
        let outcome = await CleanupPipeline(rules: true, model: model).clean("left early.", context: context)
        #expect(outcome.text == "left early.")
        #expect(seen.all == [context])
    }

    @Test func lineBreaksTheModelDropsAtTheEdgesAreRestored() async {
        let model = FakeModel { text, _ in text.trimmingCharacters(in: .whitespacesAndNewlines) }
        let outcome = await CleanupPipeline(rules: true, model: model)
            .clean("New line. Next point.", context: CleanupContext())
        #expect(outcome == CleanupOutcome(text: "\nNext point.", source: .model, rejection: nil))
    }

    @Test func modelOutputThatMergesLinesFallsBackToRules() async {
        let model = FakeModel { _, _ in "Thanks. Best, Sam" }
        let outcome = await CleanupPipeline(rules: true, model: model)
            .clean("Thanks. New paragraph. Best, Sam", context: CleanupContext())
        #expect(outcome == CleanupOutcome(text: "Thanks.\n\nBest, Sam", source: .rules, rejection: "line breaks changed"))
    }

    @Test func continuingTextKeepsItsLowercaseStartAndOpenEnd() async {
        let model = FakeModel { _, _ in "Left early." }
        let outcome = await CleanupPipeline(rules: true, model: model)
            .clean("left early", context: CleanupContext(previousText: "and then we"))
        #expect(outcome == CleanupOutcome(text: "left early", source: .model, rejection: nil))
    }

    @Test func addedTerminalPunctuationIsDroppedForAnOpenSegment() async {
        let model = FakeModel { _, _ in "So we went to the." }
        let outcome = await CleanupPipeline(rules: true, model: model)
            .clean("so we went to the", context: CleanupContext())
        #expect(outcome == CleanupOutcome(text: "So we went to the", source: .model, rejection: nil))
    }

    @Test(arguments: [",", ";", ":"])
    func aTrailingPauseTheModelTurnsIntoAPeriodIsPutBack(_ mark: String) async {
        let model = FakeModel { text, _ in String(text.dropLast()) + "." }
        let outcome = await CleanupPipeline(rules: true, model: model)
            .refine("First we test the build\(mark)", context: CleanupContext())
        #expect(outcome == CleanupOutcome(text: "First we test the build\(mark)", source: .model, rejection: nil))
    }

    @Test func theGuardSeesTheRuleCleanedModelOutput() async {
        // Raw, this adds words; after the rules it is the same text.
        let model = FakeModel { _, _ in "um, uh, I think so" }
        let outcome = await CleanupPipeline(rules: true, model: model).clean("I think so", context: CleanupContext())
        #expect(outcome == CleanupOutcome(text: "I think so", source: .model, rejection: nil))
    }

    @Test func rulesOnlyAndRefineSplitTheSteps() async {
        let model = FakeModel { _, _ in "I want to go to the store." }
        let pipeline = CleanupPipeline(rules: true, model: model)
        let base = pipeline.rulesOnly("um, I want, I want to go to the store.", context: CleanupContext())
        #expect(base == CleanupOutcome(text: "I want, I want to go to the store.", source: .rules, rejection: nil))
        let refined = await pipeline.refine(base.text, context: CleanupContext())
        #expect(refined == CleanupOutcome(text: "I want to go to the store.", source: .model, rejection: nil))
        let noModel = await CleanupPipeline(rules: false, model: nil).refine("um, hi", context: CleanupContext())
        #expect(noModel == CleanupOutcome(text: "um, hi", source: .none, rejection: nil))
    }

    @Test func cancellingTheCallerCancelsTheModel() async {
        let cancelled = Flag()
        let caller = Task {
            await CleanupPipeline.run(within: .seconds(10)) {
                do {
                    try await Task.sleep(for: .seconds(5))
                } catch {
                    cancelled.set()
                    throw error
                }
                return "late"
            }
        }
        try? await Task.sleep(for: .milliseconds(50))
        let clock = ContinuousClock()
        let start = clock.now
        caller.cancel()
        let result = await caller.value
        #expect(clock.now - start < .milliseconds(500))
        #expect(result == .failed("cancelled"))
        let deadline = clock.now + .seconds(1)
        while !cancelled.isSet, clock.now < deadline { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(cancelled.isSet)
    }

    @Test func aModelThatIgnoresCancellationStillLetsTheCallerGo() async {
        let caller = Task {
            await CleanupPipeline.run(within: .seconds(10)) {
                let end = ContinuousClock.now + .milliseconds(500)
                while ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(10)) }
                return "late"
            }
        }
        try? await Task.sleep(for: .milliseconds(20))
        let clock = ContinuousClock()
        let start = clock.now
        caller.cancel()
        #expect(await caller.value == .failed("cancelled"))
        #expect(clock.now - start < .milliseconds(300))
    }

    @Test func sentenceEndOrLineBreakEndsTheContext() {
        #expect(!CleanupContext(previousText: "Done.").continuesSentence)
        #expect(!CleanupContext(previousText: "Done.\n").continuesSentence)
        #expect(!CleanupContext(previousText: "").continuesSentence)
    }
}
