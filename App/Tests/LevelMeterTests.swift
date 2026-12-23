import Testing
@testable import Zclack

@MainActor
@Suite struct LevelMeterTests {
    @Test func barsAreFlatInSilenceAndStayInBounds() {
        for bar in LevelMeter.weights.indices {
            #expect(LevelMeter.height(bar: bar, level: 0, time: 3) == LevelMeter.minHeight)
            for time in stride(from: 0.0, to: 2, by: 0.05) {
                let height = LevelMeter.height(bar: bar, level: 2, time: time) // above 1 is clamped
                #expect(height > LevelMeter.minHeight && height <= LevelMeter.maxHeight)
            }
        }
    }

    /// The microphone reports a new level about 10 times a second and the meter draws 20 times,
    /// so the meter eases between readings: quickly up, gently down.
    @Test func theMeterRisesFastAndFallsGently() {
        var rising = LevelEnvelope()
        #expect(rising.follow(0, at: 10) == 0)
        let up = rising.follow(1, at: 10.05) // one frame later
        #expect(up > 0.6 && up < 1)

        var falling = LevelEnvelope()
        #expect(falling.follow(1, at: 10) == 1)
        let down = falling.follow(0, at: 10.05)
        #expect(down > 0.7 && down < 1)
        var last = down
        for frame in 2...30 {
            let next = falling.follow(0, at: 10 + Double(frame) * 0.05)
            #expect(next < last)
            last = next
        }
        #expect(last < 0.01) // flat again within 1.5 s
    }

    /// A new meter (the pill became a card) starts at the current level, not at zero. Drawing
    /// twice at one instant changes nothing.
    @Test func theFirstReadingIsTakenAsItIs() {
        var envelope = LevelEnvelope()
        #expect(envelope.follow(0.6, at: 500) == 0.6)
        #expect(envelope.follow(0, at: 500) == 0.6)
    }

    /// The clock can be set back. The meter holds for that frame, then moves on from the new time.
    @Test func aClockThatStepsBackDoesNotFreezeTheMeter() {
        var envelope = LevelEnvelope()
        #expect(envelope.follow(0.6, at: 500) == 0.6)
        #expect(envelope.follow(0, at: 400) == 0.6)
        #expect(envelope.follow(0, at: 400.05) < 0.6)
    }
}
