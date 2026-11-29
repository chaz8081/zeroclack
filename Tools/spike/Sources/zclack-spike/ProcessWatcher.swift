import Foundation

/// CPU time used by other processes whose name contains any of `names` (e.g. Apple's speech daemon).
struct ProcessWatcher {
    let names: [String]
    private var startTimes: [Int32: Double] = [:]

    init(names: [String]) {
        self.names = names
    }

    mutating func begin() {
        startTimes = Self.snapshot(names)
    }

    func end() -> Double {
        Self.snapshot(names).reduce(0) { total, entry in
            total + max(0, entry.value - (startTimes[entry.key] ?? 0))
        }
    }

    static func snapshot(_ names: [String]) -> [Int32: Double] {
        guard !names.isEmpty else { return [:] }
        let process = Process()
        process.executableURL = URL(filePath: "/bin/ps")
        process.arguments = ["-A", "-o", "pid=,time=,comm="]
        let pipe = Pipe()
        process.standardOutput = pipe
        guard (try? process.run()) != nil else { return [:] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        var result: [Int32: Double] = [:]
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard parts.count == 3, let pid = Int32(parts[0]) else { continue }
            let command = parts[2].lowercased()
            guard names.contains(where: { command.contains($0.lowercased()) }) else { continue }
            result[pid] = parseCPUTime(String(parts[1]))
        }
        return result
    }

    /// ps TIME format: [[dd-]hh:]mm:ss.ss
    static func parseCPUTime(_ text: String) -> Double {
        var days = 0.0
        var rest = Substring(text)
        if let dash = rest.firstIndex(of: "-") {
            days = Double(rest[..<dash]) ?? 0
            rest = rest[rest.index(after: dash)...]
        }
        let seconds = rest.split(separator: ":").reversed().enumerated().reduce(0.0) { total, part in
            total + (Double(part.element) ?? 0) * pow(60, Double(part.offset))
        }
        return days * 86_400 + seconds
    }
}
