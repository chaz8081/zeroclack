import Foundation

let usage = """
usage: zclack-spike <command> [options]
  fetch-models                       DEV ONLY: download models (network)
  install-apple-assets               ask macOS to install Apple speech assets (asks first)
  record [--set dictation]           guided recording of fixture prompts
  run [--pipeline A|B|C|C-small|all] [--set dictation|librispeech] [--limit N] [--fast] [--watch NAME]...
  live [--pipeline B]                live mic transcription in the terminal
  report                             regenerate the results table in docs/spike/report.md
"""

let args = Array(CommandLine.arguments.dropFirst())

func option(_ name: String) -> String? {
    guard let index = args.firstIndex(of: name), index + 1 < args.count else { return nil }
    return args[index + 1]
}

func options(_ name: String) -> [String] {
    args.indices.filter { args[$0] == name && $0 + 1 < args.count }.map { args[$0 + 1] }
}

do {
    switch args.first {
    case "fetch-models": try await fetchModels()
    case "install-apple-assets": try await installAppleAssets()
    case "record": try await record(setName: option("--set") ?? "dictation")
    case "run":
        let set = try FixtureSet.load(option("--set") ?? "dictation")
        for id in try PipelineID.parse(option("--pipeline") ?? "all") {
            try await runSet(id, set: set, limit: option("--limit").flatMap(Int.init),
                             realtime: !args.contains("--fast"), watch: options("--watch"))
        }
    case "report": try generateReport()
    default: print(usage)
    }
} catch {
    FileHandle.standardError.write(Data("error: \(error)\n".utf8))
    exit(1)
}
