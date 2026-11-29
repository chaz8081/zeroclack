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

func runSet(_ id: PipelineID, set: FixtureSet, limit: Int?, realtime: Bool, watch: [String]) async throws {
    print("\n=== Pipeline \(id.rawValue) on \(set.name) (\(realtime ? "real-time" : "fast")) ===")

    // Load audio and reference onsets before measuring, so they don't count toward the pipeline.
    let onsetDetector = SpeechOnsetDetector(modelRoot: Paths.modelsRoot)
    var inputs: [(item: FixtureItem, samples: [Float], onset: Double)] = []
    for item in set.items.prefix(limit ?? Int.max) {
        let samples = try AudioFileLoader.loadPipelineSamples(url: set.audioURL(item))
        inputs.append((item, samples, try await onsetDetector.firstOnset(samples)))
    }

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
        let duration = Double(input.samples.count) / Double(AudioChunk.sampleRate)
        let start = ContinuousClock.now
        let recorder = EventRecorder(start: start)
        try await pipeline.run(audio: replayStream(input.samples, start: start, realtime: realtime)) { recorder.record($0) }
        let finished = recorder.elapsed()

        let latency = LatencyCalculator.compute(
            events: recorder.timedEvents,
            speechOnset: input.onset,
            audioDuration: realtime ? duration : 0,
            finishedAt: finished
        )
        let text = Transcript.final(from: recorder.events)
        let wer = WordErrorRate.compute(reference: input.item.reference, hypothesis: text)
        total = total + wer
        rows.append(UtteranceRow(
            id: input.item.id, duration: duration, onset: input.onset,
            firstWord: latency.firstWord, confirmLatencies: latency.confirmLatencies,
            stopToFinal: latency.stopToFinal, referenceWords: wer.referenceWords, errors: wer.errors,
            reference: input.item.reference, hypothesis: text
        ))
        print(String(format: "%@  WER %5.1f%%  first %@s  stop→final %.2fs  | %@",
                     input.item.id, wer.rate * 100, fmt(latency.firstWord), latency.stopToFinal, text))
    }

    let resources = sampler.stop()
    let run = RunResult(
        pipeline: id.rawValue, set: set.name, date: Date(), realtime: realtime,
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
