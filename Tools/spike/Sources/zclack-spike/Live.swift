import Foundation
import ZclackAudio
import ZclackCore

func live(_ id: PipelineID) async throws {
    guard await MicrophoneSource.requestPermission() else { throw SpikeError.micDenied }
    let pipeline = try makePipeline(id)
    try await pipeline.prepare()
    let mic = MicrophoneSource()
    let stream = try mic.start()
    let recorder = EventRecorder()
    print("Listening with pipeline \(id.rawValue). Press Enter to stop.\n")

    let run = Task.detached {
        try await pipeline.run(audio: stream) { event in
            recorder.record(event)
            render(event, at: recorder.elapsed())
        }
    }
    await Task.detached { _ = readLine() }.value
    // Finish the audio stream (never cancel the task) so the final segment is processed.
    let stopped = ContinuousClock.now
    mic.stop()
    try await run.value
    let releaseToFinal = stopped.duration(to: ContinuousClock.now).components
    let seconds = Double(releaseToFinal.seconds) + Double(releaseToFinal.attoseconds) / 1e18
    print("\nFINAL: \(Transcript.final(from: recorder.events))")
    if mic.droppedBuffers > 0 { print("dropped buffers: \(mic.droppedBuffers)") }
    print(String(format: "release→final: %.2fs", seconds))
}

private func render(_ event: RecognitionEvent, at time: TimeInterval) {
    switch event {
    case .hypothesis(let text, _):
        print(String(format: "%6.2fs  \u{1B}[90m~ %@\u{1B}[0m", time, text))
    case .confirmed(let text, let span):
        print(String(format: "%6.2fs  \u{1B}[1m✓ %@\u{1B}[0m  [%.2f–%.2f]", time, text, span.start, span.end))
    }
}
