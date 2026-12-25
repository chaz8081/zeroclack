import Foundation
import SpikeKit

let usage = """
usage: zclack-spike <command> [options]
  fetch-models [--app-only]          DEV ONLY: download models (network)
                                     --app-only: only the models the app bundles (Parakeet, Silero)
  install-apple-assets               ask macOS to install Apple speech assets (asks first)
  record [--set dictation | --voice voice-02]
                                     guided recording of fixture prompts
                                     --voice: another person reads the same prompts, under a label
  voices [--set NAME]... [--snr DB]... [--chain N] [--tail S] [--seed N]
                                     what the app would paste for each voice, in one table
                                     (default set: dictation). --snr: also with other LibriSpeech
                                     readers talking at once, DB decibels below the speech
  run [--pipeline A|B|C|C-small|all] [--set dictation|librispeech] [--limit N] [--fast] [--watch NAME]... [--pause S]
      [--min-silence S]
                                     more than one pipeline: one fresh process per pipeline
                                     --watch default: localspeechrecognition (exact process name)
                                     --pause: insert S seconds of silence mid-utterance (seam test)
                                     --min-silence: Silero minimum silence for pipeline B (default: the app's)
  pauses [--set NAME] [--pause S]... [--tail S] [--chain N] [--order N] [--no-join] [--only ID]... [--limit N] [--realtime]
      [--rules-only] [--verbose]
                                     what the app would paste with S seconds of pause in the middle
                                     of each recording (default: 0, 0.6, 1, 2 and 4)
                                     --tail: also S seconds of silence after each recording
                                     --chain: N recordings in a row make one dictation
                                     --order: play them in another order (each N is one)
                                     --no-join: pass 2 hears each side of a pause alone (as before ADR-020)
  endings [--set NAME] [--length S]... [--tail S] [--verbose]
                                     dictations that end S seconds after they began (default: 18 to 20.5):
                                     lists those that end with a word nobody said
  confirm-latency FILE...            per run: WER, segments, pause→confirm and speech-end→final (Markdown)
  live [--pipeline B]                live mic transcription in the terminal
  cleanup [--limit N] [--rules-only]       pass-3 cleanup report over dictation transcripts + rambling samples
  punctuation [--results FILE] [--rules-only]
                                     punctuation precision/recall vs the dictation references, for
                                     pipeline B and pass 3 (FILE default: B__dictation.json)
  report [--all]                     regenerate the results table in docs/spike/report.md
                                     (full real-time runs only; --all adds partial runs, marked)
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
    // Asking for help must never start a command, least of all a download.
    switch args.contains("--help") ? nil : args.first {
    case "fetch-models":
        // An unknown option must not fall through to the full download.
        guard args.dropFirst().allSatisfy({ $0 == "--app-only" }) else { print(usage); exit(2) }
        try await fetchModels(appOnly: args.contains("--app-only"))
    case "install-apple-assets": try await installAppleAssets()
    case "record":
        if let voice = option("--voice") {
            guard VoiceSet.isLabel(voice) else { throw SpikeError.notAVoiceLabel(voice) }
            try await record(setName: voice)
        } else {
            try await record(setName: option("--set") ?? "dictation")
        }
    case "voices":
        let sets = options("--set")
        try await voicesEval(
            sets: sets.isEmpty ? ["dictation"] : sets, snrs: options("--snr").compactMap(Double.init),
            chain: max(1, option("--chain").flatMap(Int.init) ?? 1),
            tail: option("--tail").flatMap(Double.init) ?? 0, seed: option("--seed").flatMap(UInt64.init) ?? 1)
    case "run":
        let set = try FixtureSet.load(option("--set") ?? "dictation")
        let ids = try PipelineID.parse(option("--pipeline") ?? "all")
        if ids.count > 1 {
            let failed = runIsolated(ids, arguments: args)
            if !failed.isEmpty {
                FileHandle.standardError.write(Data("failed pipelines: \(failed.map(\.rawValue).joined(separator: ", "))\n".utf8))
                exit(1)
            }
        } else if let id = ids.first {
            let watch = options("--watch")
            try await runSet(id, set: set, limit: option("--limit").flatMap(Int.init),
                             realtime: !args.contains("--fast"), watch: watch.isEmpty ? ["localspeechrecognition"] : watch,
                             pause: option("--pause").flatMap(Double.init),
                             minSilence: option("--min-silence").flatMap(Double.init))
        }
    case "live": try await live(try PipelineID.parse(option("--pipeline") ?? "B")[0])
    case "cleanup": try await cleanupEval(limit: option("--limit").flatMap(Int.init), useModel: !args.contains("--rules-only"))
    case "punctuation":
        try await punctuationEval(results: option("--results") ?? "B__dictation.json", useModel: !args.contains("--rules-only"))
    case "pauses":
        let pauses = options("--pause").compactMap(Double.init)
        try await pausesEval(
            set: option("--set") ?? "dictation", pauses: pauses.isEmpty ? [0, 0.6, 1, 2, 4] : pauses,
            tail: option("--tail").flatMap(Double.init) ?? 0,
            chain: max(1, option("--chain").flatMap(Int.init) ?? 1), order: option("--order").flatMap(Int.init), joins: !args.contains("--no-join"), limit: option("--limit").flatMap(Int.init),
            only: options("--only"), realtime: args.contains("--realtime"), useModel: !args.contains("--rules-only"),
            verbose: args.contains("--verbose"))
    case "endings":
        let lengths = options("--length").compactMap(Double.init)
        try await endingsEval(
            set: option("--set") ?? "dictation", lengths: lengths.isEmpty ? [18, 18.5, 19, 19.5, 20, 20.5] : lengths,
            tail: option("--tail").flatMap(Double.init) ?? 0.4, verbose: args.contains("--verbose"))
    case "confirm-latency": try confirmLatencyTable(Array(args.dropFirst()))
    case "report": try generateReport(includePartial: args.contains("--all"))
    default: print(usage)
    }
} catch {
    FileHandle.standardError.write(Data("error: \(error)\n".utf8))
    exit(1)
}
