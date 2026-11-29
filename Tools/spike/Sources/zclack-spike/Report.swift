import Foundation
import ZclackCore

func generateReport() throws {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let files = try FileManager.default.contentsOfDirectory(at: Paths.results, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "json" }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    let runs = try files.map { try decoder.decode(RunResult.self, from: Data(contentsOf: $0)) }

    var table = """
    | Pipeline | Set | Items | Errors | WER | First word p50 / p90 (s) | Confirm (word-weighted) p50 / p90 (s) | Speech-end→final p50 / p90 (s) | Stop→final p50 / p90 (s) | Run CPU s / audio s | Peak mem Δ (MB) | Ext. peak (MB) | Load (fresh process) (s) | Model size (MB) |
    |---|---|---|---|---|---|---|---|---|---|---|---|---|---|

    """
    var notRealtime = false
    for run in runs {
        let rows = run.rows.filter { $0.skipped == nil }
        // Errored utterances count toward WER (all deletions) but have no latency.
        let ok = rows.filter { $0.error == nil }
        let wer = rows.reduce(WERResult()) { $0 + WERResult(substitutions: $1.errors, referenceWords: $1.referenceWords) }
        let first = ok.compactMap(\.firstWord)
        let confirms = ok.flatMap(\.confirmWordLatencies)
        let speechEnds = ok.compactMap(\.speechEndToFinal)
        let stops = ok.map(\.stopToFinal)
        let lagging = rows.contains { ($0.maxConsumerLag ?? 0) > notRealtimeLagThreshold }
        if lagging { notRealtime = true }
        let cells: [String] = [
            run.pipeline + (lagging ? " (not real-time)" : ""),
            run.set,
            String(rows.count),
            String(rows.count - ok.count),
            String(format: "%.2f%%", wer.rate * 100),
            pair(first),
            pair(confirms),
            pair(speechEnds),
            pair(stops),
            String(format: "%.2f", run.audioSeconds > 0 ? (run.runCPUSeconds + run.externalRunCPUSeconds) / run.audioSeconds : 0),
            String(format: "%.0f", run.peakMemDeltaMB),
            run.externalPeakMB.map { String(format: "%.0f", $0) } ?? "–",
            String(format: "%.2f", run.loadSeconds),
            run.modelSizeMB.map { String(format: "%.0f", $0) } ?? "OS-managed",
        ]
        table += "| " + cells.joined(separator: " | ") + " |\n"
    }
    if notRealtime {
        table += String(format: "\n\"Not real-time\": the pipeline pulled at least one audio chunk more than %.1f s after it was due, so it cannot keep up with live audio.\n", notRealtimeLagThreshold)
    }
    if runs.contains(where: { !$0.realtime }) {
        table += "\nRuns marked fast (not real-time) have meaningless latency columns.\n"
    }

    var report = try String(contentsOf: Paths.report, encoding: .utf8)
    guard let start = report.range(of: "<!-- results:start -->"),
          let end = report.range(of: "<!-- results:end -->") else {
        throw CocoaError(.fileReadCorruptFile)
    }
    report.replaceSubrange(start.upperBound..<end.lowerBound, with: "\n" + table + "\n")
    try report.write(to: Paths.report, atomically: true, encoding: .utf8)
    print("Updated \(Paths.report.path) with \(runs.count) runs")
}

private func pair(_ values: [Double]) -> String {
    guard let p50 = Stats.median(values), let p90 = Stats.percentile(values, 90) else { return "–" }
    return String(format: "%.2f / %.2f", p50, p90)
}
