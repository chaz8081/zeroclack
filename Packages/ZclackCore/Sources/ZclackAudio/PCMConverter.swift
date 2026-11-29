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
        let capacity = AVAudioFrameCount((Double(input.frameLength) * ratio).rounded(.up)) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else {
            throw AudioIOError.bufferAllocationFailed
        }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            if supplied {
                inputStatus.pointee = isFinal ? .endOfStream : .noDataNow
                return nil
            }
            supplied = true
            inputStatus.pointee = .haveData
            return input
        }
        if status == .error {
            throw AudioIOError.conversionFailed(error?.localizedDescription ?? "unknown")
        }
        return output
    }
}
