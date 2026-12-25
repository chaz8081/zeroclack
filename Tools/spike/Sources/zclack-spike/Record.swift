import FluidAudioEngine
import Foundation
import ZclackAudio

/// Shortest take accepted, in seconds.
private let minimumTakeSeconds = 0.5

/// Walks through prompts.json, recording each prompt to <id>.wav. Resumable: prompts already in
/// manifest.json are skipped. End of input (Ctrl-D) quits like `q`.
func record(setName: String) async throws {
    let directory = Paths.fixtures.appending(path: setName)
    // Another voice reads the same prompts as the first one.
    let own = directory.appending(path: "prompts.json")
    let shared = Paths.fixtures.appending(path: "dictation/prompts.json")
    let prompts = try JSONDecoder().decode(
        [Prompt].self, from: Data(contentsOf: FileManager.default.fileExists(atPath: own.path) ? own : shared))
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    var manifest = try existingManifest(in: directory)
    let detector = SpeechOnsetDetector(modelRoot: Paths.modelsRoot)
    // Load the VAD model once, up front, so a missing model fails before any recording.
    _ = try await detector.speechSpan([Float](repeating: 0, count: 16_000))
    guard await MicrophoneSource.requestPermission() else { throw SpikeError.micDenied }

    prompts: for prompt in prompts where !manifest.contains(where: { $0.id == prompt.id }) {
        let file = "\(prompt.id).wav"
        let url = directory.appending(path: file)
        if FileManager.default.fileExists(atPath: url.path) {
            print("\nERROR [\(prompt.id)]: \(file) exists but is not in manifest.json. Not overwriting it; skipping this prompt. Move or delete the file to record it again.")
            continue
        }

        while true {
            let hint = prompt.condition == "noise" ? "  (play music or run a fan in the background)" : ""
            print("\n[\(prompt.id)]\(hint) Read this aloud naturally:\n\n  \(prompt.text)\n")
            print("Press Enter to start recording, or type q then Enter to quit.")
            guard let start = readLine(), start.trimmingCharacters(in: .whitespaces).lowercased() != "q" else { break prompts }

            let mic = MicrophoneSource()
            let stream = try mic.start()
            let collector = Task.detached { () -> [Float] in
                var all: [Float] = []
                for await chunk in stream { all += chunk.samples }
                return all
            }
            print("● Recording… press Enter to stop.")
            let stop = readLine()
            mic.stop()
            let samples = await collector.value
            guard stop != nil else {
                print("Input closed; take discarded.")
                break prompts
            }

            let seconds = Double(samples.count) / 16_000
            if mic.droppedBuffers > 0 {
                print("\(mic.droppedBuffers) audio buffer(s) were dropped during the take. Please record it again.")
                continue
            }
            if seconds < minimumTakeSeconds {
                print(String(format: "Take too short (%.1f s). Please record it again.", seconds))
                continue
            }
            guard try await detector.speechSpan(samples) != nil else {
                print("No speech detected in the take. Please record it again.")
                continue
            }

            print(String(format: "Recorded %.1f s. Press Enter to keep it, or type r then Enter to redo.", seconds))
            guard let choice = readLine() else {
                print("Input closed; take discarded.")
                break prompts
            }
            if choice.trimmingCharacters(in: .whitespaces).lowercased() == "r" { continue }

            try AudioFileLoader.writeWAV(samples: samples, to: url)
            manifest.append(FixtureItem(id: prompt.id, audio: file, reference: prompt.text))
            try writeManifest(manifest, to: directory)
            print(String(format: "Saved %@ (%.1f s)", file, seconds))
            break
        }
    }
}
