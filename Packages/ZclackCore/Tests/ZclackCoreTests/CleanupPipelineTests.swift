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

    @Test func sentenceEndOrLineBreakEndsTheContext() {
        #expect(!CleanupContext(previousText: "Done.").continuesSentence)
        #expect(!CleanupContext(previousText: "Done.\n").continuesSentence)
        #expect(!CleanupContext(previousText: "").continuesSentence)
    }
}
