@preconcurrency import AVFoundation
import ZclackCore

/// Captures the default input device as 16 kHz mono chunks. Audio stays in memory.
public final class MicrophoneSource: @unchecked Sendable {
    private let engine = AVAudioEngine()
    /// Guards every mutable field below: the tap runs on an audio thread, stop() on another.
    private let lock = NSLock()
    private var continuation: AsyncStream<AudioChunk>.Continuation?
    private var converter: PCMConverter?
    private var inputFormat: AVAudioFormat?
    private var nextStartSample = 0
    private var dropped = 0
    private var running = false

    public init() {}

    /// Buffers the tap failed to convert and therefore dropped.
    public var droppedBuffers: Int { lock.withLock { dropped } }

    public static func requestPermission() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    public func start() throws -> AsyncStream<AudioChunk> {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        let converter = try PCMConverter(from: format, to: AudioFormats.pipeline)
        let (stream, continuation) = AsyncStream<AudioChunk>.makeStream()
        try lock.withLock {
            guard !running else { throw AudioIOError.alreadyRunning }
            running = true
            self.converter = converter
            self.inputFormat = format
            self.continuation = continuation
            self.nextStartSample = 0
            self.dropped = 0
        }

        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            self?.handleTap(buffer)
        }
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            lock.withLock {
                running = false
                self.converter = nil
                self.inputFormat = nil
                self.continuation = nil
            }
            continuation.finish()
            throw error
        }
        return stream
    }

    public func stop() {
        // Remove the tap and stop the engine first so the tap no longer runs concurrently.
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        lock.withLock {
            if let converter, let inputFormat, let continuation,
               let empty = try? AVAudioPCMBuffer.make(samples: [], format: inputFormat),
               let tail = try? converter.convert(empty, isFinal: true) {
                emit(tail, to: continuation)
            }
            continuation?.finish()
            continuation = nil
            converter = nil
            inputFormat = nil
            running = false
        }
    }

    private func handleTap(_ buffer: AVAudioPCMBuffer) {
        lock.withLock {
            guard let converter, let continuation else { return }
            do {
                emit(try converter.convert(buffer), to: continuation)
            } catch {
                dropped += 1
            }
        }
    }

    /// Caller holds `lock`.
    private func emit(_ converted: AVAudioPCMBuffer, to continuation: AsyncStream<AudioChunk>.Continuation) {
        let samples = converted.monoFloatSamples()
        guard !samples.isEmpty else { return }
        continuation.yield(AudioChunk(samples: samples, startSample: nextStartSample))
        nextStartSample += samples.count
    }
}

extension MicrophoneSource: AudioCapture {}
