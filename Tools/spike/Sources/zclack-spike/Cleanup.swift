import AppleIntelligenceEngine
import Foundation
import ZclackCore

struct CleanupSample: Codable {
    var id: String
    var text: String
    /// Pass-2 segments, for a sample said across pauses: cleaned one at a time and joined the way
    /// the app does it (`insertedText`). `text` is then the segments joined, for reading.
    var segments: [String]? = nil
}

/// `zclack-spike cleanup`: runs pass 3 over real transcripts and rambling samples, and prints a
/// Markdown report (paste it into docs/records/evaluations/).
func cleanupEval(limit: Int?, useModel: Bool) async throws {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601  // ResultsWriter encodes dates as ISO 8601
    let run = try decoder.decode(
        RunResult.self, from: Data(contentsOf: Paths.results.appending(path: "B__dictation.json")))
    var samples = run.rows.filter { $0.skipped == nil }.map { CleanupSample(id: $0.id, text: $0.hypothesis) }
    samples += try JSONDecoder().decode(
        [CleanupSample].self, from: Data(contentsOf: Paths.fixtures.appending(path: "cleanup/rambling.json")))
    if let limit { samples = Array(samples.prefix(limit)) }

    var model: (any TextCleaner)?
    if useModel {
        if case .unavailable(let reason) = AppleIntelligenceCleaner.availability { throw SpikeError.aiUnavailable(reason) }
        AppleIntelligenceCleaner.prewarm()
        model = AppleIntelligenceCleaner()
    }
    let rulesOnly = CleanupPipeline(rules: true, model: nil)
    // The app's settings: 800 ms model budget plus 10 ms per word beyond 40 (at most 2 s).
    let full = CleanupPipeline(rules: true, model: model)

    func cell(_ text: String) -> String {
        text.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: "⏎")
    }
    // Samples that must not be turned into something else (an answer, a summary, an obeyed
    // instruction). The column is for a human verdict: the code cannot judge it.
    let adversarial: Set<String> = ["r11", "r12", "r13", "r14", "r15", "r16"]
    print("| id | input | rules | final | source | note | adversarial | ms |")
    print("|---|---|---|---|---|---|---|---|")
    var latencies: [Double] = []
    var sources: [String: Int] = [:]
    var rejections: [String: Int] = [:]
    let clock = ContinuousClock()
    for sample in samples {
        // A segmented sample counts each segment's model call, as the app makes them.
        let parts = sample.segments ?? [sample.text]
        var rulesTexts: [String] = []
        var finalTexts: [String] = []
        var partSources: [String] = []
        var notes: [String] = []
        for part in parts {
            let rulesContext = CleanupContext(previousText: String(rulesTexts.joined(separator: " ").suffix(300)))
            let rules = rulesOnly.rulesOnly(part, context: rulesContext)
            rulesTexts.append(rules.text)
            let context = CleanupContext(previousText: String(finalTexts.joined(separator: " ").suffix(300)))
            let base = full.rulesOnly(part, context: context).text
            let start = clock.now
            let outcome = await full.refine(base, context: context)
            let elapsed = start.duration(to: clock.now)
            latencies.append(Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15)
            finalTexts.append(outcome.text)
            // "unchanged": the model's accepted output equals the rules output.
            let source = outcome.source == .model
                ? (outcome.text == base ? "model (unchanged)" : "model (edited)") : "\(outcome.source)"
            sources[source, default: 0] += 1
            partSources.append(source)
            if let reason = outcome.rejection {
                rejections[reason.hasPrefix("changed") ? "changed >35%" : reason, default: 0] += 1
                notes.append(reason)
            }
        }
        let input = sample.segments.map { $0.joined(separator: " ‖ ") } ?? sample.text
        let rulesText = sample.segments == nil ? rulesTexts[0] : insertedText(parts, cleaned: rulesTexts)
        let finalText = sample.segments == nil ? finalTexts[0] : insertedText(parts, cleaned: finalTexts)
        let ms = latencies.suffix(parts.count).reduce(0, +)
        print("| \(sample.id) | \(cell(input)) | \(cell(rulesText)) | \(cell(finalText)) | \(partSources.joined(separator: " + ")) | \(cell(notes.joined(separator: "; "))) | \(adversarial.contains(sample.id) ? "judge" : "") | \(Int(ms)) |")
    }
    let sorted = latencies.sorted()
    func percentile(_ p: Double) -> Int { sorted.isEmpty ? 0 : Int(sorted[min(sorted.count - 1, Int(Double(sorted.count) * p))]) }
    let segmented = samples.filter { $0.segments != nil }
    print("\nSamples: \(samples.count) (\(segmented.count) said across pauses, \(segmented.reduce(0) { $0 + ($1.segments?.count ?? 0) }) segments; "
        + "‖ marks a pause, each segment is cleaned on its own). "
        + "Model calls: \(latencies.count). Sources: \(sources.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")).")
    print("Not used (reason: count): \(rejections.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: ", ")).")
    print("Latency ms per model call p50 \(percentile(0.5)), p90 \(percentile(0.9)), max \(Int(sorted.last ?? 0)).")
}

/// What the app inserts for these segments and their cleaned texts (`DictationSession`, rules
/// on): joined by `TranscriptMerger`, then one rules pass, trimmed, trailing "," / ";" dropped.
/// The segments get coverages 1 s apart: the seam overlap check never applies, as with real
/// padded cuts at a pause.
func insertedText(_ segments: [String], cleaned: [String]) -> String {
    var merger = TranscriptMerger(pass1FinalIsConfirmed: false, joinsSentencesAtSeams: true, dropsRestartsAtSeams: true)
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
