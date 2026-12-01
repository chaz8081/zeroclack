import Foundation
import Observation
import Synchronization

private struct CleanupJob: Sendable {
    let index: Int
    let text: String
}

/// Live audio for one session (the microphone, or a fake in tests).
public protocol AudioCapture: Sendable {
    func start() throws -> AsyncStream<AudioChunk>
    /// Stops capturing. Must finish the stream returned by `start()`: the session relies on
    /// that to end the pipeline's audio, which lets the run drain and finish.
    func stop()
}

public enum InsertionOutcome: Sendable, Equatable {
    case pasted
    /// Accessibility is not granted: the text was left on the clipboard for the user to paste.
    case copiedOnly
    /// Secure input (a password field) is active: nothing was inserted (spec §3.4).
    case blockedBySecureInput
}

@MainActor
public protocol TextInserter: AnyObject {
    func insert(_ text: String) async -> InsertionOutcome
}

public struct DictationResult: Sendable, Equatable {
    public var text: String
    /// nil when nothing was inserted (no text, or the pipeline failed while listening).
    public var outcome: InsertionOutcome?
    /// True when the stop deadline passed first, so unconfirmed audio used pass-1 text.
    public var hitDeadline: Bool
    /// Why the pipeline or microphone failed, if it did.
    public var failure: String?

    public init(text: String, outcome: InsertionOutcome?, hitDeadline: Bool, failure: String?) {
        self.text = text
        self.outcome = outcome
        self.hitDeadline = hitDeadline
        self.failure = failure
    }
}

/// One dictation at a time (spec §3.3, §4): start listening, merge transcript events into a
/// snapshot, and on stop wait at most `stopDeadline` for the pipeline before inserting the
/// best text available.
@MainActor
@Observable
public final class DictationSession {
    public enum Phase: Sendable, Equatable {
        case idle
        case listening
        case finishing
        /// Text was delivered, but the previous pipeline run is still winding down.
        case draining
    }

    public private(set) var phase: Phase = .idle
    public private(set) var snapshot: TranscriptSnapshot = .empty
    public private(set) var lastResult: DictationResult?
    /// True when the current (or last) dictation's recognizer refines with pass 2; false for
    /// pass 1 alone. Set when a dictation starts.
    public private(set) var isRefining = false
    /// Called when the pipeline stops by itself while listening (an engine failed).
    @ObservationIgnored public var onUnexpectedEnd: ((DictationResult) -> Void)?

    private let capture: any AudioCapture
    private let inserter: any TextInserter
    private let stopDeadline: Duration
    private let cleanupDeadline: Duration
    @ObservationIgnored private var merger = TranscriptMerger(pass1FinalIsConfirmed: false)
    @ObservationIgnored private var runTask: Task<Void, Never>?
    @ObservationIgnored private var consumeTask: Task<Void, Never>?
    @ObservationIgnored private var failure = RunFailure()
    @ObservationIgnored private var acceptingEvents = false
    @ObservationIgnored private var runFinished = true
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var cleanup: CleanupPipeline?
    @ObservationIgnored private var cleanupInput: AsyncStream<CleanupJob>.Continuation?
    @ObservationIgnored private var cleanupTask: Task<Void, Never>?

    public init(
        capture: any AudioCapture, inserter: any TextInserter, stopDeadline: Duration = .milliseconds(1500),
        cleanupDeadline: Duration = .milliseconds(800)
    ) {
        self.capture = capture
        self.inserter = inserter
        self.stopDeadline = stopDeadline
        self.cleanupDeadline = cleanupDeadline
    }

