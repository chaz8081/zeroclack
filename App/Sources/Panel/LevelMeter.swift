import SwiftUI

/// Five bars that follow the microphone's level. With Reduce Motion, a still microphone.
/// Decoration only: hidden from VoiceOver, which has the panel's text.
struct LevelMeter: View {
    /// Read about 20 times a second while visible, so no other view is redrawn for it.
    let level: @MainActor () -> Float
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Kept between frames. Not observable, so changing it redraws nothing.
    @State private var envelope = Box()

    private final class Box {
        var envelope = LevelEnvelope()
    }

    var body: some View {
        Group {
            if reduceMotion {
                Image(systemName: "mic.fill").foregroundStyle(.tint)
            } else {
                TimelineView(.animation(minimumInterval: 1 / 20)) { context in
                    let time = context.date.timeIntervalSinceReferenceDate
                    let level = envelope.envelope.follow(level(), at: time)
                    HStack(spacing: 2) {
                        ForEach(0..<Self.weights.count, id: \.self) { bar in
                            Capsule().fill(.tint)
                                .frame(width: 3, height: Self.height(bar: bar, level: level, time: time))
                        }
                    }
                }
            }
        }
        .frame(width: 24, height: Self.maxHeight)
        .accessibilityHidden(true)
    }

    static let minHeight: CGFloat = 4
    static let maxHeight: CGFloat = 18
    /// The middle bar moves most.
    static let weights: [CGFloat] = [0.45, 0.75, 1, 0.7, 0.4]

    /// Flat in silence; otherwise the level, with a slight ripple so a held note still moves.
    static func height(bar: Int, level: Float, time: TimeInterval) -> CGFloat {
        let ripple = 0.85 + 0.15 * sin(time * 9 + Double(bar) * 1.7)
        return minHeight + (maxHeight - minHeight) * CGFloat(min(1, max(0, level))) * weights[bar] * CGFloat(ripple)
    }
}

/// Eases the meter between the microphone's readings, which come about 10 times a second:
/// it rises quickly and falls gently.
struct LevelEnvelope {
    /// Seconds in which about two thirds of a change is covered.
    static let rise: TimeInterval = 0.04
    static let fall: TimeInterval = 0.25

    private var value: Float = 0
    private var time: TimeInterval?

    /// The level to draw at `now`, given the microphone's latest reading. The first reading is
    /// taken as it is.
    mutating func follow(_ target: Float, at now: TimeInterval) -> Float {
        guard let last = time else {
            (value, time) = (target, now)
            return value
        }
        let elapsed = now - last
        guard elapsed > 0 else {
            time = now // a clock set back must not leave the meter waiting for the old time
            return value
        }
        let tau = target > value ? Self.rise : Self.fall
        value += (target - value) * Float(1 - exp(-elapsed / tau))
        time = now
        return value
    }
}
