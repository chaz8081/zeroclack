@preconcurrency import AVFoundation
import ZclackCore

public enum AudioFileLoader {
    /// Reads any Core Audio–readable file and returns 16 kHz mono Float32 samples.
    public static func loadPipelineSamples(url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length)) else {
            throw AudioIOError.bufferAllocationFailed
        }
        try file.read(into: buffer)
        let converter = try PCMConverter(from: format, to: AudioFormats.pipeline)
        return try converter.convert(buffer, isFinal: true).monoFloatSamples()
    }

    /// Writes 16 kHz mono samples as a 16-bit PCM WAV file.
    public static func writeWAV(samples: [Float], to url: URL) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: Double(AudioChunk.sampleRate),
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        try file.write(from: .make(samples: samples))
    }
}
