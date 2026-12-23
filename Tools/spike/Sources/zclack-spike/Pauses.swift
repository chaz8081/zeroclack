import AppleIntelligenceEngine
import AppleSpeechEngine
import FluidAudioEngine
import Foundation
import ZclackAudio
import ZclackCore

/// `zclack-spike pauses`: replays the recordings through the app's own dictation code
/// (`DictationSession`, `DictationPipeline`, `TranscriptMerger`, cleanup), with a pause added in
/// the middle of each one, and prints what would be pasted. `run` scores pass-2 text alone, so it
/// can't show what the merge of the two passes does at a pause; this does.
@MainActor
func pausesEval(
    set name: String, pauses: [TimeInterval], tail: TimeInterval, chain: Int, joins: Bool, limit: Int?, only: [String],
    realtime: Bool, useModel: Bool, verbose: Bool
) async throws {
    let set = try FixtureSet.load(name)
    let items = Array(set.items.filter { only.isEmpty || only.contains($0.id) }.prefix(limit ?? .max))
    // `chain` recordings in a row make one long dictation.
    let dictations = stride(from: 0, to: items.count, by: chain).map { Array(items[$0..<min($0 + chain, items.count)]) }
    let pass1 = AppleStreamingRecognizer()
    let detector = SileroUtteranceDetector(modelRoot: Paths.modelsRoot)
    let pass2 = ParakeetSegmentRecognizer(modelRoot: Paths.modelsRoot)
    try await pass1.prepare()
    try await detector.prepare()
    try await pass2.prepare()
    let onset = SpeechOnsetDetector(modelRoot: Paths.modelsRoot)
    let model: (any TextCleaner)? = useModel ? AppleIntelligenceCleaner() : nil

    for pause in pauses {
        var total = WERResult()
        var leftovers = 0
        var changed = 0
        var stops: [TimeInterval] = []
        var punctuation = PunctuationResult()
        for dictation in dictations {
            var samples: [Float] = []
            for item in dictation {
                let recorded = try AudioFileLoader.loadPipelineSamples(url: set.audioURL(item))
                guard let span = try await onset.speechSpan(recorded) else { continue }
                samples += withPause(pause, in: recorded, speech: span, tail: tail)
            }
            let id = dictation.map(\.id).joined(separator: "+")
            let reference = dictation.map(\.reference).joined(separator: " ")
            let recognizer = RecordingRecognizer(
                base: DictationPipeline(pass1: pass1, refinement: .init(detector: detector, pass2: pass2),
                    joinLimit: joins ? DictationPipeline.defaultJoinLimit : 0))
            let capture = ReplayCapture(samples: samples, realtime: realtime)
            let session = DictationSession(
                capture: capture, inserter: NoInserter(), stopDeadline: realtime ? .milliseconds(1500) : .seconds(60))
            guard session.start(with: recognizer, cleanup: CleanupPipeline(rules: true, model: model)) else { continue }
            await capture.delivered()
            let stopped = ContinuousClock.now
            guard let result = await session.stop() else { continue }
            stops.append(seconds(stopped.duration(to: .now)))

            let wer = WordErrorRate.compute(reference: reference, hypothesis: result.text)
            total = total + wer
            punctuation = punctuation + PunctuationScore.compute(
                reference: reference, hypothesis: result.text, referenceSeams: [])
            let kept = recognizer.keptPass1Words()
            leftovers += kept.count
            if !kept.isEmpty { changed += 1 }
            if verbose || !kept.isEmpty || wer.errors > 0 {
                print(String(format: "%@ pause %.1f  errors %d%@", id, pause, wer.errors, result.hitDeadline ? "  DEADLINE" : ""))
                print("   text: \(result.text)")
                if !kept.isEmpty { print("   pass-1 words kept: " + kept.map(describe).joined(separator: ", ")) }
                if verbose { for line in recognizer.log() { print("   " + line) } }
            }
        }
        print(String(format: "== pause %.1f s, tail %.1f s: WER %.2f%%, punctuation F1 %.0f%%, %d pass-1 words kept in %d of %d dictations",
                     pause, tail, total.rate * 100, punctuation.total.f1 * 100, leftovers, changed, dictations.count))
        // Without the real-time pace, stopping waits for all the work.
        if realtime, let slowest = stops.max() {
            print(String(format: "   stop to text: mean %.2f s, slowest %.2f s", stops.reduce(0, +) / Double(stops.count), slowest))
        }
    }
}

