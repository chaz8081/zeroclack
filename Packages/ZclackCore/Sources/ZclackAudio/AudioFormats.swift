@preconcurrency import AVFoundation
import ZclackCore

public enum AudioFormats {
    /// 16 kHz mono Float32, non-interleaved: the pipeline's canonical format.
    public static let pipeline = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: Double(AudioChunk.sampleRate),
        channels: 1,
        interleaved: false
    )!
}

public enum AudioIOError: Error, Equatable {
    case converterUnavailable
    case conversionFailed(String)
    case bufferAllocationFailed
}

extension AVAudioPCMBuffer {
    public static func make(samples: [Float], format: AVAudioFormat = AudioFormats.pipeline) throws -> AVAudioPCMBuffer {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(max(samples.count, 1))) else {
            throw AudioIOError.bufferAllocationFailed
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        if let destination = buffer.floatChannelData?[0] {
            samples.withUnsafeBufferPointer { source in
                if let base = source.baseAddress { destination.update(from: base, count: samples.count) }
            }
        }
        return buffer
    }

    /// First channel as Float samples (pipeline buffers are mono).
    public func monoFloatSamples() -> [Float] {
        guard let data = floatChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: data[0], count: Int(frameLength)))
    }
}
