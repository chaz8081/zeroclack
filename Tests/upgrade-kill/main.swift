import Foundation
import SwiftData

// Kills a process that updates a first-schema history with SIGKILL, at each step of the update and
// at random moments, and starts two such processes together (ADR-030). Every run must end with
// every entry, text and recording. `run.sh` builds this with the app's `HistoryEntry.swift` and
// `HistoryUpgrade.swift`, and runs it in a temporary folder.
//
//   upgrade-kill <folder> [random kills] [pairs]

/// The part of the app's store that the two files above use.
enum HistoryStore {
    enum Outcome: String, Sendable { case pasted, copied, kept }
    static let storeFileName = "History.store"
    static func configuration(in folder: URL) -> ModelConfiguration {
        ModelConfiguration(
            "History", schema: Schema(versionedSchema: HistorySchemaV2.self),
            url: folder.appending(path: storeFileName), allowsSave: true, cloudKitDatabase: .none)
    }
}

let count = 40
func text(_ n: Int) -> String { "\(n) " + String(repeating: "the notes from the meeting ", count: 1 + n * 7) }

struct Wrong: Error { let what: String }

/// What the app does on open: update, then read. Throws unless everything is there.
@MainActor
func openAndCheck(_ folder: URL) throws {
    try HistoryUpgrade.run(in: folder, plan: HistoryMigrationPlan.self)
    let container = try ModelContainer(
        for: Schema(versionedSchema: HistorySchemaV2.self), migrationPlan: HistoryMigrationPlan.self,
        configurations: [HistoryStore.configuration(in: folder)])
    let entries = try ModelContext(container).fetch(
        FetchDescriptor<HistoryEntry>(sortBy: [SortDescriptor(\.date)]))
    guard entries.count == count else { throw Wrong(what: "\(entries.count) of \(count) entries") }
    for (n, entry) in entries.enumerated() {
        guard entry.text == text(n), entry.audioFile == "\(n).wav",
              (try? Data(contentsOf: folder.appending(path: "Audio/\(n).wav"))) == Data("\(n)".utf8)
        else { throw Wrong(what: "entry \(n) differs") }
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())

// MARK: The process that is killed, or started in pairs

if arguments.first == "--open" {
    let folder = URL(filePath: arguments[1], directoryHint: .isDirectory)
    do {
        if arguments.count > 2 {
            // Kills itself on reaching the named step.
            try HistoryUpgrade.run(in: folder, plan: HistoryMigrationPlan.self) { step in
                if step.rawValue == arguments[2] { kill(getpid(), SIGKILL) }
            }
        }
        try openAndCheck(folder)
    } catch {
        print("\(error)")
        exit(1)
    }
    exit(0)
}

// MARK: The test

let root = URL(filePath: arguments[0], directoryHint: .isDirectory)
let randomKills = arguments.count > 1 ? Int(arguments[1])! : 60
let pairs = arguments.count > 2 ? Int(arguments[2])! : 150
let manager = FileManager.default
let original = root.appending(path: "original")
let folder = root.appending(path: "History.noindex")

try manager.createDirectory(at: original.appending(path: "Audio"), withIntermediateDirectories: true)
try autoreleasepool {
    let container = try ModelContainer(
        for: Schema(versionedSchema: HistorySchemaV1.self),
        configurations: [ModelConfiguration(
            "History", schema: Schema(versionedSchema: HistorySchemaV1.self),
            url: original.appending(path: HistoryStore.storeFileName), cloudKitDatabase: .none)])
    let context = ModelContext(container)
    for n in 0..<count {
        context.insert(HistorySchemaV1.HistoryEntry(
            id: UUID(), date: Date(timeIntervalSince1970: Double(n)), text: text(n), outcome: "pasted",
            duration: 1, refined: true, aiCleanup: false, audioFile: "\(n).wav"))
        try Data("\(n)".utf8).write(to: original.appending(path: "Audio/\(n).wav"))
    }
    try context.save()
}

@MainActor
func reset() throws {
    if manager.fileExists(atPath: folder.path) { try manager.removeItem(at: folder) }
    try manager.copyItem(at: original, to: folder)
}

@MainActor
func start(_ step: String? = nil) throws -> Process {
    let process = Process()
    process.executableURL = URL(filePath: CommandLine.arguments[0])
    process.arguments = ["--open", folder.path] + (step.map { [$0] } ?? [])
    try process.run()
    return process
}

var failures = 0
/// The next launch, in its own process.
@MainActor
func check(_ what: String) throws {
    let next = try start()
    next.waitUntilExit()
    if next.terminationStatus != 0 || next.terminationReason != .exit {
        failures += 1
        print("FAILED after \(what)")
    }
}

@MainActor
func killed(at step: String) throws -> Bool {
    let process = try start(step)
    process.waitUntilExit()
    return process.terminationReason == .uncaughtSignal
}

// Each step, and then each step again while recovering from it.
var stepKills = 0
let steps = HistoryUpgrade.Step.allCases.map(\.rawValue)
for first in steps {
    try reset()
    guard try killed(at: first) else { failures += 1; print("FAILED: no kill at \(first)"); continue }
    stepKills += 1
    try check("a kill at \(first)")
    for second in steps {
        try reset()
        _ = try killed(at: first)
        guard try killed(at: second) else { continue } // the recovery does not pass this step
        stepKills += 1
        try check("kills at \(first), then \(second)")
    }
}

var landed = 0
for _ in 0..<randomKills {
    try reset()
    let process = try start()
    usleep(UInt32.random(in: 0...60_000))
    kill(process.processIdentifier, SIGKILL)
    process.waitUntilExit()
    if process.terminationReason == .uncaughtSignal { landed += 1 }
    try check("a kill at a random moment")
}

for _ in 0..<pairs {
    try reset()
    let first = try start()
    usleep(UInt32.random(in: 0...20_000))
    let second = try start()
    for process in [first, second] {
        process.waitUntilExit()
        if process.terminationStatus != 0 { failures += 1; print("FAILED: one of a pair") }
    }
    try check("a pair")
}

print("kills at steps: \(stepKills); random kills: \(randomKills), \(landed) before the end; pairs: \(pairs)")
print("failures: \(failures)")
exit(failures == 0 ? 0 : 1)