private func describe(_ word: TimedWord) -> String {
    String(format: "\"%@\" %.2f–%.2f", word.text, word.span.start, word.span.end)
}

/// `samples` with `pause` seconds of the recording's own room noise at the quietest 80 ms of the
/// middle third of the speech. Unlike digital silence, that is what a microphone hears.
private func withPause(_ pause: TimeInterval, in samples: [Float], speech: TimeSpan, tail: TimeInterval = 0) -> [Float] {
    guard pause > 0 || tail > 0 else { return samples }
    let rate = Double(AudioChunk.sampleRate)
    var buffer = SampleBuffer()
    buffer.append(AudioChunk(samples: samples, startSample: 0))
    let third = (speech.end - speech.start) / 3
    let at = buffer.quietestTime(from: speech.start + third, to: speech.end - third, frame: 0.08)
    // The quietest stretch before or after the speech, played forwards and backwards: no clicks.
    let room = buffer.quietestTime(from: 0, to: buffer.duration, frame: 0.2)
    let noise = buffer.slice(from: room - 0.1, to: room + 0.1)
    let loop = noise + noise.reversed()
    let index = Int((at * rate).rounded())
    func quiet(_ seconds: TimeInterval) -> [Float] { (0..<Int(seconds * rate)).map { loop[$0 % loop.count] } }
    return Array(samples[..<index]) + quiet(pause) + Array(samples[index...]) + quiet(tail)
}

private final class NoInserter: TextInserter {
    var isSecureInputActive: Bool { false }
    func insert(_ text: String) async -> InsertionOutcome { .pasted }
}

/// Feeds recorded samples like the microphone does: 100 ms chunks, each once its audio is over.
private final class ReplayCapture: AudioCapture, @unchecked Sendable {
    private let samples: [Float]
    private let realtime: Bool
    private var feeder: Task<Void, Never>?
    private var input: AsyncStream<AudioChunk>.Continuation?

    init(samples: [Float], realtime: Bool) {
        self.samples = samples
        self.realtime = realtime
    }

    var interruption: CaptureInterruption? { nil }

    func start() throws -> AsyncStream<AudioChunk> {
        let (stream, input) = AsyncStream<AudioChunk>.makeStream()
        self.input = input
        let start = ContinuousClock.now
        feeder = Task.detached { [samples, realtime] in
            for chunk in AudioChunk.split(samples) {
                if realtime {
                    try? await Task.sleep(until: start + .seconds(chunk.endTime), tolerance: .zero, clock: .continuous)
                }
                input.yield(chunk)
            }
        }
        return stream
    }

    func delivered() async { await feeder?.value }
    func stop() { input?.finish() }
}

/// Passes events through and remembers them.
private final class RecordingRecognizer: DictationRecognizer, @unchecked Sendable {
    private let base: DictationPipeline
    private let lock = NSLock()
    private var events: [(at: TimeInterval, event: TranscriptEvent)] = []
    private let started = ContinuousClock.now

    init(base: DictationPipeline) { self.base = base }

    var refines: Bool { base.refines }

    func run(audio: AsyncStream<AudioChunk>, emit: @escaping @Sendable (TranscriptEvent) -> Void) async throws {
        try await base.run(audio: audio) { event in
            self.lock.withLock { self.events.append((seconds(self.started.duration(to: .now)), event)) }
            emit(event)
        }
    }

    /// The pass-1 words in the final text: usually repeats of a word pass 2 has as well.
    func keptPass1Words() -> [TimedWord] {
        var merger = TranscriptMerger(pass1FinalIsConfirmed: false)
        for entry in lock.withLock({ events }) { merger.apply(entry.event) }
        return merger.wordsOnlyPass1Heard
    }

    func log() -> [String] {
        lock.withLock {
            events.compactMap { at, event in
                switch event {
                case .pass1(let result) where result.isFinal:
                    String(format: "%6.2f pass 1 final %.2f–%.2f: ", at, result.span.start, result.span.end)
                        + result.words.map(describe).joined(separator: ", ")
                case .pass1(let result):
                    String(format: "%6.2f pass 1 volatile %.2f–%.2f: ", at, result.span.start, result.span.end)
                        + result.words.map(describe).joined(separator: ", ")
                case .pass2(let segment):
                    String(format: "%6.2f pass 2 #%d %.2f–%.2f: ", at, segment.index, segment.coverage.start, segment.coverage.end)
                        + segment.text
                }
            }
        }
    }
}

