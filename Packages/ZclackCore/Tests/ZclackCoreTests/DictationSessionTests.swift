import Foundation
import Synchronization
import Testing
@testable import ZclackCore

private struct MicFailure: Error {}

/// An error whose description is already written for the user.
private struct WrittenForUsers: LocalizedError {
    var errorDescription: String? { "Ask your administrator to allow the microphone." }
}
private struct EngineFailure: Error {}

private final class FakeCapture: AudioCapture, @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: AsyncStream<AudioChunk>.Continuation?
    private var next = 0
    private var _starts = 0
    private var _stops = 0
    private var _interruption: CaptureInterruption?
    var failStart = false
    /// Thrown by `start()` in place of the usual failure.
    var startError: (any Error)?
    /// Reported whether or not the capture runs: the session must gate it.
    let level: Float = 0.5

    var starts: Int { lock.withLock { _starts } }
    var stops: Int { lock.withLock { _stops } }

    func start() throws -> AsyncStream<AudioChunk> {
        if let startError { throw startError }
        if failStart { throw MicFailure() }
        let (stream, continuation) = AsyncStream<AudioChunk>.makeStream()
        lock.withLock {
            self.continuation = continuation
            next = 0
            _starts += 1
            _interruption = nil
        }
        return stream
    }

    var interruption: CaptureInterruption? { lock.withLock { _interruption } }

    /// Ends the stream by itself, like the microphone after the input device changed.
    func interrupt(_ reason: CaptureInterruption) {
        lock.withLock {
            _interruption = reason
            continuation?.finish()
            continuation = nil
        }
    }

    func stop() {
        lock.withLock {
            _stops += 1
            continuation?.finish()
            continuation = nil
        }
    }

    /// Sends 100 ms of silence.
    func send() {
        lock.withLock {
            continuation?.yield(AudioChunk(samples: Array(repeating: 0, count: 1600), startSample: next))
            next += 1600
        }
    }
}

/// Holds a run open until `open()`. Ignores cancellation, like an engine call that cannot be
/// interrupted, so the run outlives the stop deadline even after the session cancels it.
private final class Gate: Sendable {
    private let state = Mutex<(open: Bool, waiters: [CheckedContinuation<Void, Never>])>((false, []))
    func open() {
        let waiters = state.withLock { state in
            state.open = true
            defer { state.waiters = [] }
            return state.waiters
        }
        waiters.forEach { $0.resume() }
    }
    func wait() async {
        await withCheckedContinuation { continuation in
            let resumeNow = state.withLock { state in
                if !state.open { state.waiters.append(continuation) }
                return state.open
            }
            if resumeNow { continuation.resume() }
        }
    }
}

/// Counts finished steps of a slow tail.
private final class Steps: Sendable {
    private let count = Mutex(0)
    func step() { count.withLock { $0 += 1 } }
    var value: Int { count.withLock { $0 } }
}

/// After the audio ends, works through `steps` cancellable sleeps (like pass 2 refining a
/// backlog of segments one at a time).
private struct SlowTail: DictationRecognizer {
    let refines = true
    let done: Steps
    var steps = 10
    var step: Duration = .milliseconds(300)

    func run(audio: AsyncStream<AudioChunk>, emit: @escaping @Sendable (TranscriptEvent) -> Void) async throws {
        for await _ in audio { emit(final("rough", 0, 1)) }
        for _ in 0..<steps {
            try await Task.sleep(for: step)
            done.step()
        }
    }
}

private struct Scripted: DictationRecognizer {
    var refines = false
    var perChunk: [TranscriptEvent] = []
    var atEnd: [TranscriptEvent] = []
    var gate: Gate?
    var afterGate: [TranscriptEvent] = []
    var failImmediately = false
    /// Emits `atEnd` right away, then fails (an engine dying mid-dictation).
    var failAfterAtEnd = false

    func run(audio: AsyncStream<AudioChunk>, emit: @escaping @Sendable (TranscriptEvent) -> Void) async throws {
        if failImmediately { throw EngineFailure() }
        if failAfterAtEnd {
            atEnd.forEach(emit)
            throw EngineFailure()
        }
        for await _ in audio { perChunk.forEach(emit) }
        atEnd.forEach(emit)
        if let gate { await gate.wait() }
        afterGate.forEach(emit)
    }
}

