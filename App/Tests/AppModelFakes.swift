import AppleIntelligenceEngine
import Foundation
import Synchronization
import ZclackAudio
import ZclackCore
@testable import Zclack

/// What the app model is tested with, instead of the real microphone, engines, paste and windows.
extension AppModelTests {
    struct EngineFailure: Error {}

    /// The microphone, scripted: `stop()` finishes the stream, like the real one.
    final class FakeCapture: AudioCapture, Sendable {
        private let continuation = Mutex<AsyncStream<AudioChunk>.Continuation?>(nil)
        private let reason = Mutex<CaptureInterruption?>(nil)
        private let prepares = Mutex(0)
        private let unprepares = Mutex(0)
        private let nextSample = Mutex(0)
        private let failsToStart = Mutex(false)

        /// Makes `start()` fail from now on, like with the microphone unplugged.
        func failStarts() { failsToStart.withLock { $0 = true } }

        var prepareCount: Int { prepares.withLock { $0 } }
        var unprepareCount: Int { unprepares.withLock { $0 } }
        var interruption: CaptureInterruption? { reason.withLock { $0 } }

        func start() throws -> AsyncStream<AudioChunk> {
            if failsToStart.withLock({ $0 }) { throw AudioIOError.noInputDevice }
            let (stream, continuation) = AsyncStream<AudioChunk>.makeStream()
            self.continuation.withLock { $0 = continuation }
            reason.withLock { $0 = nil }
            nextSample.withLock { $0 = 0 }
            return stream
        }

        /// Sends 100 ms of quiet audio.
        func send() {
            let start = nextSample.withLock { next in
                defer { next += 1600 }
                return next
            }
            _ = continuation.withLock { $0?.yield(AudioChunk(samples: Array(repeating: 0.01, count: 1600), startSample: start)) }
        }

        func stop() {
            continuation.withLock {
                $0?.finish()
                $0 = nil
            }
        }

        func prepare() { prepares.withLock { $0 += 1 } }
        func unprepare() { unprepares.withLock { $0 += 1 } }

        /// Ends the stream by itself, like the microphone after the input device changed.
        func interrupt(_ interruption: CaptureInterruption) {
            reason.withLock { $0 = interruption }
            stop()
        }
    }

    /// Holds a run open until `open()`. Ignores cancellation, so the run outlives the stop deadline.
    final class Gate: Sendable {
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

    /// Emits `events` at once, then either fails (an engine dying while listening) or waits for the
    /// audio to end and, with a gate, stays open until it is opened.
    struct ScriptedRecognizer: DictationRecognizer {
        var refines = false
        var events: [TranscriptEvent] = [AppModelTests.final("hello world")]
        var failsAfterEvents = false
        var gate: Gate?

        func run(audio: AsyncStream<AudioChunk>, emit: @escaping @Sendable (TranscriptEvent) -> Void) async throws {
            events.forEach(emit)
            if failsAfterEvents { throw EngineFailure() }
            for await _ in audio {}
            if let gate { await gate.wait() }
        }
    }

    /// Returns the text unchanged.
    struct EchoCleaner: TextCleaner {
        func clean(_ text: String, context: CleanupContext) async throws -> String { text }
    }

    /// Apple Intelligence's availability, flipped by a test.
    final class AvailabilitySwitch: Sendable {
        private let state = Mutex(false)
        var isAvailable: Bool {
            get { state.withLock { $0 } }
            set { state.withLock { $0 = newValue } }
        }
        func read() -> AppleIntelligenceCleaner.Availability {
            isAvailable ? .available : .unavailable("Apple Intelligence is still getting its model ready.")
        }
    }

    @MainActor
    final class FakeInserter: TextInserter {
        var outcome: InsertionOutcome
        /// Holds each insert until opened.
        var gate: Gate?
        var isSecureInputActive = false
        var onLateRead: (@MainActor () -> Void)?
        var clipboardLoss: ClipboardLoss?
        var textLeftClipboard = false
        private(set) var texts: [String] = []
        /// The dictation has started and not ended, so the clipboard may be looked at early.
        private(set) var isPrepared = false
        private(set) var prepares = 0
        var onPrepare: () -> Void = {}
        func prepare() {
            (isPrepared, prepares) = (true, prepares + 1)
            onPrepare()
        }
        func unprepare() { isPrepared = false }

        init(outcome: InsertionOutcome, gate: Gate? = nil) {
            self.outcome = outcome
            self.gate = gate
        }

        func insert(_ text: String) async -> InsertionOutcome {
            texts.append(text)
            await gate?.wait()
            return outcome
        }
    }

    @MainActor
    final class FakePanel: DictationPanelPresenting {
        private(set) var shows: [Bool] = []
        private(set) var hides = 0
        func show(interactive: Bool) { shows.append(interactive) }
        func hide() { hides += 1 }
    }

    /// The setup window, never on screen.
    @MainActor
    final class FakeSetupWindow: SetupWindowPresenting {
        private(set) var isVisible = false
        private(set) var shows = 0
        func show() {
            shows += 1
            isVisible = true
        }
        func close() { isVisible = false }
        private(set) var isAside = false
        func setAside(_ aside: Bool) { isAside = aside }
    }

    nonisolated static func final(_ text: String) -> TranscriptEvent {
        let span = TimeSpan(start: 0, end: 1)
        let words = TimedTokenizer.words(from: [.init(text: text, span: span)], fallback: span)
        return .pass1(Pass1Result(text: text, words: words, span: span, isFinal: true))
    }

    func eventually(_ condition: () -> Bool) async -> Bool {
        let clock = ContinuousClock()
        let end = clock.now + .seconds(3)
        while clock.now < end {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return condition()
    }
}
