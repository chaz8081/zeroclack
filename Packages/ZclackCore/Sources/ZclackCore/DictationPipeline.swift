import Foundation

/// Pass 1 with word timings, for the app's transcript merge.
public protocol TimedStreamingRecognizer: Sendable {
    /// Loads models. Must not touch the network.
    func prepare() async throws
    func runTimed(audio: AsyncStream<AudioChunk>, emit: @escaping @Sendable (Pass1Result) -> Void) async throws
}

/// What a dictation session runs: audio in, transcript events out.
public protocol DictationRecognizer: Sendable {
    /// True when pass 2 confirms the text; false when pass-1 final text is the final text.
    var refines: Bool { get }
    func run(audio: AsyncStream<AudioChunk>, emit: @escaping @Sendable (TranscriptEvent) -> Void) async throws
}

/// The app's pipeline (ADR-008 pipeline B). Pass 1 streams timed words. With a refinement stage,
/// the detector closes utterances and pass 2 re-transcribes each one; without it (pipeline A
/// fallback), pass-1 final text is the final text. Spec §4.1: a failed pass-2 segment is skipped
/// and keeps its pass-1 words, and so is one where pass 2 heard no words; a failed detector stops
/// refining. Pass 2 never blocks pass 1.
///
/// After a pause, pass 2 hears the speech before it again together with the new speech, up to
/// `joinLimit` seconds in all, and the result replaces the earlier segment (ADR-020).
public struct DictationPipeline: DictationRecognizer {
    public struct Refinement: Sendable {
        public let detector: any UtteranceDetector
        public let pass2: any SegmentRecognizer

        public init(detector: any UtteranceDetector, pass2: any SegmentRecognizer) {
            self.detector = detector
            self.pass2 = pass2
        }
    }

    let pass1: any TimedStreamingRecognizer
    let refinement: Refinement?
    let padding: TimeInterval
    let maxSegment: TimeInterval
    let joinLimit: TimeInterval

    /// Parakeet's window is 15 s. It takes the same time for any shorter audio, so hearing the
    /// earlier speech again costs nothing; longer audio is split and put together again.
    public static let defaultJoinLimit: TimeInterval = 15

    public init(
        pass1: any TimedStreamingRecognizer,
        refinement: Refinement?,
        padding: TimeInterval = 0.2,
        maxSegment: TimeInterval = 20,
        joinLimit: TimeInterval = DictationPipeline.defaultJoinLimit
    ) {
        self.pass1 = pass1
        self.refinement = refinement
        self.padding = padding
        self.maxSegment = maxSegment
        self.joinLimit = joinLimit
    }

    public var refines: Bool { refinement != nil }

    public func run(audio: AsyncStream<AudioChunk>, emit: @escaping @Sendable (TranscriptEvent) -> Void) async throws {
        let pass1 = self.pass1
        guard let refinement else {
            try await pass1.runTimed(audio: audio) { emit(.pass1($0)) }
            return
        }
        let (pass1Audio, pass1Input) = AsyncStream<AudioChunk>.makeStream()
        let (jobs, jobInput) = AsyncStream<SegmentJob>.makeStream()
        let padding = self.padding
        let maxSegment = self.maxSegment
        let joinLimit = self.joinLimit

        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                try await pass1.runTimed(audio: pass1Audio) { emit(.pass1($0)) }
            }
            group.addTask {
                for await job in jobs {
                    guard !job.samples.isEmpty else { continue }
                    let text: String
                    do {
                        text = try await refinement.pass2.transcribe(samples: job.samples)
                    } catch let error where !(error is CancellationError) {
                        continue // keep this segment's pass-1 words
                    }
                    // No words (Parakeet returns "" below its 0.3 s minimum): an empty segment
                    // would delete the pass-1 words it covers, so keep them instead.
                    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                    emit(.pass2(ConfirmedSegment(index: job.index, text: text, coverage: job.coverage)))
                }
            }
            group.addTask {
                defer {
                    pass1Input.finish()
                    jobInput.finish()
                }
                var buffer = SampleBuffer()
                var cutter = SegmentCutter(padding: padding, maxDuration: maxSegment, joinLimit: joinLimit)
                var detecting = true
                for await chunk in audio {
                    pass1Input.yield(chunk)
                    guard detecting else { continue }
                    buffer.append(chunk)
                    do {
                        for boundary in try await refinement.detector.process(chunk) {
                            if let job = cutter.handle(boundary, buffer: buffer) { jobInput.yield(job) }
                        }
                    } catch let error where !(error is CancellationError) {
                        detecting = false // pass 1 keeps going; the open utterance keeps pass-1 text
                        continue
                    }
                    if let job = cutter.forceCutIfNeeded(buffer: buffer) { jobInput.yield(job) }
                }
                pass1Input.finish()
                // Cancelled (the session gave up on this run): don't close and refine the rest.
                guard detecting, !Task.isCancelled else { return }
                for boundary in await refinement.detector.flush() {
                    if let job = cutter.handle(boundary, buffer: buffer) { jobInput.yield(job) }
                }
                if let job = cutter.finish(buffer: buffer) { jobInput.yield(job) }
            }
            // First error exits the body, which cancels the sibling tasks.
            for try await _ in group {}
        }
    }
}
