import Foundation

/// Runs each pipeline in its own fresh process (this executable with `--pipeline <id>`), so load
/// time, memory and CPU of one pipeline never include another's models, caches or XPC services.
/// Continues after a failed pipeline; returns the ids that failed.
func runIsolated(_ ids: [PipelineID], arguments: [String]) -> [PipelineID] {
    guard let executable = Bundle.main.executableURL else { return ids }
    var failed: [PipelineID] = []
    for id in ids {
        let process = Process()
        process.executableURL = executable
        process.arguments = replacingPipeline(in: arguments, with: id)
        do {
            try process.run()
            process.waitUntilExit()
            if process.terminationStatus != 0 {
                print("Pipeline \(id.rawValue) failed (exit status \(process.terminationStatus)); continuing.")
                failed.append(id)
            }
        } catch {
            print("Pipeline \(id.rawValue) could not start: \(error); continuing.")
            failed.append(id)
        }
    }
    return failed
}

private func replacingPipeline(in arguments: [String], with id: PipelineID) -> [String] {
    var result: [String] = []
    var index = arguments.startIndex
    while index < arguments.endIndex {
        if arguments[index] == "--pipeline" {
            index += 2
            continue
        }
        result.append(arguments[index])
        index += 1
    }
    return result + ["--pipeline", id.rawValue]
}