@MainActor
private final class RecordingInserter: TextInserter {
    var texts: [String] = []
    var outcome: InsertionOutcome = .pasted
    var isSecureInputActive = false
    func insert(_ text: String) async -> InsertionOutcome {
        texts.append(text)
        return outcome
    }
}

private func final(_ text: String, _ start: Double, _ end: Double) -> TranscriptEvent {
    let span = TimeSpan(start: start, end: end)
    let words = TimedTokenizer.words(from: [.init(text: text, span: span)], fallback: span)
    return .pass1(Pass1Result(text: text, words: words, span: span, isFinal: true))
}

private func volatile(_ text: String, _ start: Double, _ end: Double) -> TranscriptEvent {
    let span = TimeSpan(start: start, end: end)
    let words = TimedTokenizer.words(from: [.init(text: text, span: span)], fallback: span)
    return .pass1(Pass1Result(text: text, words: words, span: span, isFinal: false))
}

@MainActor
private func eventually(_ condition: () -> Bool) async -> Bool {
    let clock = ContinuousClock()
    let end = clock.now + .seconds(2)
    while clock.now < end {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}

private struct SlowCleaner: TextCleaner {
    let delay: Duration
    func clean(_ text: String, context: CleanupContext) async throws -> String {
        try await Task.sleep(for: delay)
        return text
    }
}

private actor CleanOrder {
    var inputs: [String] = []
    var contexts: [String] = []
    func record(_ text: String, _ context: CleanupContext) {
        inputs.append(text)
        contexts.append(context.previousText)
    }
}

private struct RecordingCleaner: TextCleaner {
    let order: CleanOrder
    func clean(_ text: String, context: CleanupContext) async throws -> String {
        await order.record(text, context)
        return text
    }
}

/// Counts calls, waits `delay` (cancellable, or not), then returns `transform(text)`.
private final class ScriptedCleaner: TextCleaner {
    private let calls = Mutex(0)
    let delay: Duration
    let ignoresCancellation: Bool
    let transform: @Sendable (String) -> String

    init(delay: Duration, ignoresCancellation: Bool = false, transform: @escaping @Sendable (String) -> String = { $0 }) {
        self.delay = delay
        self.ignoresCancellation = ignoresCancellation
        self.transform = transform
    }

    var count: Int { calls.withLock { $0 } }

    func clean(_ text: String, context: CleanupContext) async throws -> String {
        calls.withLock { $0 += 1 }
        if ignoresCancellation {
            let end = ContinuousClock.now + delay
            while ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(10)) }
        } else {
            try await Task.sleep(for: delay)
        }
        return transform(text)
    }
}

private func segment(_ index: Int, _ text: String, _ start: Double, _ end: Double) -> TranscriptEvent {
    .pass2(ConfirmedSegment(index: index, text: text, coverage: TimeSpan(start: start, end: end)))
}

@MainActor
@Suite struct DictationSessionTests {
    private let capture = FakeCapture()
    private let inserter = RecordingInserter()

    private func session(deadline: Duration = .milliseconds(1500)) -> DictationSession {
        DictationSession(capture: capture, inserter: inserter, stopDeadline: deadline)
    }

