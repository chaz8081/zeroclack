import Testing
@testable import ZclackCore

/// Dropping repeated words must not get slow on long text.
@Suite struct RepeatedWordsTimingTests {
    @Test func longTextIsQuick() {
        let text = String(repeating: "We tested the build and the server. ", count: 300)
        #expect(fastestRun { _ = RepeatedWords.dropping(in: text) } < .milliseconds(500))
    }
}
