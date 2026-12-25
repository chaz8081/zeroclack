import Foundation
import Synchronization
import ZclackCore

// Fakes for a `DictationSession`, used by ZclackCoreTests and ZclackCoreTimingTests.

package struct MicFailure: Error {}
package struct EngineFailure: Error {}

package final class FakeCapture: AudioCapture, @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: AsyncStream<AudioChunk>.Continuation?
    private var next = 0
    private var _starts = 0
    private var _stops = 0
    private var _interruption: CaptureInterruption?
    package var failStart = false
    /// Thrown by `start()` in place of the usual failure.
    package var startError: (any Error)?
    /// Reported whether or not the capture runs: the session must gate it.
    package let level: Float = 0.5

    package init() {}

    package var starts: Int { lock.withLock { _starts } }
    package var stops: Int { lock.withLock { _stops } }

    package func start() throws -> AsyncStream<AudioChunk> {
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

    package var interruption: CaptureInterruption? { lock.withLock { _interruption } }

    /// Ends the stream by itself, like the microphone after the input device changed.
    package func interrupt(_ reason: CaptureInterruption) {
        lock.withLock {
            _interruption = reason
            continuation?.finish()
            continuation = nil
        }
    }

    package func stop() {
        lock.withLock {
            _stops += 1
            continuation?.finish()
            continuation = nil
        }
    }

    /// Sends 100 ms of silence.
    package func send() {
        lock.withLock {
            continuation?.yield(AudioChunk(samples: Array(repeating: 0, count: 1600), startSample: next))
            next += 1600
        }
    }
}

/// Holds a run open until `open()`. Ignores cancellation, like an engine call that cannot be
/// interrupted, so the run outlives the stop deadline even after the session cancels it.
package final class Gate: Sendable {
    private let state = Mutex<(open: Bool, waiters: [CheckedContinuation<Void, Never>])>((false, []))

    package init() {}
    package func open() {
        let waiters = state.withLock { state in
            state.open = true
            defer { state.waiters = [] }
            return state.waiters
        }
        waiters.forEach { $0.resume() }
    }
    package func wait() async {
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
package final class Steps: Sendable {
    private let count = Mutex(0)

    package init() {}
    package func step() { count.withLock { $0 += 1 } }
    package var value: Int { count.withLock { $0 } }
}

/// After the audio ends, works through `steps` cancellable sleeps (like pass 2 refining a
/// backlog of segments one at a time).
package struct SlowTail: DictationRecognizer {
    package let refines = true
    package let done: Steps
    package var steps = 10
    package var step: Duration = .milliseconds(300)

    package init(done: Steps, steps: Int = 10, step: Duration = .milliseconds(300)) {
        self.done = done
        self.steps = steps
        self.step = step
    }

    package func run(audio: AsyncStream<AudioChunk>, emit: @escaping @Sendable (TranscriptEvent) -> Void) async throws {
        for await _ in audio { emit(final("rough", 0, 1)) }
        for _ in 0..<steps {
            try await Task.sleep(for: step)
            done.step()
        }
    }
}

package struct Scripted: DictationRecognizer {
    package var refines = false
    package var perChunk: [TranscriptEvent] = []
    package var atEnd: [TranscriptEvent] = []
    package var gate: Gate?
    package var afterGate: [TranscriptEvent] = []
    package var failImmediately = false
    /// Emits `atEnd` right away, then fails (an engine dying mid-dictation).
    package var failAfterAtEnd = false

    package init(
        refines: Bool = false, perChunk: [TranscriptEvent] = [], atEnd: [TranscriptEvent] = [], gate: Gate? = nil,
        afterGate: [TranscriptEvent] = [], failImmediately: Bool = false, failAfterAtEnd: Bool = false
    ) {
        self.refines = refines
        self.perChunk = perChunk
        self.atEnd = atEnd
        self.gate = gate
        self.afterGate = afterGate
        self.failImmediately = failImmediately
        self.failAfterAtEnd = failAfterAtEnd
    }

    package func run(audio: AsyncStream<AudioChunk>, emit: @escaping @Sendable (TranscriptEvent) -> Void) async throws {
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
package final class RecordingInserter: TextInserter {
    package var texts: [String] = []
    package var outcome: InsertionOutcome = .pasted
    package var isSecureInputActive = false

    package init() {}
    package func insert(_ text: String) async -> InsertionOutcome {
        texts.append(text)
        return outcome
    }
}

package func final(_ text: String, _ start: Double, _ end: Double) -> TranscriptEvent {
    let span = TimeSpan(start: start, end: end)
    let words = TimedTokenizer.words(from: [.init(text: text, span: span)], fallback: span)
    return .pass1(Pass1Result(text: text, words: words, span: span, isFinal: true))
}

@MainActor
package func eventually(_ condition: () -> Bool) async -> Bool {
    let clock = ContinuousClock()
    let end = clock.now + .seconds(2)
    while clock.now < end {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}

package struct SlowCleaner: TextCleaner {
    package let delay: Duration

    package init(delay: Duration) { self.delay = delay }
    package func clean(_ text: String, context: CleanupContext) async throws -> String {
        try await Task.sleep(for: delay)
        return text
    }
}

/// Counts calls, waits `delay` (cancellable, or not), then returns `transform(text)`.
package final class ScriptedCleaner: TextCleaner {
    private let calls = Mutex(0)
    package let delay: Duration
    package let ignoresCancellation: Bool
    package let transform: @Sendable (String) -> String

    package init(delay: Duration, ignoresCancellation: Bool = false, transform: @escaping @Sendable (String) -> String = { $0 }) {
        self.delay = delay
        self.ignoresCancellation = ignoresCancellation
        self.transform = transform
    }

    package var count: Int { calls.withLock { $0 } }

    package func clean(_ text: String, context: CleanupContext) async throws -> String {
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

package func segment(_ index: Int, _ text: String, _ start: Double, _ end: Double) -> TranscriptEvent {
    .pass2(ConfirmedSegment(index: index, text: text, coverage: TimeSpan(start: start, end: end)))
}

/// Long enough that the model gets more than its base budget.
package let longTestSegment =
    "We really really tested the build. " + (0..<95).map { "word\($0)" }.joined(separator: " ") + "."
