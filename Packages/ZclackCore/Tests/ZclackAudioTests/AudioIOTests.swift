import AVFoundation
import Foundation
import Testing
@testable import ZclackAudio

private func sine(count: Int, rate: Double) -> [Float] {
    (0..<count).map { Float(sin(2 * Double.pi * 440 * Double($0) / rate)) * 0.5 }
}

private func tempURL(_ ext: String) -> URL {
    FileManager.default.temporaryDirectory.appending(path: "zclack-\(UUID().uuidString).\(ext)")
}

@Test func converts48kTo16k() throws {
    let format48 = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false)!
    let input = try AVAudioPCMBuffer.make(samples: sine(count: 24_000, rate: 48_000), format: format48)
    let output = try PCMConverter(from: format48, to: AudioFormats.pipeline).convert(input, isFinal: true)
    #expect(abs(Int(output.frameLength) - 8_000) <= 160)
}

@Test func wavRoundTripPreservesSamples() throws {
    let url = tempURL("wav")
    defer { try? FileManager.default.removeItem(at: url) }
    let samples = sine(count: 16_000, rate: 16_000)
    try AudioFileLoader.writeWAV(samples: samples, to: url)
    let loaded = try AudioFileLoader.loadPipelineSamples(url: url)
    #expect(loaded.count == 16_000)
    let maxDiff = zip(samples, loaded).map { abs($0 - $1) }.max() ?? 1
    #expect(maxDiff < 1e-3)
}

@Test func stereo44kFileLoadsAsMono16k() throws {
    let url = tempURL("caf")
    defer { try? FileManager.default.removeItem(at: url) }
    let stereo = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 44_100, channels: 2, interleaved: false)!
    let buffer = AVAudioPCMBuffer(pcmFormat: stereo, frameCapacity: 44_100)!
    buffer.frameLength = 44_100
    let tone = sine(count: 44_100, rate: 44_100)
    for channel in 0..<2 {
        tone.withUnsafeBufferPointer { buffer.floatChannelData![channel].update(from: $0.baseAddress!, count: tone.count) }
    }
    do {
        // Scoped so the writer is released (and flushed) before the file is read back.
        let file = try AVAudioFile(forWriting: url, settings: stereo.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        try file.write(from: buffer)
    }
    let loaded = try AudioFileLoader.loadPipelineSamples(url: url)
    #expect(abs(loaded.count - 16_000) <= 320)
}

@Test func streamingMicSizedChunksHaveNoLagOrLazyReads() throws {
    let format48 = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false)!
    let source = sine(count: 480_000, rate: 48_000)
    let converter = try PCMConverter(from: format48, to: AudioFormats.pipeline)
    var total = 0
    for start in stride(from: 0, to: source.count, by: 4_800) {   // real tap size: 100 ms @ 48 kHz
        let buffer = try AVAudioPCMBuffer.make(samples: Array(source[start..<start + 4_800]), format: format48)
        let out = try converter.convert(buffer).monoFloatSamples()
        buffer.floatChannelData![0].update(repeating: 9, count: 4_800)  // simulate engine reusing tap memory
        #expect(out.allSatisfy { abs($0) <= 1 })
        total += out.count
        #expect(abs((start + 4_800) / 3 - total) <= 16)              // no hidden backlog
    }
    #expect(abs(total - 160_000) <= 16)
}

@Test func converterIsReusableAfterFinalCall() throws {
    let format48 = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false)!
    let converter = try PCMConverter(from: format48, to: AudioFormats.pipeline)
    let input = try AVAudioPCMBuffer.make(samples: sine(count: 4_800, rate: 48_000), format: format48)
    _ = try converter.convert(input, isFinal: true)
    let second = try converter.convert(input, isFinal: true)
    #expect(abs(Int(second.frameLength) - 1_600) <= 32)
}
