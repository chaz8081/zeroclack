import Foundation
import Observation
import Synchronization

/// A segment's rules-cleaned text, for the model to refine.
private struct CleanupJob: Sendable {
    let index: Int
    let base: String
}

/// Why live audio ended before `stop()` (ADR-012).
public enum CaptureInterruption: Sendable, Equatable {
    /// The input device changed and capture could not restart on the new one.
    case inputChanged
    /// No input device is left (the microphone in use went away).
    case inputLost
}

/// Which part of a dictation failed, for `DictationSession.onError`.
public enum DictationFailureStage: Sendable, Equatable {
    /// The microphone didn't start.
    case captureStart
    /// Recognition failed while dictating.
    case pipeline
}

/// Live audio for one session (the microphone, or a fake in tests).
public protocol AudioCapture: Sendable {
    func start() throws -> AsyncStream<AudioChunk>
    /// Stops capturing. Must finish the stream returned by `start()`: the session relies on
    /// that to end the pipeline's audio, which lets the run drain and finish.
    func stop()
    /// Set when the capture finished the stream by itself, before `stop()`; nil otherwise.
    /// Must be set before the stream finishes. `start()` clears it.
    var interruption: CaptureInterruption? { get }
    /// Gets ready, in the background, so the next `start()` is quicker. Must not start
    /// capturing: the microphone is on only between `start()` and `stop()` (ADR-012).
    func prepare()
    /// Stops keeping capture ready and releases what `prepare()` held (microphone access was
    /// turned off, say).
    func unprepare()
    /// How loud the microphone is now, 0 to 1, for the panel's meter. 0 when it is off. Only
    /// this one number is kept, never stored.
    var level: Float { get }
}

extension AudioCapture {
    public func prepare() {}
    public func unprepare() {}
    public func willQuit() {}
    public var level: Float { 0 }
}

/// The app a text was meant for: a name to show, and the identifier macOS is asked about.
public struct PasteTarget: Sendable, Equatable {
    public var name: String
    public var bundleIdentifier: String

    public init(name: String, bundleIdentifier: String) {
        self.name = name
        self.bundleIdentifier = bundleIdentifier
    }
}

public enum InsertionOutcome: Sendable, Equatable {
    /// ⌘V was sent, and something read the text. That is a good sign, not a proof: it can also have
    /// been another program than the app in front (ADR-027).
    case pasted
    /// Accessibility is not granted: the text was left on the clipboard for the user to paste.
    case copiedOnly
    /// The user lets zclack control some apps, but not this one (macOS 27.3 or later, ADR-027). The
    /// text was left on the clipboard, as with `copiedOnly`.
    case appNotAllowed(PasteTarget)
    /// ⌘V was sent, but nothing has read the text. It is on the clipboard. The app is set if macOS
    /// may still want the user's permission for it (macOS 27.3 or later).
    case notTaken(PasteTarget?)
    /// Secure input (a password field) is active: nothing was inserted (spec §3.4).
    case blockedBySecureInput
}

/// What was on the clipboard before a paste does not come back, or not all of it (ADR-027).
public struct ClipboardLoss: Sendable, Equatable {
    public enum Reason: Sendable {
        /// The app that owns it did not hand it over in time.
        case tooSlow
        /// More than zclack keeps in memory.
        case tooBig
        /// macOS would ask the user before zclack may read the clipboard, or refuses.
        case notAllowed
    }

    public var reason: Reason
    /// Only some forms of it are missing: a table comes back as text, without its picture.
    public var isPartial: Bool

    public init(reason: Reason, isPartial: Bool) {
        self.reason = reason
        self.isPartial = isPartial
    }
}

@MainActor
public protocol TextInserter: AnyObject {
    /// A password field (or similar) has turned on secure input, so text heard now may be a password.
    var isSecureInputActive: Bool { get }
    func insert(_ text: String) async -> InsertionOutcome
    /// Called if the text is read after all, once `insert` has returned `notTaken`.
    var onLateRead: (@MainActor () -> Void)? { get set }
    /// Set after `insert` if the old clipboard can't be put back, or not all of it.
    var clipboardLoss: ClipboardLoss? { get }
    /// Set after `insert` has returned `notTaken` if something else replaced the text on the clipboard.
    var textLeftClipboard: Bool { get }
    /// A dictation has started: the time to look at the clipboard, which `insert` will put back.
    func prepare()
    /// The dictation ended, and there is nothing to insert. Not needed after `insert`.
    func unprepare()
    /// The app is about to quit. From here on, a read of the text is not a paste.
    func willQuit()
}