    @Test func stopInsertsTheMergedText() async throws {
        let session = session()
        #expect(session.start(with: Scripted(atEnd: [final("Hello world.", 0, 1)])))
        #expect(session.phase == .listening)
        capture.send()
        let result = try #require(await session.stop())
        #expect(result == DictationResult(
            text: "Hello world.", outcome: .pasted, hitDeadline: false, failure: nil, duration: result.duration))
        #expect(inserter.texts == ["Hello world."])
        #expect(session.phase == .idle)
        #expect(capture.stops == 1)
    }

    @Test func snapshotUpdatesWhileListening() async {
        let session = session()
        session.start(with: Scripted(perChunk: [volatile("hi", 0, 0.1)]))
        capture.send()
        #expect(await eventually { session.snapshot.text == "hi" })
        #expect(session.snapshot.runs.first?.style == .tentative)
        await session.stop()
    }

    @Test func secondStartWhileListeningIsRefused() async {
        let session = session()
        #expect(session.start(with: Scripted()))
        #expect(!session.start(with: Scripted()))
        #expect(capture.starts == 1)
        await session.stop()
    }

    @Test func emptyTranscriptInsertsNothing() async throws {
        let session = session()
        session.start(with: Scripted())
        let result = try #require(await session.stop())
        #expect(result.outcome == nil)
        #expect(inserter.texts.isEmpty)
    }

    @Test func pass2BeforeTheDeadlineReplacesPass1() async throws {
        let session = session()
        session.start(with: Scripted(refines: true, atEnd: [
            final("eye scream", 0, 1),
            .pass2(ConfirmedSegment(index: 0, text: "Ice cream", coverage: TimeSpan(start: 0, end: 1.2))),
        ]))
        let result = try #require(await session.stop())
        #expect(result.text == "Ice cream")
        #expect(!result.hitDeadline)
    }

    @Test func normalStopConfirmsTheRemainingPass1Words() async throws {
        let session = session()
        session.start(with: Scripted(refines: true, perChunk: [
            final("Hello.", 0, 1),
            .pass2(ConfirmedSegment(index: 0, text: "Hello.", coverage: TimeSpan(start: 0, end: 1.2))),
            final("still gray", 2, 3),
        ]))
        capture.send()
        #expect(await eventually { session.snapshot.text == "Hello. still gray" })
        #expect(session.snapshot.runs.last?.style == .tentative)
        let result = try #require(await session.stop())
        #expect(!result.hitDeadline)
        // Inserted text is final: a kept panel must not show it gray.
        #expect(session.snapshot.runs == [.init(text: "Hello. still gray", style: .confirmed)])
    }

    @Test func isRefiningFollowsTheRecognizer() async {
        let session = session()
        #expect(!session.isRefining)
        session.start(with: Scripted(refines: true))
        #expect(session.isRefining)
        await session.stop()
        session.start(with: Scripted(refines: false))
        #expect(!session.isRefining)
        await session.stop()
    }

    @Test func deadlineFallsBackToPass1TextAndBlocksRestartUntilTheRunEnds() async throws {
        let gate = Gate()
        defer { gate.open() } // a failed #require must not leave the scripted run waiting forever
        let session = session(deadline: .milliseconds(100))
        session.start(with: Scripted(
            refines: true,
            perChunk: [final("rough text", 0, 1)],
            gate: gate,
            afterGate: [.pass2(ConfirmedSegment(index: 0, text: "late", coverage: TimeSpan(start: 0, end: 5)))]
        ))
        capture.send()
        #expect(await eventually { session.snapshot.text == "rough text" })
        let result = try #require(await session.stop())
        #expect(result.text == "rough text")
        #expect(result.hitDeadline)
        // Inserted text is final: a kept panel must not show it gray.
        #expect(session.snapshot.runs == [.init(text: "rough text", style: .confirmed)])
        #expect(session.phase == .draining)
        #expect(!session.start(with: Scripted()))

        gate.open()
        #expect(await eventually { session.phase == .idle })
        #expect(session.snapshot.text == "rough text") // the late pass-2 event was ignored
        #expect(session.lastResult?.text == "rough text")
        #expect(session.start(with: Scripted()))
        await session.stop()
    }

    /// The run is still busy at the deadline. Words up to 0.05 s were heard in at least 0.3 s of
    /// audio: the rest is lost. Words up to the end: only the second pass was late.
    @Test(arguments: [(0.05, true), (60, false)])
    func audioNobodyHeardByTheDeadlineIsReported(heardThrough: Double, isMissing: Bool) async throws {
        let gate = Gate()
        defer { gate.open() }
        let session = DictationSession(
            capture: capture, inserter: inserter, stopDeadline: .milliseconds(50), unheardLimit: .milliseconds(100))
        session.start(with: Scripted(refines: true, perChunk: [final("rough text", 0, heardThrough)], gate: gate))
        capture.send()
        #expect(await eventually { session.snapshot.text == "rough text" })
        try await Task.sleep(for: .milliseconds(300))
        let result = try #require(await session.stop())
        #expect(result.hitDeadline)
        #expect(result.endMayBeMissing == isMissing)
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

    /// The words heard before the failure may be a password: the result says a password field was
    /// active, and nothing is inserted either way.
    @Test(arguments: [true, false]) func pipelineFailureNotesAnActivePasswordField(_ secure: Bool) async {
        inserter.isSecureInputActive = secure
        let session = session()
        var ended: DictationResult?
        session.onUnexpectedEnd = { ended = $0 }
        session.start(with: Scripted(atEnd: [final("hello", 0, 1)], failAfterAtEnd: true))
        #expect(await eventually { ended != nil })
        #expect(ended?.text == "hello")
        #expect(ended?.outcome == (secure ? .blockedBySecureInput : nil))
        #expect(session.lastResult?.outcome == ended?.outcome)
        #expect(inserter.texts.isEmpty)
    }

    @Test func pipelineFailureWhileListeningStopsTheMicAndInsertsNothing() async {
        let session = session()
        var ended: DictationResult?
        session.onUnexpectedEnd = { ended = $0 }
        session.start(with: Scripted(failImmediately: true))
        #expect(await eventually { session.phase == .idle })
        #expect(capture.stops == 1)
        #expect(inserter.texts.isEmpty)
        #expect(ended?.failure == "Speech recognition stopped unexpectedly. Try again.")
        #expect(session.lastResult == ended)
    }

    @Test func microphoneFailureRefusesToStart() {
        capture.failStart = true
        let session = session()
        #expect(!session.start(with: Scripted()))
        #expect(session.phase == .idle)
        #expect(session.lastResult?.failure == "The microphone couldn't start. Try again.")
    }

    @Test func aStartErrorWrittenForUsersIsKeptAsItIs() {
        capture.startError = WrittenForUsers()
        let session = session()
        #expect(!session.start(with: Scripted(atEnd: [])))
        #expect(session.lastResult?.failure == "Ask your administrator to allow the microphone.")
    }

    @Test func levelIsTheCapturesOnlyWhileListening() async {
        let session = session()
        #expect(session.level == 0)
        #expect(session.start(with: Scripted(atEnd: [])))
        #expect(session.level == 0.5)
        await session.stop()
        #expect(session.level == 0)
    }

    @Test func segmentsAreRuleCleanedWhileListeningAndInserted() async throws {
        let session = session()
        session.start(with: Scripted(refines: true, perChunk: [segment(0, "Um, so we should go.", 0, 1)]),
                      cleanup: CleanupPipeline(rules: true, model: nil))
        capture.send()
        #expect(await eventually { session.snapshot.text == "So we should go." })
        let result = try #require(await session.stop())
        #expect(result.text == "So we should go.")
        #expect(inserter.texts == ["So we should go."])
    }

    @Test func aSentenceSplitAtAPauseIsJoinedWithRulesOn() async throws {
        let segments = [segment(0, "The office is closed on Monday.", 0, 1), segment(1, "And the garage reopens.", 2, 3)]
        let joined = session()
        joined.start(with: Scripted(refines: true, atEnd: segments), cleanup: CleanupPipeline(rules: true, model: nil))
        #expect(try #require(await joined.stop()).text == "The office is closed on Monday, and the garage reopens.")
        let plain = session()
        plain.start(with: Scripted(refines: true, atEnd: segments))
        #expect(try #require(await plain.stop()).text == "The office is closed on Monday. And the garage reopens.")
    }

    @Test func aRestartSplitAtAPauseIsDroppedWithRulesOn() async throws {
        let segments = [segment(0, "Um, thanks for coming. I want to.", 0, 1), segment(1, "I want to say thanks.", 2, 3)]
        let dropped = session()
        dropped.start(with: Scripted(refines: true, perChunk: segments), cleanup: CleanupPipeline(rules: true, model: nil))
        capture.send()
        // The panel shows it while listening, and the inserted text is the same.
        #expect(await eventually { dropped.snapshot.text == "Thanks for coming. I want to say thanks." })
        #expect(try #require(await dropped.stop()).text == "Thanks for coming. I want to say thanks.")
        #expect(dropped.snapshot.text == "Thanks for coming. I want to say thanks.")
        #expect(inserter.texts == ["Thanks for coming. I want to say thanks."])
        // Rules off: nothing is dropped.
        let plain = session()
        plain.start(with: Scripted(refines: true, atEnd: segments))
        #expect(try #require(await plain.stop()).text == "Um, thanks for coming. I want to. I want to say thanks.")
    }

    @Test func aDroppedRestartLeavesTheNextSegmentCapitalizedInThePanelToo() async throws {
        // The second segment continues the first ("we should" has no period), so the rules keep
        // its lowercase start; after the drop it starts a sentence.
        let session = session()
        session.start(
            with: Scripted(refines: true, perChunk: [segment(0, "Done. We should", 0, 1), segment(1, "we should go now.", 2, 3)]),
            cleanup: CleanupPipeline(rules: true, model: nil))
        capture.send()
        #expect(await eventually { session.snapshot.text == "Done. We should go now." })
        #expect(try #require(await session.stop()).text == "Done. We should go now.")
        #expect(session.snapshot.text == "Done. We should go now.")
    }

    @Test func aRestartIsDroppedFromTheModelsTextToo() async throws {
        // The model edits the first segment; the drop applies to whatever text it has.
        let model = ScriptedCleaner(delay: .milliseconds(10)) { $0.replacingOccurrences(of: "So we", with: "We") }
        let session = session()
        session.start(
            with: Scripted(refines: true, perChunk: [segment(0, "So we should.", 0, 1), segment(1, "We should go now.", 2, 3)]),
            cleanup: CleanupPipeline(rules: true, model: model))
        capture.send()
        #expect(await eventually { model.count == 2 })
        #expect(try #require(await session.stop()).text == "We should go now.")
    }

    @Test func pass1OnlyTextGetsTheFinalRulesPass() async throws {
        let session = session()
        session.start(with: Scripted(atEnd: [final("um hello there", 0, 1)]), cleanup: CleanupPipeline(rules: true, model: nil))
        let result = try #require(await session.stop())
        #expect(result.text == "Hello there")
    }

    @Test func withoutCleanupTheTextIsUnchanged() async throws {
        let session = session()
        session.start(with: Scripted(atEnd: [final("um hello there", 0, 1)]))
        let result = try #require(await session.stop())
        #expect(result.text == "um hello there")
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

    @Test func segmentsAreCleanedInOrderWithEarlierCleanedTextAsContext() async throws {
        let order = CleanOrder()
        let session = session()
        session.start(
            with: Scripted(refines: true, atEnd: [segment(0, "Um, first.", 0, 1), segment(1, "second.", 1.5, 2)]),
            cleanup: CleanupPipeline(rules: true, model: RecordingCleaner(order: order)))
        _ = try #require(await session.stop())
        #expect(await order.inputs == ["First.", "Second."])
        #expect(await order.contexts == ["", "First."])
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

    private static let longSegment =
        "We really really tested the build. " + (0..<95).map { "word\($0)" }.joined(separator: " ") + "."

    @Test func aLongSegmentGetsTheLongerModelBudgetWhileListening() async throws {
        let model = ScriptedCleaner(delay: .milliseconds(1200)) { $0.replacingOccurrences(of: "really really", with: "really") }
        let session = session()
        session.start(with: Scripted(refines: true, perChunk: [segment(0, Self.longSegment, 0, 30)]),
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
        session.start(with: Scripted(refines: true, perChunk: [segment(0, Self.longSegment, 0, 30)]),
                      cleanup: CleanupPipeline(rules: true, model: model))
        capture.send()
        #expect(await eventually { model.count == 1 })
        let clock = ContinuousClock()
        let start = clock.now
        let result = try #require(await session.stop())
        let elapsed = clock.now - start
        #expect(elapsed < .milliseconds(1000), "took \(elapsed)")
        #expect(result.text == RuleCleaner.clean(Self.longSegment)) // the rules text
        #expect(result.text.hasPrefix("We really really tested the build. Word0 "))
    }

    @Test func theModelsAnswerForAnEarlierHearingIsNotUsed() async throws {
        // Pass 2 hears the segment again, with the speech after a pause, while the model still
        // works on the first hearing. Its late answer must not replace the longer text.
        let model = ScriptedCleaner(delay: .milliseconds(400), ignoresCancellation: true) {
            $0.replacingOccurrences(of: "really really", with: "really")
        }
        let session = session()
        session.start(
            with: Scripted(
                refines: true, perChunk: [segment(0, "We really really tested the build because of.", 0, 2)],
                atEnd: [segment(0, "We really really tested the build because of traffic on the bridge.", 0, 6)]),
            cleanup: CleanupPipeline(rules: true, model: model, budget: .seconds(5)))
        capture.send()
        #expect(await eventually { model.count == 1 })
        let result = try #require(await session.stop())
        #expect(result.text == "We really tested the build because of traffic on the bridge.")
        #expect(model.count == 2) // the outdated work did not hold up the new text's
    }

    @Test func noModelWorkStartsAfterStop() async throws {
        let model = ScriptedCleaner(delay: .milliseconds(300))
        let session = DictationSession(capture: capture, inserter: inserter, cleanupDeadline: .milliseconds(100))
        let segments = (0..<5).map { segment($0, "Part \($0) is here.", Double($0), Double($0) + 0.9) }
        session.start(with: Scripted(refines: true, atEnd: segments), cleanup: CleanupPipeline(rules: true, model: model))
        let result = try #require(await session.stop())
        #expect(result.text == "Part 0 is here. Part 1 is here. Part 2 is here. Part 3 is here. Part 4 is here.")
        let callsAtStop = model.count
        try await Task.sleep(for: .milliseconds(1500))
        #expect(model.count == callsAtStop)
        #expect(model.count <= 1)
    }

    @Test func snapshotShowsTheInsertedTextAfterTheFinalRulesPass() async throws {
        let session = session()
        session.start(with: Scripted(atEnd: [final("um hello there", 0, 1)]), cleanup: CleanupPipeline(rules: true, model: nil))
        let result = try #require(await session.stop())
        #expect(result.text == "Hello there")
        #expect(session.snapshot.runs == [.init(text: "Hello there", style: .confirmed)])
    }

    @Test func microphoneInterruptionEndsTheDictationNormallyAndInsertsTheText() async {
        let session = session()
        var ended: DictationResult?
        session.onUnexpectedEnd = { ended = $0 }
        session.start(with: Scripted(atEnd: [final("um hello there", 0, 1)]),
                      cleanup: CleanupPipeline(rules: true, model: nil))
        capture.send()
        capture.interrupt(.inputLost)
        #expect(await eventually { ended != nil })
        #expect(ended == DictationResult(
            text: "Hello there", outcome: .pasted, hitDeadline: false, failure: nil, interruption: .inputLost,
            duration: ended?.duration ?? .zero))
        #expect(inserter.texts == ["Hello there"])
        #expect(session.lastResult == ended)
        #expect(session.phase == .idle)
        // The stream already ended; stop() is still called once so the microphone lets go.
        #expect(capture.stops == 1)
    }

    @Test func interruptedDictationRefusesStopAndStartUntilItIsDone() async throws {
        let model = ScriptedCleaner(delay: .milliseconds(200))
        let session = DictationSession(capture: capture, inserter: inserter, cleanupDeadline: .milliseconds(500))
        var ended: DictationResult?
        session.onUnexpectedEnd = { ended = $0 }
        session.start(with: Scripted(refines: true, atEnd: [segment(0, "Hello there.", 0, 1)]),
                      cleanup: CleanupPipeline(rules: true, model: model, budget: .seconds(2)))
        capture.interrupt(.inputChanged)
        #expect(await eventually { session.phase == .finishing })
        #expect(await session.stop() == nil)
        #expect(!session.start(with: Scripted()))
        #expect(await eventually { ended != nil })
        #expect(ended?.interruption == .inputChanged)
        #expect(ended?.text == "Hello there.")
        #expect(inserter.texts == ["Hello there."])
        #expect(session.phase == .idle)
        #expect(session.start(with: Scripted()))
        await session.stop()
    }

    @Test func interruptedDictationWithNoTextInsertsNothing() async {
        let session = session()
        var ended: DictationResult?
        session.onUnexpectedEnd = { ended = $0 }
        session.start(with: Scripted())
        capture.interrupt(.inputLost)
        #expect(await eventually { ended != nil })
        #expect(ended?.outcome == nil)
        #expect(ended?.interruption == .inputLost)
        #expect(inserter.texts.isEmpty)
    }

    @Test func engineFailureWinsOverAMicrophoneInterruption() async {
        let session = session()
        var ended: DictationResult?
        session.onUnexpectedEnd = { ended = $0 }
        capture.failStart = false
        session.start(with: Scripted(atEnd: [final("hello", 0, 1)], failAfterAtEnd: true))
        capture.interrupt(.inputLost)
        #expect(await eventually { ended != nil })
        #expect(ended?.failure == "Speech recognition stopped unexpectedly. Try again.")
        #expect(ended?.outcome == nil)
        #expect(inserter.texts.isEmpty)
    }

    @Test func stopRightAfterAnInterruptionKeepsTheReason() async throws {
        let session = session()
        var ended: DictationResult?
        session.onUnexpectedEnd = { ended = $0 }
        session.start(with: Scripted(atEnd: [final("Hello there.", 0, 1)]))
        capture.interrupt(.inputLost)
        // The user stops before the session noticed the stream ended.
        let result = try #require(await session.stop())
        #expect(result.interruption == .inputLost)
        #expect(result.text == "Hello there.")
        #expect(inserter.texts == ["Hello there."])
        #expect(ended == nil) // reported once, through stop()
    }

    @Test func microphoneEndingTheDictationIsAnnouncedWhileFinishing() async {
        let session = session()
        var phases: [DictationSession.Phase] = []
        var reasons: [CaptureInterruption] = []
        session.onMicrophoneEnded = { reason in
            reasons.append(reason)
            phases.append(session.phase)
        }
        var ended: DictationResult?
        session.onUnexpectedEnd = { ended = $0 }
        session.start(with: Scripted(atEnd: [final("Hello.", 0, 1)]))
        capture.interrupt(.inputChanged)
        #expect(await eventually { ended != nil })
        #expect(reasons == [.inputChanged])
        #expect(phases == [.finishing])
    }

    @Test func stopWithoutInsertingKeepsTheTextButInsertsNothing() async throws {
        let session = session()
        session.start(with: Scripted(atEnd: [final("Hello there.", 0, 1)]))
        let result = try #require(await session.stop(inserting: false))
        #expect(result.text == "Hello there.")
        #expect(result.outcome == nil)
        #expect(inserter.texts.isEmpty)
        #expect(session.phase == .idle)
    }

    @Test func unexpectedEndGetsTheFinalRulesPass() async {
        let session = session()
        var ended: DictationResult?
        session.onUnexpectedEnd = { ended = $0 }
        session.start(with: Scripted(atEnd: [final("um hello there", 0, 1)], failAfterAtEnd: true),
                      cleanup: CleanupPipeline(rules: true, model: nil))
        #expect(await eventually { ended != nil })
        #expect(ended?.text == "Hello there")
        #expect(session.snapshot.text == "Hello there")
    }

    @Test func aStaleModelResultIsNotAppliedToTheNextSession() async throws {
        // Ignores cancellation and answers 300 ms later, after the next session started.
        let model = ScriptedCleaner(delay: .milliseconds(300), ignoresCancellation: true) { $0.replacingOccurrences(of: ".", with: "!") }
        let session = DictationSession(capture: capture, inserter: inserter, cleanupDeadline: .milliseconds(50))
        session.start(with: Scripted(refines: true, atEnd: [segment(0, "First try.", 0, 1)]),
                      cleanup: CleanupPipeline(rules: true, model: model, budget: .seconds(10)))
        _ = try #require(await session.stop())
        #expect(await eventually { session.phase == .idle })
        #expect(session.start(with: Scripted(refines: true, perChunk: [segment(0, "hello there.", 0, 1)]),
                              cleanup: CleanupPipeline(rules: true, model: nil)))
        capture.send()
        #expect(await eventually { session.snapshot.text == "Hello there." })
        try await Task.sleep(for: .milliseconds(500))
        #expect(session.snapshot.text == "Hello there.")
        let result = try #require(await session.stop())
        #expect(result.text == "Hello there.")
    }

    @Test func deadlinePathCleansAndShowsTheInsertedText() async throws {
        let gate = Gate()
        defer { gate.open() }
        let session = session(deadline: .milliseconds(100))
        session.start(
            with: Scripted(refines: true, perChunk: [segment(0, "Um, so we go.", 0, 1), final("um and then", 1.5, 2)], gate: gate),
            cleanup: CleanupPipeline(rules: true, model: nil))
        capture.send()
        #expect(await eventually { session.snapshot.text == "So we go. um and then" })
        let result = try #require(await session.stop())
        #expect(result.hitDeadline)
        #expect(result.text == "So we go. And then")
        #expect(session.snapshot.text == result.text)
        #expect(inserter.texts == ["So we go. And then"])
    }

    @Test func aTrailingCommaOrSemicolonIsNotInserted() async throws {
        let session = session()
        session.start(with: Scripted(refines: true, perChunk: [segment(0, "Um, so we go,", 0, 1)]),
                      cleanup: CleanupPipeline(rules: true, model: nil))
        capture.send()
        // Inside the dictation the comma stays, so the next segment continues the sentence.
        #expect(await eventually { session.snapshot.text == "So we go," })
        let result = try #require(await session.stop())
        #expect(result.text == "So we go")
        #expect(inserter.texts == ["So we go"])
        #expect(session.snapshot.runs == [.init(text: "So we go", style: .confirmed)])

        session.start(with: Scripted(refines: true, atEnd: [segment(0, "wait; ", 0, 1)]),
                      cleanup: CleanupPipeline(rules: true, model: nil))
        #expect(try #require(await session.stop()).text == "Wait")
    }

    @Test func aSpokenLineBreakAtTheVeryEndIsNotInserted() async throws {
        // ADR-010: the final text is trimmed, so a trailing "new line" never pastes a newline
        // (which could, say, run a command in a terminal). Breaks inside the text stay.
        let session = session()
        session.start(with: Scripted(refines: true, atEnd: [segment(0, "Hi Sam. New line. Thanks. New paragraph.", 0, 1)]),
                      cleanup: CleanupPipeline(rules: true, model: nil))
        capture.send()
        #expect(try #require(await session.stop()).text == "Hi Sam.\nThanks.")
        #expect(inserter.texts == ["Hi Sam.\nThanks."])
    }

    @Test func deadlinePathShowsTheInsertedTextAsFinal() async throws {
        let gate = Gate()
        defer { gate.open() }
        let session = session(deadline: .milliseconds(100))
        session.start(
            with: Scripted(refines: true, perChunk: [segment(0, "So we go.", 0, 1), final("and then", 1.5, 2)], gate: gate),
            cleanup: CleanupPipeline(rules: true, model: nil))
        capture.send()
        #expect(await eventually { session.snapshot.text == "So we go. and then" })
        #expect(session.snapshot.runs.last?.style == .tentative)
        let result = try #require(await session.stop())
        #expect(result.hitDeadline)
        #expect(result.text == "So we go. And then")
        #expect(session.snapshot.runs == [.init(text: "So we go. And then", style: .confirmed)])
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

    // MARK: History (ADR-015)

    @Test func audioIsNotKeptUnlessAsked() async throws {
        let session = session()
        session.start(with: Scripted(atEnd: [final("Hello.", 0, 1)]))
        capture.send()
        let result = try #require(await session.stop())
        #expect(result.audio == nil)
    }

    @Test func keptAudioIsExactlyTheCapturedSamples() async throws {
        let session = session()
        session.start(with: Scripted(atEnd: [final("Hello.", 0, 1)]), keepingAudio: true)
        capture.send()
        capture.send()
        capture.send()
        let result = try #require(await session.stop())
        #expect(result.audio?.count == 4800)
        #expect(result.text == "Hello.")
        #expect(capture.starts == 1) // no extra capture
        // Only the returned result carries the audio: the session doesn't hold on to it.
        #expect(session.lastResult?.audio == nil)
        #expect(session.lastResult?.text == "Hello.")
    }

    @Test func eachDictationKeepsOnlyItsOwnAudio() async throws {
        let session = session()
        session.start(with: Scripted(atEnd: [final("One.", 0, 1)]), keepingAudio: true)
        capture.send()
        capture.send()
        _ = try #require(await session.stop())
        session.start(with: Scripted(atEnd: [final("Two.", 0, 1)]), keepingAudio: true)
        capture.send()
        let second = try #require(await session.stop())
        #expect(second.audio?.count == 1600)
    }

    @Test func aMicrophoneInterruptionKeepsTheAudioHeardSoFar() async {
        let session = session()
        var ended: DictationResult?
        session.onUnexpectedEnd = { ended = $0 }
        session.start(with: Scripted(atEnd: [final("Hello there", 0, 1)]), keepingAudio: true)
        capture.send()
        capture.send()
        capture.interrupt(.inputLost)
        #expect(await eventually { ended != nil })
        #expect(ended?.audio?.count == 3200)
        #expect(session.lastResult?.audio == nil)
    }

    @Test func anEngineFailureHandsOverTheAudioWithoutKeepingIt() async {
        let session = session()
        var ended: DictationResult?
        session.onUnexpectedEnd = { ended = $0 }
        session.start(with: Scripted(atEnd: [final("Hello", 0, 1)], failAfterAtEnd: true), keepingAudio: true)
        #expect(await eventually { ended != nil })
        #expect(ended?.audio != nil)
        #expect(session.lastResult?.audio == nil)
    }

    @Test func durationIsTheListeningTime() async throws {
        let session = session()
        session.start(with: Scripted(atEnd: [final("Hello.", 0, 1)]))
        try await Task.sleep(for: .milliseconds(120))
        let result = try #require(await session.stop())
        #expect(result.duration >= .milliseconds(120))
        #expect(result.duration < .seconds(2))
    }
}
