import Foundation
import ZclackCore

struct UtteranceRow: Codable {
    var id: String
    /// Seconds of audio fed (fixture truncated to speechEnd + releaseTail).
    var duration: Double
    /// Reference speech span (Silero, no padding), shared by every pipeline.
    var speechStart: Double?
    var speechEnd: Double?
    /// Why the fixture was not run (e.g. "no speech"); such rows are excluded from metrics.
    var skipped: String?
    var firstWord: Double?
    /// Legacy: wall time minus span end per confirm event (engine-specific semantics). Not reported.
    var confirmLatencies: [Double]
    /// One sample per confirmed word; see `confirmWordLatencies(_:speechEnd:)`.
    var confirmWordLatencies: [Double]
    /// End of audio feed to pipeline completion.
    var stopToFinal: Double
    /// Reference speech end to pipeline completion: the push-to-talk "release to text" proxy.
    /// Includes the release tail by construction.
    var speechEndToFinal: Double?
    /// Seconds from feed start to the pipeline's first chunk pull.
    var firstPull: Double?
    /// Max of (pull time - chunk deadline); > notRealtimeLagThreshold means the pipeline fell behind.
    var maxConsumerLag: Double?
    /// The pipeline threw for this utterance; the hypothesis is empty (all deletions).
    var error: String?
    var referenceWords: Int
    var errors: Int
    var reference: String
    var hypothesis: String
    /// Pass-2 segment texts in audio order (pipeline B), so seams between segments can be
    /// measured. nil for other pipelines and for runs recorded before this field existed.
    var segments: [String]? = nil
    /// `run --pause`: where the silence was inserted, and seconds from there to the confirm of the
    /// segment that ends at it (`pauseConfirmLatency`); nil when the detector did not cut there.
    var pauseAt: Double? = nil
    var pauseConfirm: Double? = nil
}

struct RunResult: Codable {
    var pipeline: String
    var set: String
    var date: Date
    /// Short commit hash, "-dirty" if the tree had uncommitted changes.
    var gitCommit: String?
    /// --limit as given, and the number of fixtures in the set.
    var limit: Int?
    var setSize: Int
    var realtime: Bool
    var releaseTail: Double
    /// Pipeline creation + prepare(), in a fresh process.
    var loadSeconds: Double
    /// In-process CPU during load and during the run phase (replay of all fixtures).
    var loadCPUSeconds: Double
    var runCPUSeconds: Double
    /// In-process peak physical footprint minus footprint before the pipeline was created.
    var peakMemDeltaMB: Double
    /// CPU of watched external processes (e.g. localspeechrecognition) during load and run.
    var externalLoadCPUSeconds: Double
    var externalRunCPUSeconds: Double
    /// Sum of per-process peak physical footprints of active watched processes.
    var externalPeakMB: Double?
    var watchedProcesses: [String]
    var externalProcesses: [String]
    var audioSeconds: Double
    var modelSize: ModelSize
    var rows: [UtteranceRow]
    /// Seconds of silence inserted mid-utterance (`run --pause`); nil for unmodified fixtures.
    var pauseInserted: Double? = nil
    /// Silero minimum silence given with `run --min-silence`; nil for the pipeline's default.
    var minSilence: Double? = nil

    /// The limit, if it actually left fixtures out.
    var effectiveLimit: Int? { limit.flatMap { $0 < setSize ? $0 : nil } }
    /// Every fixture of the set, replayed in real time. Only such runs are reported by default.
    var isFull: Bool { realtime && effectiveLimit == nil && pauseInserted == nil && minSilence == nil }

    /// Partial runs get a distinct name so they never overwrite a full run.
    var baseName: String {
        var name = "\(pipeline)__\(set)"
        if let limit = effectiveLimit { name += "__limit\(limit)" }
        if !realtime { name += "__fast" }
        if pauseInserted != nil { name += "__pause" }
        if let minSilence { name += String(format: "__minsil%.2f", minSilence) }
        return name
    }
}

enum ResultsWriter {
    static func write(_ run: RunResult) throws {
        try FileManager.default.createDirectory(at: Paths.results, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(run).write(to: Paths.results.appending(path: "\(run.baseName).json"))

        var csv = "id,skipped,error,duration_s,speech_start_s,speech_end_s,first_word_s,confirm_word_p50_s,stop_to_final_s,speech_end_to_final_s,first_pull_s,max_consumer_lag_s,ref_words,errors,wer,hypothesis\n"
        for row in run.rows {
            let fields: [String] = [
                row.id,
                row.skipped ?? "",
                csvQuoted(row.error ?? ""),
                fmt(row.duration),
                fmt(row.speechStart),
                fmt(row.speechEnd),
                fmt(row.firstWord),
                fmt(Stats.median(row.confirmWordLatencies)),
                fmt(row.stopToFinal),
                fmt(row.speechEndToFinal),
                fmt(row.firstPull),
                fmt(row.maxConsumerLag),
                String(row.referenceWords),
                String(row.errors),
                fmt(row.referenceWords == 0 ? nil : Double(row.errors) / Double(row.referenceWords)),
                csvQuoted(row.hypothesis),
            ]
            csv += fields.joined(separator: ",") + "\n"
        }
        try csv.write(to: Paths.results.appending(path: "\(run.baseName).csv"), atomically: true, encoding: .utf8)
    }
}

private func csvQuoted(_ text: String) -> String {
    "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
}

func fmt(_ value: Double?) -> String {
    value.map { String(format: "%.3f", $0) } ?? ""
}
