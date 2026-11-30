import Foundation
import Testing
@testable import ZclackCore

private struct MicFailure: Error {}
private struct EngineFailure: Error {}

private final class FakeCapture: AudioCapture, @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: AsyncStream<AudioChunk>.Continuation?
    private var next = 0
    private var _starts = 0
    private var _stops = 0
    var failStart = false

    var starts: Int { lock.withLock { _starts } }
    var stops: Int { lock.withLock { _stops } }

    func start() throws -> AsyncStream<AudioChunk> {
        if failStart { throw MicFailure() }
        let (stream, continuation) = AsyncStream<AudioChunk>.makeStream()
        lock.withLock {
            self.continuation = continuation
            next = 0
            _starts += 1
        }
        return stream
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

/// Holds a run open until `open()`.
private final class Gate: Sendable {
    private let stream: AsyncStream<Void>
    private let continuation: AsyncStream<Void>.Continuation
    init() { (stream, continuation) = AsyncStream<Void>.makeStream() }
    func open() { continuation.finish() }
    func wait() async { for await _ in stream {} }
}

private struct Scripted: DictationRecognizer {
    var refines = false
    var perChunk: [TranscriptEvent] = []
    var atEnd: [TranscriptEvent] = []
    var gate: Gate?
    var afterGate: [TranscriptEvent] = []
    var failImmediately = false

    func run(audio: AsyncStream<AudioChunk>, emit: @escaping @Sendable (TranscriptEvent) -> Void) async throws {
        if failImmediately { throw EngineFailure() }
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
        #expect(result == DictationResult(text: "Hello world.", outcome: .pasted, hitDeadline: false, failure: nil))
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

    @Test func deadlineFallsBackToPass1TextAndBlocksRestartUntilTheRunEnds() async throws {
        let gate = Gate()
        let session = session(deadline: .milliseconds(100))
        session.start(with: Scripted(
            refines: true,
            atEnd: [final("rough text", 0, 1)],
            gate: gate,
            afterGate: [.pass2(ConfirmedSegment(index: 0, text: "late", coverage: TimeSpan(start: 0, end: 5)))]
        ))
        let result = try #require(await session.stop())
        #expect(result.text == "rough text")
        #expect(result.hitDeadline)
        #expect(session.phase == .draining)
        #expect(!session.start(with: Scripted()))

        gate.open()
        #expect(await eventually { session.phase == .idle })
        #expect(session.snapshot.text == "rough text") // the late pass-2 event was ignored
        #expect(session.lastResult?.text == "rough text")
        #expect(session.start(with: Scripted()))
        await session.stop()
    }

    @Test func pipelineFailureWhileListeningStopsTheMicAndInsertsNothing() async {
        let session = session()
        var ended: DictationResult?
        session.onUnexpectedEnd = { ended = $0 }
        session.start(with: Scripted(failImmediately: true))
        #expect(await eventually { session.phase == .idle })
        #expect(capture.stops == 1)
        #expect(inserter.texts.isEmpty)
        #expect(ended?.failure?.contains("EngineFailure") == true)
        #expect(session.lastResult == ended)
    }

    @Test func microphoneFailureRefusesToStart() {
        capture.failStart = true
        let session = session()
        #expect(!session.start(with: Scripted()))
        #expect(session.phase == .idle)
        #expect(session.lastResult?.failure?.contains("Microphone") == true)
    }
}
