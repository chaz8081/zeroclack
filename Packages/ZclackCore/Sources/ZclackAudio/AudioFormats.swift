@preconcurrency import AVFoundation
import Foundation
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

public enum AudioIOError: Error, Equatable, LocalizedError {
    case converterUnavailable
    case conversionFailed(String)
    case bufferAllocationFailed
    case alreadyRunning
    /// No input device (microphone) is available.
    case noInputDevice

    /// Only for what the user can act on; the rest is described by whoever reports it.
    public var errorDescription: String? {
        self == .noInputDevice ? "No microphone found. Connect one and try again." : nil
    }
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

    /// Deep copy of frames [start, start+count); works for interleaved and non-interleaved PCM.
    func copyFrames(from start: AVAudioFrameCount, count: AVAudioFrameCount) -> AVAudioPCMBuffer? {
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: max(count, 1)) else { return nil }
        out.frameLength = count
        let bytesPerFrame = Int(format.streamDescription.pointee.mBytesPerFrame)
        let src = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: audioBufferList))
        let dst = UnsafeMutableAudioBufferListPointer(out.mutableAudioBufferList)
        for (s, d) in zip(src, dst) {
            memcpy(d.mData!, s.mData!.advanced(by: Int(start) * bytesPerFrame), Int(count) * bytesPerFrame)
        }
        return out
    }

    static func concatenate(_ parts: [AVAudioPCMBuffer], format: AVAudioFormat) throws -> AVAudioPCMBuffer {
        let total = parts.reduce(0) { $0 + $1.frameLength }
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: max(total, 1)) else {
            throw AudioIOError.bufferAllocationFailed
        }
        let bytesPerFrame = Int(format.streamDescription.pointee.mBytesPerFrame)
        let dst = UnsafeMutableAudioBufferListPointer(out.mutableAudioBufferList)
        var at = 0
        for p in parts {
            let src = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: p.audioBufferList))
            for (s, d) in zip(src, dst) {
                memcpy(d.mData!.advanced(by: at * bytesPerFrame), s.mData!, Int(p.frameLength) * bytesPerFrame)
            }
            at += Int(p.frameLength)
        }
        out.frameLength = total
        return out
    }
}