extension TextInserter {
    public var onLateRead: (@MainActor () -> Void)? {
        get { nil }
        set {}
    }
    public var clipboardLoss: ClipboardLoss? { nil }
    public var textLeftClipboard: Bool { false }
    public func prepare() {}
    public func unprepare() {}
    public func willQuit() {}
}

public struct DictationResult: Sendable, Equatable {
    public var text: String
    /// nil when nothing was inserted (no text, or the pipeline failed while listening).
    /// `.blockedBySecureInput` also after such a failure, if a password field was active then:
    /// the text may be a password, so it is treated like one that could not be pasted.
    public var outcome: InsertionOutcome?
    /// True when the stop deadline passed first, so unconfirmed audio used pass-1 text.
    public var hitDeadline: Bool
    /// True when the stop deadline passed with audio at the end that neither pass had heard yet:
    /// words spoken there are lost. False when pass 1 had caught up and only pass 2 was late.
    public var endMayBeMissing: Bool
    /// Why the pipeline or microphone failed, if it did.
    public var failure: String?
    /// Set when the microphone ended the dictation (ADR-012). The text heard until then was
    /// still inserted, as on a normal stop.
    public var interruption: CaptureInterruption?
    /// How long the microphone was on: from the start to the stop (or to the microphone or the
    /// engine ending the dictation).
    public var duration: Duration
    /// The dictation's 16 kHz mono samples, only when the session was started with
    /// `keepingAudio` (opt-in history audio, ADR-015); nil otherwise. Only the result handed out
    /// by `stop()` or `onUnexpectedEnd` carries it; the session's `lastResult` never does.
    public var audio: [Float]?
    /// True when the dictation ran longer than `audioLimit`, so `audio` holds only its
    /// beginning. The text is complete: the recognizer heard everything.
    public var audioWasCut: Bool
    /// How much of a dictation's audio is kept (ADR-030).
    public static let audioLimit: Duration = .seconds(600)

    /// The same result without its audio, for anything kept after the dictation.
    public var withoutAudio: DictationResult {
        var copy = self
        copy.audio = nil
        return copy
    }

    public init(
        text: String, outcome: InsertionOutcome?, hitDeadline: Bool, failure: String?,
        interruption: CaptureInterruption? = nil, duration: Duration = .zero, audio: [Float]? = nil,
        endMayBeMissing: Bool = false, audioWasCut: Bool = false
    ) {
        self.text = text
        self.outcome = outcome
        self.hitDeadline = hitDeadline
        self.endMayBeMissing = endMayBeMissing
        self.failure = failure
        self.interruption = interruption
        self.duration = duration
        self.audio = audio
        self.audioWasCut = audioWasCut
    }
}

/// Keeps a copy of the samples passing from the capture to the recognizer (ADR-015). It adds no
/// capture of its own: it sees exactly the chunks the recognizer gets, while the microphone is on.
/// It keeps only the first `DictationResult.audioLimit`, so a long dictation can't fill memory.
private final class AudioKeeper: Sendable {
    private static let limit = Int(DictationResult.audioLimit.components.seconds) * AudioChunk.sampleRate
    private let samples = Mutex<[Float]>([])
    private let cut = Mutex(false)
    private let forwarding = Mutex<Task<Void, Never>?>(nil)

    var value: [Float] { samples.withLock { $0 } }
    /// Samples arrived that were over the limit.
    var wasCut: Bool { cut.withLock { $0 } }

