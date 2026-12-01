import AppleIntelligenceEngine
import Foundation
import ZclackCore

struct CleanupSample: Codable {
    var id: String
    var text: String
}

/// `zclack-spike cleanup`: runs pass 3 over real transcripts and rambling samples, and prints a
/// Markdown report (paste it into docs/cleanup/).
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
        let rules = await rulesOnly.clean(sample.text, context: CleanupContext())
        let start = clock.now
        let outcome = await full.clean(sample.text, context: CleanupContext())
        let elapsed = start.duration(to: clock.now)
        let ms = Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
        latencies.append(ms)
        // "unchanged": the model's accepted output equals the rules output.
        let source = outcome.source == .model
            ? (outcome.text == rules.text ? "model (unchanged)" : "model (edited)") : "\(outcome.source)"
        sources[source, default: 0] += 1
        if let reason = outcome.rejection { rejections[reason.hasPrefix("changed") ? "changed >35%" : reason, default: 0] += 1 }
        print("| \(sample.id) | \(cell(sample.text)) | \(cell(rules.text)) | \(cell(outcome.text)) | \(source) | \(cell(outcome.rejection ?? "")) | \(adversarial.contains(sample.id) ? "judge" : "") | \(Int(ms)) |")
    }
    let sorted = latencies.sorted()
    func percentile(_ p: Double) -> Int { sorted.isEmpty ? 0 : Int(sorted[min(sorted.count - 1, Int(Double(sorted.count) * p))]) }
    print("\nSamples: \(samples.count). Sources: \(sources.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")).")
    print("Not used (reason: count): \(rejections.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: ", ")).")
    print("Latency ms p50 \(percentile(0.5)), p90 \(percentile(0.9)), max \(Int(sorted.last ?? 0)).")
}
