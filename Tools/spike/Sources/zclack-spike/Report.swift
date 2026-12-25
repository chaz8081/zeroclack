import Foundation
import ZclackCore

/// Regenerates the results table in docs/spike/report.md. By default only full real-time runs
/// are tabulated; `includePartial` adds limited and fast runs, marked as such.
func generateReport(includePartial: Bool) throws {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let files = try FileManager.default.contentsOfDirectory(at: Paths.results, includingPropertiesForKeys: nil)
        // `voices` keeps its texts here too; they are not runs.
        .filter { $0.pathExtension == "json" && !$0.lastPathComponent.hasPrefix("voices__") }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    let runs = files.compactMap { file -> RunResult? in
        do {
            return try decoder.decode(RunResult.self, from: Data(contentsOf: file))
        } catch {
            print("WARN skipping \(file.lastPathComponent): not a current results file (\(error))")
            return nil
        }
    }.filter { includePartial || $0.isFull }

    var table = """
    | Pipeline | Set | Items | Errors | No-text | WER | First word p50 / p90 (s) | Confirm (word-weighted) p50 / p90 (s) | Speech-end→final p50 / p90 (s) | Stop→final p50 / p90 (s) | Run CPU s / audio s | Peak mem Δ (MB) | Ext. peak (MB) | Load (fresh process) (s) | Model size (MB) | Commit |
    |---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|

    """
    var notRealtime = false
    var skipped = 0
    for run in runs {
        let rows = run.rows.filter { $0.skipped == nil }
        skipped += run.rows.count - rows.count
        // Errored utterances count toward WER (all deletions) but have no latency.
        let ok = rows.filter { $0.error == nil }
        let noText = ok.filter { $0.hypothesis.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
        let wer = rows.reduce(WERResult()) { $0 + WERResult(substitutions: $1.errors, referenceWords: $1.referenceWords) }
        let lagging = run.realtime && rows.contains { ($0.maxConsumerLag ?? 0) > notRealtimeLagThreshold }
        if lagging { notRealtime = true }

        var label = run.pipeline
        if let limit = run.effectiveLimit { label += " (limit \(limit))" }
        if !run.realtime { label += " (fast)" }
        if let pause = run.pauseInserted { label += String(format: " (%.1f s pause inserted)", pause) }
        if lagging { label += " (not real-time)" }

        let cells: [String] = [
            label,
            run.set,
            String(rows.count),
            String(rows.count - ok.count),
            String(noText),
            String(format: "%.2f%%", wer.rate * 100),
            pair(ok.compactMap(\.firstWord)),
            pair(ok.flatMap(\.confirmWordLatencies)),
            pair(ok.compactMap(\.speechEndToFinal)),
            pair(ok.map(\.stopToFinal)),
            String(format: "%.2f", run.audioSeconds > 0 ? (run.runCPUSeconds + run.externalRunCPUSeconds) / run.audioSeconds : 0),
            String(format: "%.0f", run.peakMemDeltaMB),
            run.externalPeakMB.map { String(format: "%.0f", $0) } ?? "–",
            String(format: "%.2f", run.loadSeconds),
            run.modelSize.label,
            run.gitCommit ?? "?",
        ]
        table += "| " + cells.joined(separator: " | ") + " |\n"
    }
    if runs.isEmpty {
        table += "\nNo \(includePartial ? "" : "full real-time ")runs found in docs/spike/results.\n"
    }
    if notRealtime {
        table += String(format: "\n\"Not real-time\": the pipeline pulled at least one audio chunk more than %.1f s after it was due, so it cannot keep up with live audio.\n", notRealtimeLagThreshold)
    }
    if runs.contains(where: { $0.effectiveLimit != nil }) {
        table += "\nRuns marked \"limit N\" cover only the first N fixtures of the set; do not compare them with full runs.\n"
    }
    if runs.contains(where: { !$0.realtime }) {
        table += "\nRuns marked fast (not real-time) have meaningless latency and lag columns.\n"
    }
    if skipped > 0 {
        table += "\n\(skipped) fixture rows had no detectable speech and were skipped (not counted in any column).\n"
    }

    var report = try String(contentsOf: Paths.report, encoding: .utf8)
    guard let start = report.range(of: "<!-- results:start -->"),
          let end = report.range(of: "<!-- results:end -->", range: start.upperBound..<report.endIndex) else {
        throw CocoaError(.fileReadCorruptFile)
    }
    report.replaceSubrange(start.upperBound..<end.lowerBound, with: "\n" + table + "\n")
    try report.write(to: Paths.report, atomically: true, encoding: .utf8)
    print("Updated \(Paths.report.path) with \(runs.count) runs\(includePartial ? " (including partial)" : "")")
}

private func pair(_ values: [Double]) -> String {
    guard let p50 = Stats.median(values), let p90 = Stats.percentile(values, 90) else { return "–" }
    return String(format: "%.2f / %.2f", p50, p90)
}