    /// `source`, passed through unchanged, with each chunk's samples kept.
    func tee(_ source: AsyncStream<AudioChunk>) -> AsyncStream<AudioChunk> {
        let (stream, sink) = AsyncStream<AudioChunk>.makeStream()
        // Holds the keeper until the capture's stream ends.
        let task = Task.detached(priority: .userInitiated) { [self] in
            for await chunk in source {
                let dropped = self.samples.withLock { samples in
                    let room = Self.limit - samples.count
                    samples.append(contentsOf: chunk.samples.prefix(room))
                    return chunk.samples.count > room
                }
                if dropped { self.cut.withLock { $0 = true } }
                sink.yield(chunk)
            }
            sink.finish()
        }
        forwarding.withLock { $0 = task }
        sink.onTermination = { _ in task.cancel() }
        return stream
    }

    /// Waits until every chunk the capture delivered is kept. Call after the capture stopped.
    func drained() async {
        await forwarding.withLock { $0 }?.value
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
    /// The microphone's level while listening, else 0. Not observed: the meter reads it on a timer.
    public var level: Float { phase == .listening ? capture.level : 0 }
    /// True when the current (or last) dictation's recognizer refines with pass 2; false for
    /// pass 1 alone. Set when a dictation starts.
    public private(set) var isRefining = false
    /// Called when the dictation ends by itself while listening: an engine failed (nothing was
    /// inserted), or the microphone ended the audio (`interruption` is set, and the text was
    /// inserted as on a normal stop).
    @ObservationIgnored public var onUnexpectedEnd: ((DictationResult) -> Void)?
    /// Called when the microphone ended the audio by itself and the session starts finishing
    /// (`onUnexpectedEnd` follows once the text is inserted).
    @ObservationIgnored public var onMicrophoneEnded: ((CaptureInterruption) -> Void)?

    /// Gets the real error behind a `DictationResult.failure` sentence, before the result is
    /// handed out. For the error log: it must not keep anything the error says.
    @ObservationIgnored public var onError: (@MainActor (DictationFailureStage, any Error) -> Void)?

    private let capture: any AudioCapture
    private let inserter: any TextInserter
    private let stopDeadline: Duration
    private let cleanupDeadline: Duration
    /// Past the stop deadline, more audio than this without a word after the last one counts as
    /// not heard (`endMayBeMissing`); less is the usual silence before the stop.
    private let unheardLimit: Duration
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
    /// The segment the model is working on, and that work.
    @ObservationIgnored private var refining: (index: Int, work: Task<CleanupOutcome, Never>)?
    @ObservationIgnored private var audioKeeper: AudioKeeper?
    @ObservationIgnored private var startedAt = ContinuousClock.now
    @ObservationIgnored private var listened: Duration = .zero

    public init(
        capture: any AudioCapture, inserter: any TextInserter, stopDeadline: Duration = .milliseconds(1500),
        cleanupDeadline: Duration = .milliseconds(800), unheardLimit: Duration = .seconds(2)
    ) {
        self.capture = capture
        self.inserter = inserter
        self.stopDeadline = stopDeadline
        self.cleanupDeadline = cleanupDeadline
        self.unheardLimit = unheardLimit
    }

    /// Starts listening. Returns false while a session is active or still draining, or if the
    /// microphone fails to start. With `keepingAudio`, the result carries the dictation's samples
    /// (history audio, ADR-015): a copy of what the recognizer hears, no extra capture.
    @discardableResult
    public func start(
        with recognizer: any DictationRecognizer, cleanup: CleanupPipeline? = nil, keepingAudio: Bool = false
    ) -> Bool {
        guard phase == .idle, runFinished else { return false }
        var audio: AsyncStream<AudioChunk>
        do {
            audio = try capture.start()
        } catch {
            onError?(.captureStart, error)
            lastResult = DictationResult(
                text: "", outcome: nil, hitDeadline: false,
                failure: userSentence(error, otherwise: "The microphone couldn't start. Try again."))
            return false
        }
        startedAt = ContinuousClock.now
        listened = .zero
        if keepingAudio {
            let keeper = AudioKeeper()
            audio = keeper.tee(audio)
            audioKeeper = keeper
        } else {
            audioKeeper = nil
        }
        generation += 1
        let current = generation
        let failure = RunFailure()
        self.failure = failure
        merger = TranscriptMerger(
            pass1FinalIsConfirmed: !recognizer.refines, joinsSentencesAtSeams: cleanup?.rules == true,
            dropsRestartsAtSeams: cleanup?.rules == true)
        isRefining = recognizer.refines
        snapshot = .empty
        lastResult = nil
        acceptingEvents = true
        runFinished = false
        phase = .listening

        self.cleanup = (cleanup?.isActive ?? false) ? cleanup : nil
        cleanupInput = nil
        cleanupTask = nil
        refining = nil
        // Rules apply to each segment as it arrives (see the event loop); only the model, which
        // is slow, runs here. A model result replaces the rules text only if the model's output
        // was used, so a slow, failed or cancelled model leaves the rules text in place. Each
        // call gets `pipeline.budget(for:)`, longer for long segments (the user is still talking);
        // at stop, the wait for this task is capped at `cleanupDeadline` instead.
        if let pipeline = self.cleanup, pipeline.model != nil {
            let (jobs, input) = AsyncStream<CleanupJob>.makeStream()
            cleanupInput = input
            // One segment at a time, in order, so each sees the earlier segments' cleaned text.
            cleanupTask = Task { [weak self] in
                for await job in jobs {
                    // Stopped (or a newer session): start no more model work.
                    guard !Task.isCancelled, self?.acceptingEvents == true,
                          let context = self?.cleanupContext(before: job.index, generation: current)
                    else { return }
                    // Pass 2 has heard this segment again, with more speech: a newer job follows.
                    guard self?.isCurrent(job) == true else { continue }
                    let work = Task { await pipeline.refine(job.base, context: context) }
                    self?.refining = (job.index, work)
                    let outcome = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
                    guard !Task.isCancelled, let self, self.generation == current, self.acceptingEvents else { return }
                    self.refining = nil
                    guard outcome.source == .model, self.isCurrent(job) else { continue }
                    self.merger.applyCleaned(index: job.index, text: outcome.text)
                    self.snapshot = self.merger.snapshot
                }
            }
        }

        let (events, sink) = AsyncStream<TranscriptEvent>.makeStream()
        let report = onError
        runTask = Task.detached(priority: .userInitiated) {
            do {
                try await recognizer.run(audio: audio) { sink.yield($0) }
            } catch {
                failure.record(userSentence(error, otherwise: recognitionStopped))
                // A run cancelled after the stop deadline did not fail.
                if !(error is CancellationError) { await report?(.pipeline, error) }
            }
            sink.finish()
        }
        consumeTask = Task { [weak self] in
            for await event in events {
                guard let self else { return }
                guard self.generation == current, self.acceptingEvents else { continue }
                let changed = self.merger.apply(event)
                let jobs = changed.compactMap { self.cleanRules($0) }
                self.snapshot = self.merger.snapshot
                for job in jobs { self.cleanupInput?.yield(job) }
            }
            self?.runEnded(generation: current)
        }
        return true
    }

    /// Stops listening and inserts the text (unless `inserting` is false). Returns nil if not
    /// listening.
    @discardableResult
    public func stop(inserting: Bool = true) async -> DictationResult? {
        guard phase == .listening, let runTask, let consumeTask else { return nil }
        phase = .finishing
        listened = startedAt.duration(to: .now)
        capture.stop()
        // The microphone may have ended the audio just before this stop: keep its reason.
        let interruption = capture.interruption
        let finished = await Self.waitForCompletion(of: runTask, deadline: stopDeadline)
        if finished {
            await consumeTask.value // apply every event the run produced
        } else {
            // Nobody will see the rest of this run: stop its work. The session stays `.draining`
            // (refusing restarts) until the run actually ends.
            runTask.cancel()
        }
        return await finish(runFinished: finished, interruption: interruption, inserting: inserting)
    }

    /// The end of a dictation once the run is done (or past its deadline): final text, cleanup
    /// wait, insertion. Called in `.finishing`.
    private func finish(
        runFinished finished: Bool, interruption: CaptureInterruption?, inserting: Bool = true
    ) async -> DictationResult {
        if finished {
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
        let text = finalText()
        let keeper = audioKeeper
        audioKeeper = nil
        await keeper?.drained()
        let outcome: InsertionOutcome? = text.isEmpty || !inserting ? nil : await inserter.insert(text)
        let result = DictationResult(
            text: text, outcome: outcome, hitDeadline: !finished, failure: finished ? failure.value : nil,
            interruption: interruption, duration: listened, audio: keeper?.value,
            endMayBeMissing: !finished && listened - .seconds(merger.heardThrough) > unheardLimit,
            audioWasCut: keeper?.wasCut ?? false)
        lastResult = result.withoutAudio
        phase = runFinished ? .idle : .draining
        return result
    }

    /// For a non-empty segment with cleanup on: applies the rules to it at once, and
    /// returns the model job to queue (nil when there is no model, so `cleanupInput` is nil).
    private func cleanRules(_ segment: ConfirmedSegment) -> CleanupJob? {
        guard let pipeline = cleanup,
              !segment.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        let context = CleanupContext(previousText: merger.contextBefore(segmentIndex: segment.index))
        let base = pipeline.rulesOnly(segment.text, context: context).text
        if pipeline.rules { merger.applyCleaned(index: segment.index, text: base) }
        // The model's work on an earlier hearing of this segment is no use any more: free it.
        if let refining, refining.index == segment.index { refining.work.cancel() }
        return CleanupJob(index: segment.index, base: base)
    }

    /// The text to insert: one rules pass over everything (pass-1-only words, seams between
    /// segments; idempotent on text already cleaned), trimmed. With rules on, a trailing comma or
    /// semicolon goes too: segments keep it to join the next one, but nothing follows the
    /// inserted text. The snapshot is set to match as one confirmed run, so a kept panel shows
    /// exactly the text that was inserted or copied, never in gray.
    private func finalText() -> String {
        var text = merger.snapshot.text
        if cleanup?.rules == true {
            text = RuleCleaner.clean(text).trimmingCharacters(in: .whitespacesAndNewlines)
            while let last = text.last, ",; \t".contains(last) { text.removeLast() }
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if snapshot.text != text || snapshot.runs.contains(where: { $0.style != .confirmed }) {
            snapshot = text.isEmpty ? .empty : TranscriptSnapshot(runs: [.init(text: text, style: .confirmed)])
        }
        return text
    }

    /// Whether the segment still has the text this job started from.
    private func isCurrent(_ job: CleanupJob) -> Bool {
        merger.currentText(ofSegment: job.index) == job.base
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
            listened = startedAt.duration(to: .now)
            capture.stop()
            if failure.value == nil, let interruption = capture.interruption {
                // The microphone ended the audio and the run drained all of it: end as on a
                // normal stop, insertion included (ADR-012).
                phase = .finishing
                onMicrophoneEnded?(interruption)
                Task { [weak self] in
                    guard let self else { return }
                    let result = await self.finish(runFinished: true, interruption: interruption)
                    self.onUnexpectedEnd?(result)
                }
                return
            }
            acceptingEvents = false
            cleanupInput?.finish()
            cleanupTask?.cancel()
            // The capture was just stopped: its last chunk may still be on its way to the keeper,
            // so this audio can miss up to ~100 ms at the end.
            let audio = audioKeeper?.value
            let audioWasCut = audioKeeper?.wasCut ?? false
            audioKeeper = nil
            let text = finalText()
            let result = DictationResult(
                text: text,
                outcome: !text.isEmpty && inserter.isSecureInputActive ? .blockedBySecureInput : nil,
                hitDeadline: false,
                failure: failure.value ?? recognitionStopped,
                duration: listened,
                audio: audio,
                audioWasCut: audioWasCut
            )
            lastResult = result.withoutAudio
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

private let recognitionStopped = "Speech recognition stopped unexpectedly. Try again."

/// `DictationResult.failure` is shown to the user. Only a `LocalizedError`'s description is a
/// sentence written for them; any other error would read as a type name.
private func userSentence(_ error: any Error, otherwise fallback: String) -> String {
    (error as? any LocalizedError)?.errorDescription ?? fallback
}

/// The pipeline run's error, shared between the run task and the session.
private final class RunFailure: Sendable {
    private let message = Mutex<String?>(nil)
    func record(_ sentence: String) { message.withLock { $0 = sentence } }
    var value: String? { message.withLock { $0 } }
}
