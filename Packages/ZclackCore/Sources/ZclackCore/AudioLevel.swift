import Foundation

/// How loud a chunk of audio is, for the panel's meter.
public enum AudioLevel {
    /// Speech sits roughly between these: quieter shows nothing, louder fills the meter.
    static let quietest: Float = -50
    static let loudest: Float = -12

    /// 0 (silence) to 1 (loud), from the chunk's average power in decibels.
    public static func normalized(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        let power = samples.reduce(Float(0)) { $0 + $1 * $1 } / Float(samples.count)
        guard power > 0 else { return 0 }
        let decibels = 10 * log10(power)
        return min(1, max(0, (decibels - quietest) / (loudest - quietest)))
    }
}
