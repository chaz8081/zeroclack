import FluidAudioEngine
import Foundation
import ZclackAudio
import ZclackCore

/// Push-to-talk release simulation. Each fixture is cut `releaseTail` seconds after its
/// reference speech end, as if the user released the hotkey shortly after the last word.
/// Without the cut, trailing fixture silence lets VAD/endpointing pipelines finish inside the
/// silence (hiding post-release latency) and penalizes pipelines without endpointing.
let releaseTail: TimeInterval = 0.3

struct ReplayInput {
    let item: FixtureItem
    /// Truncated to `span.end + releaseTail`; empty when no speech was found.
    let samples: [Float]
    /// Reference speech span, or nil when the fixture has no detectable speech.
    let span: TimeSpan?
    /// Where `--pause` inserted its silence (seconds into `samples`); nil without `--pause`.
    var pauseAt: TimeInterval? = nil
}

/// Loads fixtures and their reference speech spans before measuring, so neither counts toward the pipeline.
///
/// `pause`: seconds of silence inserted at the quietest 80 ms of the middle third of the
/// speech span, so the detector cuts the utterance there, as at a thinking pause mid-sentence.
/// Measures how pass 2 punctuates the seam between the two segments.
func loadInputs(_ set: FixtureSet, limit: Int?, pause: TimeInterval? = nil) async throws -> [ReplayInput] {
    let detector = SpeechOnsetDetector(modelRoot: Paths.modelsRoot)
    var inputs: [ReplayInput] = []
    for item in set.items.prefix(limit ?? Int.max) {
        let samples = try AudioFileLoader.loadPipelineSamples(url: set.audioURL(item))
        guard let span = try await detector.speechSpan(samples) else {
            inputs.append(ReplayInput(item: item, samples: [], span: nil))
            continue
        }
        let cut = min(samples.count, Int(((span.end + releaseTail) * Double(AudioChunk.sampleRate)).rounded()))
        var kept = Array(samples.prefix(cut))
        var keptSpan = span
        var pauseAt: TimeInterval?
        if let pause {
            var buffer = SampleBuffer()
            buffer.append(AudioChunk(samples: kept, startSample: 0))
            let third = (span.end - span.start) / 3
            let at = buffer.quietestTime(from: span.start + third, to: span.end - third, frame: 0.08)
            let index = Int((at * Double(AudioChunk.sampleRate)).rounded())
            kept.insert(contentsOf: [Float](repeating: 0, count: Int(pause * Double(AudioChunk.sampleRate))), at: index)
            keptSpan = TimeSpan(start: span.start, end: span.end + pause)
            pauseAt = Double(index) / Double(AudioChunk.sampleRate)
        }
        inputs.append(ReplayInput(item: item, samples: kept, span: keptSpan, pauseAt: pauseAt))
    }
    return inputs
}

func runSet(
    _ id: PipelineID, set: FixtureSet, limit: Int?, realtime: Bool, watch: [String], pause: TimeInterval? = nil,
    minSilence: TimeInterval? = nil
) async throws {
    print("\n=== Pipeline \(id.rawValue) on \(set.name) (\(realtime ? "real-time" : "fast")) ===")
    let commit = gitCommit()
    let inputs = try await loadInputs(set, limit: limit, pause: pause)

    let monitor = ResourceMonitor(watch: watch)
    monitor.start()
    let loadStart = ContinuousClock.now
    let pipeline = try makePipeline(id, minSilence: minSilence)
    try await pipeline.prepare()
    let load = seconds(loadStart.duration(to: .now))
    monitor.markRunStart()

    var rows: [UtteranceRow] = []
    for input in inputs {
        guard let span = input.span else {
            print("WARN \(input.item.id): no speech detected, skipped")
            rows.append(UtteranceRow(
                id: input.item.id, duration: 0, skipped: "no speech", confirmLatencies: [], confirmWordLatencies: [], stopToFinal: 0,
                referenceWords: 0, errors: 0, reference: input.item.reference, hypothesis: ""
            ))
            continue
        }
        rows.append(await runUtterance(pipeline, input: input, span: span, realtime: realtime, pause: pause))
    }
    let total = rows.filter { $0.skipped == nil }
        .reduce(WERResult()) { $0 + WERResult(substitutions: $1.errors, referenceWords: $1.referenceWords) }

    let resources = monitor.stop()
    let audioSeconds = inputs.reduce(0) { $0 + Double($1.samples.count) / Double(AudioChunk.sampleRate) }
    let run = RunResult(
        pipeline: id.rawValue, set: set.name, date: Date(), gitCommit: commit,
        limit: limit, setSize: set.items.count, realtime: realtime, releaseTail: releaseTail,
        loadSeconds: load, loadCPUSeconds: resources.loadCPUSeconds, runCPUSeconds: resources.runCPUSeconds,
        peakMemDeltaMB: resources.peakMemDeltaMB,
        externalLoadCPUSeconds: resources.external.loadCPU, externalRunCPUSeconds: resources.external.runCPU,
        externalPeakMB: resources.external.peakFootprintMB,
        watchedProcesses: watch, externalProcesses: resources.external.processes,
        audioSeconds: audioSeconds, modelSize: modelSize(id), rows: rows, pauseInserted: pause,
        minSilence: minSilence
    )
    try ResultsWriter.write(run)
    for process in resources.external.processes { print("  external: \(process)") }
    print(String(format: "Corpus WER %.2f%%, load %.2fs (CPU %.1fs), run CPU %.1fs + ext %.1fs over %.1fs audio, peak mem Δ %.0f MB, ext peak %@ MB",
                 total.rate * 100, load, resources.loadCPUSeconds, resources.runCPUSeconds, resources.external.runCPU,
                 audioSeconds, resources.peakMemDeltaMB, resources.external.peakFootprintMB.map { String(format: "%.0f", $0) } ?? "–"))
}

