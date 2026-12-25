import Foundation

/// Background talk for `zclack-spike voices --snr`: several readers at once, mixed into a
/// recording at a set signal-to-noise ratio.
public enum NoiseMix {
    /// No sample of a mix is louder than this (full scale is 1).
    public static let ceiling: Float = 0.99

    public static func rms(_ samples: some Collection<Float>) -> Float {
        guard !samples.isEmpty else { return 0 }
        return Float((samples.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(samples.count)).squareRoot())
    }

    /// `length` samples of all `talkers` speaking at once, each equally loud. Each talker starts
    /// somewhere in their own speech, drawn from `numbers`, and repeats it as often as needed.
    public static func babble(of talkers: [[Float]], length: Int, numbers: inout SeededNumbers) -> [Float] {
        var sum = [Float](repeating: 0, count: length)
        for talker in talkers {
            let level = rms(talker)
            guard level > 0 else { continue }
            let start = Int.random(in: 0..<talker.count, using: &numbers)
            for index in 0..<length {
                sum[index] += talker[(start + index) % talker.count] / level
            }
        }
        return sum
    }

    public struct Mix {
        public var samples: [Float]
        /// What the background was multiplied by to reach the ratio.
        public var noiseGain: Float
        /// Below 1 when speech and background together had to be turned down to stay under
        /// `ceiling`. Both are turned down alike, so the ratio stays.
        public var scale: Float
    }

    /// `speech` with `noise` behind all of it, `snr` dB quieter than the speech. The level of the
    /// speech is taken from `speaking` alone, so silence in a recording does not count.
    public static func mix(_ speech: [Float], noise: [Float], snr: Double, speaking: [Range<Int>]) -> Mix {
        precondition(speech.count == noise.count)
        let spoken = speaking.flatMap { speech[$0.clamped(to: 0..<speech.count)] }
        let noiseLevel = rms(noise)
        let gain = noiseLevel > 0 ? rms(spoken) / noiseLevel / Float(pow10(snr / 20)) : 0
        var samples = zip(speech, noise).map { $0 + gain * $1 }
        let peak = samples.reduce(Float(0)) { max($0, abs($1)) }
        let scale = peak > ceiling ? ceiling / peak : 1
        if scale < 1 { samples = samples.map { $0 * scale } }
        return Mix(samples: samples, noiseGain: gain, scale: scale)
    }

    private static func pow10(_ x: Double) -> Double { Foundation.pow(10, x) }
}
