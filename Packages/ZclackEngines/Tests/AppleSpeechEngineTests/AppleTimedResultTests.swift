import CoreMedia
import Foundation
import Speech
import Testing
import ZclackCore
@testable import AppleSpeechEngine

@Suite struct AppleTimedResultTests {
    private func range(_ start: Double, _ end: Double) -> CMTimeRange {
        CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 1000), end: CMTime(seconds: end, preferredTimescale: 1000))
    }

    @Test func wordsAreTimedFromAttributedRuns() {
        var hello = AttributedString("Hello")
        hello.audioTimeRange = range(0, 0.4)
        var world = AttributedString(" world")
        world.audioTimeRange = range(0.5, 0.9)
        let period = AttributedString(".")

        let result = AppleStreamingRecognizer.pass1Result(text: hello + world + period, range: range(0, 1), isFinal: true)

        #expect(result.text == "Hello world.")
        #expect(result.words.map(\.text) == ["Hello", "world."])
        #expect(result.words[0].span == TimeSpan(start: 0, end: 0.4))
        #expect(result.words[1].span == TimeSpan(start: 0.5, end: 0.9))
        #expect(result.span == TimeSpan(start: 0, end: 1))
        #expect(result.isFinal)
    }

    @Test func invalidRunRangesAreTreatedAsUntimed() {
        var word = AttributedString("ok")
        word.audioTimeRange = .invalid
        let result = AppleStreamingRecognizer.pass1Result(text: word, range: range(2, 3), isFinal: false)
        #expect(result.words == [TimedWord(text: "ok", span: TimeSpan(start: 2, end: 2))])
    }
}
