import Foundation

// Kills a process that writes drafts with SIGKILL at random moments and checks the file after each
// kill (ADR-029). Then times one write. `run.sh` builds this with the app's `DraftDisk.swift` and
// `DraftRules.swift`, and runs it in a temporary folder.
//
//   draft-kill <folder> [kills]            the test
//   draft-kill <folder> [kills] in-place   the control: writes over the file, which must fail it

let arguments = Array(CommandLine.arguments.dropFirst())

func words(_ count: Int, seed: Int) -> String {
    let vocabulary = ["the", "report", "meeting", "tomorrow", "we", "should", "send", "it", "before", "lunch"]
    return (0..<count).map { vocabulary[($0 + seed) % vocabulary.count] }.joined(separator: " ")
}

/// Draft number `n`: its length and every word follow from `n`, so a mix of two shows.
func draft(_ n: Int) -> DraftRecord {
    DraftRecord(text: "\(n) " + words(50 + (n * 977) % 20_000, seed: n), date: Date(timeIntervalSince1970: Double(n)))
}

func number(of record: DraftRecord) -> Int? { record.text.split(separator: " ").first.flatMap { Int($0) } }

// MARK: The writer that is killed

if arguments.first == "--write" {
    let folder = URL(filePath: arguments[1], directoryHint: .isDirectory)
    let disk = DraftDisk(folder: folder)
    var n = disk.read().flatMap(number) ?? 0 // takes over the draft of the killed writer before
    while true {
        n += 1
        if arguments.contains("in-place") {
            let data = try JSONEncoder().encode(draft(n))
            let descriptor = open(folder.appending(path: DraftDisk.fileName).path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
            for start in stride(from: 0, to: data.count, by: 4096) {
                _ = data[start..<min(start + 4096, data.count)].withUnsafeBytes {
                    write(descriptor, $0.baseAddress, $0.count)
                }
            }
            close(descriptor)
        } else {
            guard disk.write(draft(n)) else { exit(2) }
        }
        print(n) // acknowledged: this draft is now the file
        fflush(stdout)
    }
}

// MARK: The test

let folder = URL(filePath: arguments[0], directoryHint: .isDirectory).appending(path: "Draft.noindex")
let kills = arguments.count > 1 ? Int(arguments[1])! : 300
let inPlace = arguments.contains("in-place")
let file = folder.appending(path: DraftDisk.fileName)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

var damaged = 0, older = 0, halfWritten = 0, previous = 0, newer = 0, latest = 0
var writerFailures = 0

for _ in 0..<kills {
    let writer = Process()
    writer.executableURL = URL(filePath: CommandLine.arguments[0])
    writer.arguments = ["--write", folder.path] + (inPlace ? ["in-place"] : [])
    let output = Pipe()
    writer.standardOutput = output
    try writer.run()
    // Wait for its first write, then kill it at a random moment.
    var said = output.fileHandleForReading.availableData
    usleep(UInt32.random(in: 0...30_000))
    kill(writer.processIdentifier, SIGKILL)
    said.append(output.fileHandleForReading.readDataToEndOfFile())
    writer.waitUntilExit()
    if writer.terminationReason != .uncaughtSignal { writerFailures += 1 }
    let acknowledged = String(decoding: said, as: UTF8.self).split(separator: "\n").compactMap { Int($0) }.max() ?? latest

    if FileManager.default.fileExists(atPath: folder.appending(path: DraftDisk.temporaryName).path) { halfWritten += 1 }
    guard let data = try? Data(contentsOf: file), let record = try? JSONDecoder().decode(DraftRecord.self, from: data),
          let n = number(of: record), record == draft(n)
    else {
        damaged += 1
        try? FileManager.default.removeItem(at: file)
        continue
    }
    // The last one the writer finished, or the one it was finishing when it died.
    if n == acknowledged { previous += 1 } else if n == acknowledged + 1 { newer += 1 } else { older += 1 }
    latest = n
}

print("kills: \(kills), drafts written: \(latest), writer failures: \(writerFailures)")
print("whole, the last one reported: \(previous); whole, the one after it: \(newer)")
print("damaged, empty or mixed: \(damaged); any other draft: \(older); half-written files left beside: \(halfWritten)")

// The launch after the last kill: the lock is free, the draft is read, the half-written file goes.
let after = DraftDisk(folder: folder)
let recovered = after.read()
let left = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
print("read after the last kill: \(recovered != nil), folder holds: \(left)")

// MARK: What one write costs

if !inPlace {
    let clock = ContinuousClock()
    for (name, count) in [("10 minutes, 1500 words", 1500), ("2 hours, 18000 words", 18_000)] {
        var disk: [Double] = [], main: [Double] = []
        var rules = DraftRules()
        _ = rules.handle(.began(secure: false), at: .zero, date: Date())
        let spoken = words(count, seed: 3)
        for i in 0..<200 {
            let text = spoken + " \(i)"
            var effect = DraftRules.Effect.none
            let decided = clock.measure {
                effect = rules.handle(.heard(text, secure: false), at: .seconds(2 * i + 2), date: Date())
            }
            guard case .write(let record) = effect else { exit(3) }
            let written = clock.measure { _ = after.write(record) }
            main.append(decided / .milliseconds(1))
            disk.append(written / .milliseconds(1))
        }
        disk.sort()
        main.sort()
        print(String(format: "%@: %d bytes, write off the main thread median %.2f ms, worst %.2f ms; rules on the main actor median %.3f ms",
                     name as NSString, spoken.utf8.count, disk[100], disk[199], main[100]))
    }
}

after.wipe()
exit(damaged == 0 && older == 0 && writerFailures == 0 && recovered != nil ? 0 : 1)
