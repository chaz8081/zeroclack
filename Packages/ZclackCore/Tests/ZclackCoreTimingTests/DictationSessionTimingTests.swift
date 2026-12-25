import Testing
@testable import ZclackCore
import ZclackCoreTestSupport

/// How long a `DictationSession` may take. Run alone: see Tools/ci/run-all.sh.
@MainActor
@Suite struct DictationSessionTimingTests {
    private let capture = FakeCapture()
    private let inserter = RecordingInserter()

    private func session(deadline: Duration = .milliseconds(1500)) -> DictationSession {
        DictationSession(capture: capture, inserter: inserter, stopDeadline: deadline)
    }

    @Test func runIsCancelledWhenTheDeadlinePasses() async throws {
        let done = Steps()
        let session = session(deadline: .milliseconds(100))
        session.start(with: SlowTail(done: done))
        capture.send()
        #expect(await eventually { session.snapshot.text == "rough" })
        let result = try #require(await session.stop())
        #expect(result.hitDeadline)
        #expect(result.text == "rough")
        let stopped = ContinuousClock.now
        #expect(await eventually { session.phase == .idle })
        #expect(ContinuousClock.now - stopped < .seconds(1))
        let stepsAtIdle = done.value
        #expect(stepsAtIdle <= 1)
        try await Task.sleep(for: .milliseconds(700))
        #expect(done.value == stepsAtIdle) // the tail stopped instead of running on unseen
        #expect(session.lastResult == result) // the cancelled run does not report a failure
    }

    @Test func stopWaitsAtMostTheCleanupDeadline() async throws {
        let session = DictationSession(capture: capture, inserter: inserter, cleanupDeadline: .milliseconds(100))
        let pipeline = CleanupPipeline(rules: true, model: SlowCleaner(delay: .seconds(5)), budget: .seconds(10))
        session.start(with: Scripted(refines: true, atEnd: [segment(0, "um, hello", 0, 1)]), cleanup: pipeline)
        let clock = ContinuousClock()
        let start = clock.now
        let result = try #require(await session.stop())
        #expect(clock.now - start < .seconds(1))
        #expect(result.text == "Hello") // the final rules pass still ran
    }

    @Test func rulesApplyAtOnceAndTheModelRefinesLater() async throws {
        // The model takes 1 s; the rules text must show well before that, even on a loaded machine.
        let model = ScriptedCleaner(delay: .seconds(1)) { $0.replacingOccurrences(of: "go.", with: "leave.") }
        let session = session()
        session.start(with: Scripted(refines: true, perChunk: [segment(0, "Um, so we should go.", 0, 1)]),
                      cleanup: CleanupPipeline(rules: true, model: model, budget: .seconds(2)))
        let sent = ContinuousClock.now
        capture.send()
        #expect(await eventually { session.snapshot.text == "So we should go." })
        #expect(ContinuousClock.now - sent < .milliseconds(800)) // did not wait for the model
        #expect(await eventually { session.snapshot.text == "So we should leave." })
        let result = try #require(await session.stop())
        #expect(result.text == "So we should leave.")
    }

    @Test func aLongSegmentGetsTheLongerModelBudgetWhileListening() async throws {
        let model = ScriptedCleaner(delay: .milliseconds(1200)) { $0.replacingOccurrences(of: "really really", with: "really") }
        let session = session()
        session.start(with: Scripted(refines: true, perChunk: [segment(0, longTestSegment, 0, 30)]),
                      cleanup: CleanupPipeline(rules: true, model: model))
        capture.send()
        #expect(await eventually { session.snapshot.text.hasPrefix("We really tested the build. ") })
        let result = try #require(await session.stop())
        #expect(result.text.hasPrefix("We really tested the build. "))
    }

    @Test func stopWaitsAtMostTheCleanupDeadlineForALongSegment() async throws {
        // Within the long segment's 1.4 s budget the model would be used; stop does not wait for it.
        let model = ScriptedCleaner(delay: .milliseconds(1200)) { $0.replacingOccurrences(of: "really really", with: "really") }
        let session = session() // default cleanupDeadline: 0.8 s
        session.start(with: Scripted(refines: true, perChunk: [segment(0, longTestSegment, 0, 30)]),
                      cleanup: CleanupPipeline(rules: true, model: model))
        capture.send()
        #expect(await eventually { model.count == 1 })
        let clock = ContinuousClock()
        let start = clock.now
        let result = try #require(await session.stop())
        let elapsed = clock.now - start
        #expect(elapsed < .milliseconds(1000), "took \(elapsed)")
        #expect(result.text == RuleCleaner.clean(longTestSegment)) // the rules text
        #expect(result.text.hasPrefix("We really really tested the build. Word0 "))
    }

    @Test func stopWithRulesOnlyDoesNotWaitForCleanup() async throws {
        let session = session()
        session.start(with: Scripted(refines: true, perChunk: [segment(0, "Um, hi there.", 0, 1)]),
                      cleanup: CleanupPipeline(rules: true, model: nil))
        capture.send()
        #expect(await eventually { session.snapshot.text == "Hi there." })
        let clock = ContinuousClock()
        let start = clock.now
        let result = try #require(await session.stop())
        #expect(clock.now - start < .milliseconds(400)) // waiting for cleanup would take 800 ms
        #expect(result.text == "Hi there.")
    }
}
