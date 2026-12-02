import AppleIntelligenceEngine
import Foundation
import ZclackCore

/// `zclack-spike punctuation`: punctuation precision / recall against the dictation references,
/// for pipeline B's text and for the text pass 3 makes of it, cleaned the way the app does it:
/// each pass-2 segment in order (rules, then the model with the earlier cleaned text as
/// context), joined by `TranscriptMerger` (seam rule on, as with the rules on in the app), then
/// one rules pass over the joined text, trimmed, trailing "," / ";" dropped.
/// Prints Markdown (paste it into docs/cleanup/).
func punctuationEval(results: String, useModel: Bool) async throws {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let run = try decoder.decode(RunResult.self, from: Data(contentsOf: Paths.results.appending(path: results)))
    let rows = run.rows.filter { $0.skipped == nil && $0.error == nil }

    var model: (any TextCleaner)?
    if useModel {
        if case .unavailable(let reason) = AppleIntelligenceCleaner.availability { throw SpikeError.aiUnavailable(reason) }
        AppleIntelligenceCleaner.prewarm()
        model = AppleIntelligenceCleaner()
    }
    let pipeline = CleanupPipeline(rules: true, model: model)

    var stages = ["B (pass 2)", "rules"]
    if useModel { stages.append("rules + AI") }
    var totals = [String: PunctuationResult]()
    var errorRows: [(stage: String, id: String, error: PunctuationError)] = []
    var segmentCounts: [Int] = []
    var withoutSegments = 0

    for row in rows {
        let segments = row.segments ?? [row.hypothesis]
        if row.segments == nil { withoutSegments += 1 }
        segmentCounts.append(segments.count)
        let seams = PunctuationScore.referenceSeams(reference: row.reference, segments: segments)

        var rulesTexts: [String] = []
        var finalTexts: [String] = []
        for segment in segments {
            let rulesContext = CleanupContext(previousText: String(rulesTexts.joined(separator: " ").suffix(300)))
            rulesTexts.append(pipeline.rulesOnly(segment, context: rulesContext).text)
            if useModel {
                let context = CleanupContext(previousText: String(finalTexts.joined(separator: " ").suffix(300)))
                let base = pipeline.rulesOnly(segment, context: context).text
                finalTexts.append(await pipeline.refine(base, context: context).text)
            }
        }
        var outputs = [row.hypothesis, insertedText(segments, cleaned: rulesTexts)]
        if useModel { outputs.append(insertedText(segments, cleaned: finalTexts)) }

        for (stage, text) in zip(stages, outputs) {
            let score = PunctuationScore.compute(reference: row.reference, hypothesis: text, referenceSeams: seams)
            totals[stage, default: PunctuationResult()] = totals[stage, default: PunctuationResult()] + score
            errorRows += score.errors.map { (stage, row.id, $0) }
        }
    }

    func pct(_ value: Double) -> String { String(format: "%.0f%%", value * 100) }
    func pr(_ counts: PunctuationCounts?) -> String {
        guard let counts, counts.truePositives + counts.falsePositives + counts.falseNegatives > 0 else { return "–" }
        return "\(pct(counts.precision)) / \(pct(counts.recall))"
    }
    func cell(_ text: String) -> String { text.replacingOccurrences(of: "|", with: "\\|") }

    let seams = totals[stages[0]]?.seams ?? 0
    print("Source: `docs/spike/results/\(results)` (commit \(run.gitCommit ?? "?")), \(rows.count) utterances, "
        + "\(segmentCounts.reduce(0, +)) pass-2 segments, \(seams) seams inside the reference.")
    if withoutSegments > 0 { print("\(withoutSegments) rows have no recorded segments (older run): treated as one segment.") }
    print("\n| Stage | P / R / F1 (all marks) | `.` P / R | `,` P / R | `?` P / R | `!` P / R | Errors (scored) | At seams |")
    print("|---|---|---|---|---|---|---|---|")
    for stage in stages {
        guard let result = totals[stage] else { continue }
        let t = result.total
        let scored = result.errors.filter { $0.kind != .lowercaseStart }
        print("| \(stage) | \(pct(t.precision)) / \(pct(t.recall)) / \(pct(t.f1)) | \(pr(result.counts[.period])) | "
            + "\(pr(result.counts[.comma])) | \(pr(result.counts[.question])) | \(pr(result.counts[.exclamation])) | "
            + "\(scored.count) | \(scored.filter(\.atSeam).count) |")
    }

    print("\n| Error type | " + stages.joined(separator: " | ") + " |")
    print("|---|" + stages.map { _ in "---|" }.joined())
    for kind in PunctuationError.Kind.allCases {
        let cells = stages.map { stage -> String in
            let errors = totals[stage]?.errors.filter { $0.kind == kind } ?? []
            let atSeams = errors.filter(\.atSeam).count
            return atSeams > 0 ? "\(errors.count) (\(atSeams) at seams)" : "\(errors.count)"
        }
        print("| \(kind.rawValue) | " + cells.joined(separator: " | ") + " |")
    }

    print("\n| Stage | id | Type | Reference | Hypothesis | Seam |")
    print("|---|---|---|---|---|---|")
    for (stage, id, error) in errorRows {
        print("| \(stage) | \(id) | \(error.kind.rawValue) | \(cell(error.referenceExcerpt)) | "
            + "\(cell(error.hypothesisExcerpt)) | \(error.atSeam ? "yes" : "") |")
    }
}

/// What the app inserts for these segments and their cleaned texts (`DictationSession`, rules
/// on). The segments get coverages 1 s apart: the seam overlap check never applies, as with real
/// padded cuts at a pause.
private func insertedText(_ segments: [String], cleaned: [String]) -> String {
    var merger = TranscriptMerger(pass1FinalIsConfirmed: false, joinsSentencesAtSeams: true)
    for (index, (segment, text)) in zip(segments, cleaned).enumerated() {
        let start = Double(index) * 2
        merger.apply(.pass2(ConfirmedSegment(index: index, text: segment, coverage: TimeSpan(start: start, end: start + 1))))
        merger.applyCleaned(index: index, text: text)
    }
    merger.finalize()
    var text = RuleCleaner.clean(merger.snapshot.text).trimmingCharacters(in: .whitespacesAndNewlines)
    while let last = text.last, ",; \t".contains(last) { text.removeLast() }
    return text.trimmingCharacters(in: .whitespacesAndNewlines)
}
