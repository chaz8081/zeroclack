@preconcurrency import AVFoundation
import ZclackCore

/// Captures the default input device as 16 kHz mono chunks. Audio stays in memory.
public final class MicrophoneSource: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private var continuation: AsyncStream<AudioChunk>.Continuation?

    public init() {}

    public static func requestPermission() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    public func start() throws -> AsyncStream<AudioChunk> {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        let converter = try PCMConverter(from: format, to: AudioFormats.pipeline)
        let (stream, continuation) = AsyncStream<AudioChunk>.makeStream()
        self.continuation = continuation
        let counter = SampleCounter()

        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            guard let converted = try? converter.convert(buffer) else { return }
            let samples = converted.monoFloatSamples()
            guard !samples.isEmpty else { return }
            continuation.yield(AudioChunk(samples: samples, startSample: counter.value))
            counter.value += samples.count
        }
        try engine.start()
        return stream
    }

    public func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        continuation?.finish()
        continuation = nil
    }
}

/// Mutated only on the audio tap thread.
private final class SampleCounter: @unchecked Sendable {
    var value = 0
}