    /// Starts listening. Returns false while a session is active or still draining, or if the
    /// microphone fails to start.
    @discardableResult
    public func start(with recognizer: any DictationRecognizer, cleanup: CleanupPipeline? = nil) -> Bool {
        guard phase == .idle, runFinished else { return false }
        let audio: AsyncStream<AudioChunk>
        do {
            audio = try capture.start()
        } catch {
            lastResult = DictationResult(text: "", outcome: nil, hitDeadline: false, failure: "Microphone: \(error)")
            return false
        }
        generation += 1
        let current = generation
        let failure = RunFailure()
        self.failure = failure
        merger = TranscriptMerger(pass1FinalIsConfirmed: !recognizer.refines)
        isRefining = recognizer.refines
        snapshot = .empty
        lastResult = nil
        acceptingEvents = true
        runFinished = false
        phase = .listening

        self.cleanup = (cleanup?.isActive ?? false) ? cleanup : nil
        cleanupInput = nil
        cleanupTask = nil
        if let pipeline = self.cleanup {
            let (jobs, input) = AsyncStream<CleanupJob>.makeStream()
            cleanupInput = input
            // One segment at a time, in order, so each sees the earlier segments' cleaned text.
            cleanupTask = Task { [weak self] in
                for await job in jobs {
                    guard let context = self?.cleanupContext(before: job.index, generation: current) else { return }
                    let outcome = await pipeline.clean(job.text, context: context)
                    guard let self, self.generation == current, self.acceptingEvents else { continue }
                    self.merger.applyCleaned(index: job.index, text: outcome.text)
                    self.snapshot = self.merger.snapshot
                }
            }
        }

        let (events, sink) = AsyncStream<TranscriptEvent>.makeStream()
        runTask = Task.detached(priority: .userInitiated) {
            do {
                try await recognizer.run(audio: audio) { sink.yield($0) }
            } catch {
                failure.record(error)
            }
            sink.finish()
        }
        consumeTask = Task { [weak self] in
            for await event in events {
                guard let self else { return }
                guard self.generation == current, self.acceptingEvents else { continue }
                self.merger.apply(event)
                self.snapshot = self.merger.snapshot
                if case .pass2(let segment) = event,
                   !segment.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    self.cleanupInput?.yield(CleanupJob(index: segment.index, text: segment.text))
                }
            }
            self?.runEnded(generation: current)
        }
        return true
    }

    /// Stops listening and inserts the text. Returns nil if not listening.
    @discardableResult
    public func stop() async -> DictationResult? {
        guard phase == .listening, let runTask, let consumeTask else { return nil }
        phase = .finishing
        capture.stop()
        let finished = await Self.waitForCompletion(of: runTask, deadline: stopDeadline)
        if finished {
            await consumeTask.value // apply every event the run produced
            // Nothing will refine what is left: the snapshot shows all of it as final text,
            // so a kept panel never shows inserted text in gray.
            merger.finalize()
            snapshot = merger.snapshot
        }
        cleanupInput?.finish()
        if finished, let cleanupTask {
            // Spec §3.3: cleanup gets at most `cleanupDeadline` after the pipeline is done.
            if !(await Self.waitForCompletion(of: cleanupTask, deadline: cleanupDeadline)) { cleanupTask.cancel() }
        } else {
            cleanupTask?.cancel()
        }
        acceptingEvents = false
        // Nobody will see the rest of this run: stop its work. The session stays `.draining`
        // (refusing restarts) until the run actually ends.
        if !finished { runTask.cancel() }
        var text = merger.snapshot.text
        // One rules pass over everything: pass-1-only words and seams between segments. Idempotent
        // on text already cleaned.
        if cleanup?.rules == true { text = RuleCleaner.clean(text) }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let outcome: InsertionOutcome? = text.isEmpty ? nil : await inserter.insert(text)
        let result = DictationResult(
            text: text, outcome: outcome, hitDeadline: !finished, failure: finished ? failure.value : nil)
        lastResult = result
        phase = runFinished ? .idle : .draining
        return result
    }

    private func cleanupContext(before index: Int, generation current: Int) -> CleanupContext? {
        guard generation == current else { return nil }
        return CleanupContext(previousText: merger.contextBefore(segmentIndex: index))
    }

    private func runEnded(generation ended: Int) {
        guard ended == generation else { return }
        runFinished = true
        runTask = nil
        consumeTask = nil
        switch phase {
        case .listening:
            capture.stop()
            acceptingEvents = false
            cleanupInput?.finish()
            cleanupTask?.cancel()
            let result = DictationResult(
                text: merger.snapshot.text.trimmingCharacters(in: .whitespacesAndNewlines),
                outcome: nil,
                hitDeadline: false,
                failure: failure.value ?? "Speech recognition stopped unexpectedly."
            )
            lastResult = result
            phase = .idle
            onUnexpectedEnd?(result)
        case .draining:
            phase = .idle
        case .idle, .finishing:
            break
        }
    }

    /// True if `task` finished before `deadline`.
    nonisolated static func waitForCompletion(of task: Task<Void, Never>, deadline: Duration) async -> Bool {
        let once = Once()
        return await withCheckedContinuation { continuation in
            Task {
                await task.value
                if once.claim() { continuation.resume(returning: true) }
            }
            Task {
                try? await Task.sleep(for: deadline)
                if once.claim() { continuation.resume(returning: false) }
            }
        }
    }
}

/// The pipeline run's error, shared between the run task and the session.
private final class RunFailure: Sendable {
    private let message = Mutex<String?>(nil)
    func record(_ error: any Error) { message.withLock { $0 = String(describing: error) } }
    var value: String? { message.withLock { $0 } }
}
