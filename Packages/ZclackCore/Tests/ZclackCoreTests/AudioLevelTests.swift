import Foundation
import Testing
@testable import ZclackCore

@Suite struct AudioLevelTests {
    private func tone(_ amplitude: Float) -> [Float] {
        (0..<1600).map { amplitude * sin(Float($0) * 2 * .pi * 440 / 16_000) }
    }

    @Test func silenceAndNothingAreZero() {
        #expect(AudioLevel.normalized([]) == 0)
        #expect(AudioLevel.normalized(Array(repeating: 0, count: 1600)) == 0)
    }

    @Test func aFullScaleToneIsOne() {
        #expect(AudioLevel.normalized(tone(1)) == 1)
    }

    @Test func louderIsHigherAndRoomNoiseIsZero() {
        let quiet = AudioLevel.normalized(tone(0.02))
        let loud = AudioLevel.normalized(tone(0.2))
        #expect(quiet > 0 && quiet < loud && loud < 1)
        #expect(AudioLevel.normalized(tone(0.001)) == 0)
    }
}
