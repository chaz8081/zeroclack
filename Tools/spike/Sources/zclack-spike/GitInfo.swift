import Foundation

/// Short commit of the repo, with "-dirty" if the working tree has changes outside the spike's
/// own outputs (results and the report, which runs rewrite). nil if git is unavailable.
func gitCommit() -> String? {
    guard let head = git(["rev-parse", "--short", "HEAD"])?.trimmingCharacters(in: .whitespacesAndNewlines),
          !head.isEmpty else { return nil }
    let status = git(["status", "--porcelain", "--", ".",
                      ":(exclude)docs/spike/results", ":(exclude)docs/spike/report.md"]) ?? ""
    return status.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? head : head + "-dirty"
}

private func git(_ arguments: [String]) -> String? {
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/git")
    process.arguments = arguments
    process.currentDirectoryURL = Paths.repoRoot
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    guard (try? process.run()) != nil else { return nil }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return process.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
}
