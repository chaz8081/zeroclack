import Foundation
import ZclackCore

struct UtteranceRow: Codable {
    var id: String
    var duration: Double
    var onset: Double
    var firstWord: Double?
    var confirmLatencies: [Double]
    var stopToFinal: Double
    var referenceWords: Int
    var errors: Int
    var reference: String
    var hypothesis: String
}

struct RunResult: Codable {
    var pipeline: String
    var set: String
    var date: Date
    var realtime: Bool
    var coldLoad: Double
    var peakMemDeltaMB: Double
    var cpuSeconds: Double
    var externalCPUSeconds: Double
    var watchedProcesses: [String]
    var audioSeconds: Double
    var modelSizeMB: Double?
    var rows: [UtteranceRow]

    var baseName: String { "\(pipeline)__\(set)" }
}

enum ResultsWriter {
    static func write(_ run: RunResult) throws {
        try FileManager.default.createDirectory(at: Paths.results, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(run).write(to: Paths.results.appending(path: "\(run.baseName).json"))

        var csv = "id,duration_s,onset_s,first_word_s,confirm_p50_s,stop_to_final_s,ref_words,errors,wer,hypothesis\n"
        for row in run.rows {
            let fields: [String] = [
                row.id,
                fmt(row.duration),
                fmt(row.onset),
                fmt(row.firstWord),
                fmt(Stats.median(row.confirmLatencies)),
                fmt(row.stopToFinal),
                String(row.referenceWords),
                String(row.errors),
                fmt(row.referenceWords == 0 ? nil : Double(row.errors) / Double(row.referenceWords)),
                "\"" + row.hypothesis.replacingOccurrences(of: "\"", with: "\"\"") + "\"",
            ]
            csv += fields.joined(separator: ",") + "\n"
        }
        try csv.write(to: Paths.results.appending(path: "\(run.baseName).csv"), atomically: true, encoding: .utf8)
    }
}

func fmt(_ value: Double?) -> String {
    value.map { String(format: "%.3f", $0) } ?? ""
}
