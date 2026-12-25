import Testing
@testable import ZclackCore
import ZclackCoreTestSupport

/// How long the cleanup pipeline may take. Run alone: see Tools/ci/run-all.sh.
@Suite struct CleanupPipelineTimingTests {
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

    @Test func aLongSegmentGetsTheLongerBudget() async {
        let model = FakeModel { text, _ in
            try await Task.sleep(for: .milliseconds(1200))
            return text.replacingOccurrences(of: "the the", with: "the")
        }
        let text = "We tested the the build. " + numberedWords(95)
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
        let outcome = await CleanupPipeline(rules: true, model: model).refine(numberedWords(10), context: CleanupContext())
        let elapsed = clock.now - start
        // "timed out" already shows the 1.2 s model call did not get to finish (no longer budget).
        #expect(outcome == CleanupOutcome(text: numberedWords(10), source: .rules, rejection: "timed out"))
        #if DEBUG
        // Debug builds run alongside other suites; a loaded machine adds wake-up delay.
        let upper = Duration.milliseconds(1500)
        #else
        let upper = Duration.milliseconds(1100)
        #endif
        #expect(elapsed >= .milliseconds(750) && elapsed < upper, "took \(elapsed)")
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
}
