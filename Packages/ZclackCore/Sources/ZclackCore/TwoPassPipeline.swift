import Foundation

/// Pass 1 streams hypotheses; when the detector closes an utterance, pass 2 re-transcribes
/// that padded segment and emits confirmed text. Pass 2 never blocks pass 1.
public struct TwoPassPipeline: StreamingRecognizer {
    let pass1: any StreamingRecognizer
    let detector: any UtteranceDetector
    let pass2: any SegmentRecognizer
    let padding: TimeInterval

    public init(
        pass1: any StreamingRecognizer,
        detector: any UtteranceDetector,
        pass2: any SegmentRecognizer,
        padding: TimeInterval = 0.2
    ) {
        self.pass1 = pass1
        self.detector = detector
        self.pass2 = pass2
        self.padding = padding
    }

    public func prepare() async throws {
        try await pass1.prepare()
        try await detector.prepare()
        try await pass2.prepare()
    }

    public func run(audio: AsyncStream<AudioChunk>, emit: @escaping @Sendable (RecognitionEvent) -> Void) async throws {
        let (pass1Audio, pass1Input) = AsyncStream<AudioChunk>.makeStream()
        let (jobs, jobInput) = AsyncStream<SegmentJob>.makeStream()
        let pass1 = self.pass1
        let pass2 = self.pass2
        let detector = self.detector
        let padding = self.padding

        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                try await pass1.run(audio: pass1Audio) { emit($0.asHypothesis) }
            }
            group.addTask {
                for await job in jobs {
                    guard !job.samples.isEmpty else { continue }
                    let text = try await pass2.transcribe(samples: job.samples)
                    emit(.confirmed(text: text, span: job.span))
                }
            }
            group.addTask {
                defer {
                    pass1Input.finish()
                    jobInput.finish()
                }
                var buffer = SampleBuffer()
                var cutter = SegmentCutter(padding: padding)
                for await chunk in audio {
                    pass1Input.yield(chunk)
                    buffer.append(chunk)
                    for boundary in try await detector.process(chunk) {
                        if let job = cutter.handle(boundary, buffer: buffer) { jobInput.yield(job) }
                    }
                }
                pass1Input.finish()
                for boundary in await detector.flush() {
                    if let job = cutter.handle(boundary, buffer: buffer) { jobInput.yield(job) }
                }
                if let job = cutter.finish(buffer: buffer) { jobInput.yield(job) }
            }
            // First error exits the body, which cancels the sibling tasks.
            for try await _ in group {}
        }
    }
}
