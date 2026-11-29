import Foundation
import ZclackAudio

/// Walks through prompts.json, recording each prompt to <id>.wav. Resumable.
func record(setName: String) async throws {
    guard await MicrophoneSource.requestPermission() else { throw SpikeError.micDenied }
    let directory = Paths.fixtures.appending(path: setName)
    let prompts = try JSONDecoder().decode([Prompt].self, from: Data(contentsOf: directory.appending(path: "prompts.json")))
    var manifest = (try? FixtureSet.load(setName).items) ?? []

    for prompt in prompts where !manifest.contains(where: { $0.id == prompt.id }) {
        let hint = prompt.condition == "noise" ? "  (play music or run a fan in the background)" : ""
        print("\n[\(prompt.id)]\(hint) Read this aloud naturally:\n\n  \(prompt.text)\n")
        print("Press Enter to start recording, or type q then Enter to quit.")
        if readLine() == "q" { break }

        let mic = MicrophoneSource()
        let stream = try mic.start()
        let collector = Task.detached { () -> [Float] in
            var all: [Float] = []
            for await chunk in stream { all += chunk.samples }
            return all
        }
        print("● Recording… press Enter to stop.")
        _ = readLine()
        mic.stop()
        let samples = await collector.value

        let file = "\(prompt.id).wav"
        try AudioFileLoader.writeWAV(samples: samples, to: directory.appending(path: file))
        manifest.append(FixtureItem(id: prompt.id, audio: file, reference: prompt.text))
        try writeManifest(manifest, to: directory)
        print(String(format: "Saved %@ (%.1f s)", file, Double(samples.count) / 16_000))
    }
}
