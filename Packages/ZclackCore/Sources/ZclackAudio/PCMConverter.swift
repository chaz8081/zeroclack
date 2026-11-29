@preconcurrency import AVFoundation

/// Wraps AVAudioConverter for streaming use. Not thread-safe: use from one task at a time.
public final class PCMConverter: @unchecked Sendable {
    public let inputFormat: AVAudioFormat
    public let outputFormat: AVAudioFormat
    private let converter: AVAudioConverter?

    public init(from inputFormat: AVAudioFormat, to outputFormat: AVAudioFormat) throws {
        self.inputFormat = inputFormat
        self.outputFormat = outputFormat
        if inputFormat == outputFormat {
            converter = nil
            return
        }
        guard let converter = AVAudioConverter(from: inputFormat, to: outputFormat) else {
            throw AudioIOError.converterUnavailable
        }
        converter.downmix = true
        converter.primeMethod = .none
        self.converter = converter
    }

    /// Converts one buffer. Pass `isFinal: true` on the last buffer to drain resampler state.
    public func convert(_ input: AVAudioPCMBuffer, isFinal: Bool = false) throws -> AVAudioPCMBuffer {
        guard let converter else { return input }
        let ratio = outputFormat.sampleRate / inputFormat.sampleRate
        let chunkCapacity = AVAudioFrameCount((Double(input.frameLength) * ratio).rounded(.up)) + 1024
        var parts: [AVAudioPCMBuffer] = []
        var offset: AVAudioFrameCount = 0
        loop: while true {
            guard let part = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: chunkCapacity) else {
                throw AudioIOError.bufferAllocationFailed
            }
            var error: NSError?
            let status = converter.convert(to: part, error: &error) { requested, inputStatus in
                let remaining = input.frameLength - offset
                guard remaining > 0, let slice = input.copyFrames(from: offset, count: min(requested, remaining)) else {
                    inputStatus.pointee = isFinal ? .endOfStream : .noDataNow
                    return nil
                }
                offset += slice.frameLength
                inputStatus.pointee = .haveData
                return slice
            }
            if part.frameLength > 0 { parts.append(part) }
            switch status {
            case .haveData: continue                       // output full: drain more
            case .inputRanDry, .endOfStream: break loop
            case .error: throw AudioIOError.conversionFailed(error?.localizedDescription ?? "unknown")
            @unknown default: throw AudioIOError.conversionFailed("unknown status")
            }
        }
        if isFinal { converter.reset() }                   // reusable after endOfStream
        return try AVAudioPCMBuffer.concatenate(parts, format: outputFormat)
    }
}
