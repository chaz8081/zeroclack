import FluidAudioEngine
import Foundation
import ZclackAudio
import ZclackCore

/// Feeds samples in 100 ms chunks, each released when its audio end time is reached.
func replayStream(_ samples: [Float], start: ContinuousClock.Instant, realtime: Bool) -> AsyncStream<AudioChunk> {
    let chunks = AudioChunk.split(samples)
    return AsyncStream { continuation in
        let feeder = Task {
            for chunk in chunks {
                if realtime {
                    try? await Task.sleep(until: start + .seconds(chunk.endTime), clock: .continuous)
                }
                continuation.yield(chunk)
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in feeder.cancel() }
    }
}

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
}

/// Loads fixtures and their reference speech spans before measuring, so neither counts toward the pipeline.
func loadInputs(_ set: FixtureSet, limit: Int?) async throws -> [ReplayInput] {
    let detector = SpeechOnsetDetector(modelRoot: Paths.modelsRoot)
    var inputs: [ReplayInput] = []
    for item in set.items.prefix(limit ?? Int.max) {
        let samples = try AudioFileLoader.loadPipelineSamples(url: set.audioURL(item))
        guard let span = try await detector.speechSpan(samples) else {
            inputs.append(ReplayInput(item: item, samples: [], span: nil))
            continue
        }
        let cut = min(samples.count, Int(((span.end + releaseTail) * Double(AudioChunk.sampleRate)).rounded()))
        inputs.append(ReplayInput(item: item, samples: Array(samples.prefix(cut)), span: span))
    }
    return inputs
}

func runSet(_ id: PipelineID, set: FixtureSet, limit: Int?, realtime: Bool, watch: [String]) async throws {
    print("\n=== Pipeline \(id.rawValue) on \(set.name) (\(realtime ? "real-time" : "fast")) ===")
    let inputs = try await loadInputs(set, limit: limit)

    let pipeline = try makePipeline(id)
    let sampler = ResourceSampler()
    var watcher = ProcessWatcher(names: watch)
    sampler.start()
    watcher.begin()

    let loadStart = ContinuousClock.now
    try await pipeline.prepare()
    let coldLoad = seconds(loadStart.duration(to: .now))

    var rows: [UtteranceRow] = []
    var total = WERResult()
    for input in inputs {
        guard let span = input.span else {
            print("WARN \(input.item.id): no speech detected, skipped")
            rows.append(UtteranceRow(
                id: input.item.id, duration: 0, skipped: "no speech", confirmLatencies: [], stopToFinal: 0,
                referenceWords: 0, errors: 0, reference: input.item.reference, hypothesis: ""
            ))
            continue
        }
        let duration = Double(input.samples.count) / Double(AudioChunk.sampleRate)
        let start = ContinuousClock.now
        let recorder = EventRecorder(start: start)
        try await pipeline.run(audio: replayStream(input.samples, start: start, realtime: realtime)) { recorder.record($0) }
        let finished = recorder.elapsed()

        let latency = LatencyCalculator.compute(
            events: recorder.timedEvents,
            speechOnset: span.start,
            audioDuration: realtime ? duration : 0,
            finishedAt: finished
        )
        let speechEndToFinal = max(0, finished - (realtime ? span.end : 0))
        let text = Transcript.final(from: recorder.events)
        let wer = WordErrorRate.compute(reference: input.item.reference, hypothesis: text)
        total = total + wer
        rows.append(UtteranceRow(
            id: input.item.id, duration: duration, speechStart: span.start, speechEnd: span.end,
            firstWord: latency.firstWord, confirmLatencies: latency.confirmLatencies,
            stopToFinal: latency.stopToFinal, speechEndToFinal: speechEndToFinal, referenceWords: wer.referenceWords, errors: wer.errors,
            reference: input.item.reference, hypothesis: text
        ))
        print(String(format: "%@  WER %5.1f%%  first %@s  speech-end→final %.2fs  stop→final %.2fs  | %@",
                     input.item.id, wer.rate * 100, fmt(latency.firstWord), speechEndToFinal, latency.stopToFinal, text))
    }

    let resources = sampler.stop()
    let run = RunResult(
        pipeline: id.rawValue, set: set.name, date: Date(), realtime: realtime, releaseTail: releaseTail,
        coldLoad: coldLoad, peakMemDeltaMB: resources.peakDeltaMB, cpuSeconds: resources.cpuSeconds,
        externalCPUSeconds: watcher.end(), watchedProcesses: watch,
        audioSeconds: inputs.reduce(0) { $0 + Double($1.samples.count) / Double(AudioChunk.sampleRate) },
        modelSizeMB: modelSizeMB(id), rows: rows
    )
    try ResultsWriter.write(run)
    print(String(format: "Corpus WER %.2f%%, cold load %.2fs, peak mem Δ %.0f MB, CPU %.1fs",
                 total.rate * 100, coldLoad, resources.peakDeltaMB, resources.cpuSeconds))
}

func seconds(_ duration: Duration) -> Double {
    let parts = duration.components
    return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
}