/// Replays one fixture. A pipeline error is recorded in the row (empty hypothesis, so every
/// reference word counts as a deletion) instead of aborting the whole set.
func runUtterance(
    _ pipeline: any StreamingRecognizer, input: ReplayInput, span: TimeSpan, realtime: Bool, pause: TimeInterval? = nil
) async -> UtteranceRow {
    let duration = Double(input.samples.count) / Double(AudioChunk.sampleRate)
    let start = ContinuousClock.now
    let recorder = EventRecorder(start: start)
    let probe = FeedProbe()
    var failure: String?
    do {
        try await pipeline.run(audio: replayStream(input.samples, start: start, realtime: realtime, probe: probe)) { recorder.record($0) }
    } catch {
        failure = String(describing: error)
    }
    let finished = recorder.elapsed()

    if let failure {
        let wer = WordErrorRate.compute(reference: input.item.reference, hypothesis: "")
        print("ERROR \(input.item.id): \(failure)")
        return UtteranceRow(
            id: input.item.id, duration: duration, speechStart: span.start, speechEnd: span.end,
            confirmLatencies: [], confirmWordLatencies: [], stopToFinal: 0,
            firstPull: probe.firstPull, maxConsumerLag: probe.maxConsumerLag, error: failure,
            referenceWords: wer.referenceWords, errors: wer.errors, reference: input.item.reference, hypothesis: ""
        )
    }

    let latency = LatencyCalculator.compute(
        events: recorder.timedEvents,
        speechOnset: span.start,
        audioDuration: realtime ? duration : 0,
        finishedAt: finished
    )
    let speechEndToFinal = max(0, finished - (realtime ? span.end : 0))
    let text = Transcript.final(from: recorder.events)
    let wer = WordErrorRate.compute(reference: input.item.reference, hypothesis: text)
    print(String(format: "%@  WER %5.1f%%  first %@s  speech-end→final %.2fs  stop→final %.2fs  lag %@s  | %@",
                 input.item.id, wer.rate * 100, fmt(latency.firstWord), speechEndToFinal, latency.stopToFinal,
                 fmt(probe.maxConsumerLag), text))
    return UtteranceRow(
        id: input.item.id, duration: duration, speechStart: span.start, speechEnd: span.end,
        firstWord: latency.firstWord, confirmLatencies: latency.confirmLatencies,
        confirmWordLatencies: confirmWordLatencies(recorder.timedEvents, speechEnd: span.end),
        stopToFinal: latency.stopToFinal, speechEndToFinal: speechEndToFinal,
        firstPull: probe.firstPull, maxConsumerLag: probe.maxConsumerLag,
        referenceWords: wer.referenceWords, errors: wer.errors, reference: input.item.reference, hypothesis: text,
        segments: confirmedSegments(recorder.events), pauseAt: input.pauseAt,
        pauseConfirm: realtime ? input.pauseAt.flatMap { at in
            pause.flatMap { pauseConfirmLatency(recorder.timedEvents, pauseAt: at, pause: $0) }
        } : nil
    )
}

/// Seconds from the start of the inserted pause (where the speaker stopped) to the confirm of the
/// segment that ends there: how long the text before a pause stays gray. nil when the detector did
/// not cut at the pause (that segment then ends later, with the speech after the pause). The
/// segment is the confirm whose detector span starts before the pause and ends latest within it
/// (plus 0.3 s for padding); an earlier segment cut at a natural pause ends before it.
func pauseConfirmLatency(_ events: [TimedEvent], pauseAt: TimeInterval, pause: TimeInterval) -> TimeInterval? {
    let closing = events.compactMap { timed -> (end: TimeInterval, wall: TimeInterval)? in
        guard case .confirmed(_, let span) = timed.event, span.start < pauseAt, span.end <= pauseAt + pause + 0.3
        else { return nil }
        return (span.end, timed.wallClock)
    }
    guard let last = closing.max(by: { $0.end < $1.end }), last.end > pauseAt - 0.5 else { return nil }
    return max(0, last.wall - pauseAt)
}

/// The confirmed (pass-2) texts in audio order, as `Transcript.final` joins them; nil if none.
func confirmedSegments(_ events: [RecognitionEvent]) -> [String]? {
    let texts = events.enumerated()
        .compactMap { offset, event -> (TimeInterval, Int, String)? in
            guard case .confirmed(let text, let span) = event else { return nil }
            return (span.start, offset, text.trimmingCharacters(in: .whitespaces))
        }
        .sorted { ($0.0, $0.1) < ($1.0, $1.1) }
        .map(\.2)
        .filter { !$0.isEmpty }
    return texts.isEmpty ? nil : texts
}

func seconds(_ duration: Duration) -> Double {
    let parts = duration.components
    return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
}
