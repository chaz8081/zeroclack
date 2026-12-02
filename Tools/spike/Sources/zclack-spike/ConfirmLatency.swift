import Foundation
import ZclackCore

/// Word-weighted confirmation latency, computed the same way for every pipeline.
///
/// Engines confirm in very different units (A/B: a few large segments; C: many small word runs),
/// and their spans follow engine-specific semantics. Pooling one value per confirm event would
/// weight them unequally, so each confirmed word contributes one sample instead: the n words of a
/// confirmed span are assumed evenly spread over it, and word i's latency is the wall time of the
/// confirm minus its estimated audio end. Spans are clipped to the reference speech end so trailing
/// silence an engine includes in a span cannot shrink the latency. Empty confirms contribute nothing.
func confirmWordLatencies(_ events: [TimedEvent], speechEnd: TimeInterval) -> [TimeInterval] {
    var latencies: [TimeInterval] = []
    for timed in events {
        guard case .confirmed(let text, let span) = timed.event else { continue }
        let n = TextNormalizer.words(text).count
        guard n > 0 else { continue }
        let end = min(span.end, speechEnd)
        let start = min(span.start, end)
        for i in 1...n {
            let wordEnd = start + (end - start) * Double(i) / Double(n)
            latencies.append(max(0, timed.wallClock - wordEnd))
        }
    }
    return latencies
}

/// `zclack-spike confirm-latency FILE...`: one Markdown row per results file (names relative to
/// docs/spike/results): WER, pass-2 segments, pause→confirm (how long text before an inserted
/// pause stays gray; `run --pause` runs only) and speech-end→final.
func confirmLatencyTable(_ files: [String]) throws {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    func pair(_ values: [Double]) -> String {
        guard let p50 = Stats.median(values), let p90 = Stats.percentile(values, 90) else { return "–" }
        return String(format: "%.2f / %.2f", p50, p90)
    }
    print("| Run | Min silence (s) | Pause (s) | WER | Segments | Utterances split | Cut at pause | Pause→confirm p50 / p90 (s) | Confirm (word-weighted) p50 / p90 (s) | Speech-end→final p50 / p90 (s) | Commit |")
    print("|---|---|---|---|---|---|---|---|---|---|---|")
    for file in files {
        let run = try decoder.decode(RunResult.self, from: Data(contentsOf: Paths.results.appending(path: file)))
        let rows = run.rows.filter { $0.skipped == nil }
        let ok = rows.filter { $0.error == nil }
        let wer = rows.reduce(WERResult()) { $0 + WERResult(substitutions: $1.errors, referenceWords: $1.referenceWords) }
        let segments = ok.map { $0.segments?.count ?? 1 }
        let pauseRows = ok.filter { $0.pauseAt != nil }
        let cells: [String] = [
            "`\(file)`",
            run.minSilence.map { String(format: "%.2f", $0) } ?? "default",
            run.pauseInserted.map { String(format: "%.1f", $0) } ?? "–",
            String(format: "%.2f%%", wer.rate * 100),
            String(segments.reduce(0, +)),
            "\(segments.filter { $0 > 1 }.count) of \(ok.count)",
            pauseRows.isEmpty ? "–" : "\(pauseRows.filter { $0.pauseConfirm != nil }.count) of \(pauseRows.count)",
            pair(ok.compactMap(\.pauseConfirm)),
            pair(ok.flatMap(\.confirmWordLatencies)),
            pair(ok.compactMap(\.speechEndToFinal)),
            run.gitCommit ?? "?",
        ]
        print("| " + cells.joined(separator: " | ") + " |")
    }
}
