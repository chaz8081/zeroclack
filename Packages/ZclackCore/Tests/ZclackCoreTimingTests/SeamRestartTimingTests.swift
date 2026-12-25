import Testing
@testable import ZclackCore

/// Looking for restarts must not get slow on long text.
@Suite struct SeamRestartTimingTests {
    @Test func aLongSegmentWithoutRestartsIsQuick() {
        let text = String(repeating: "We tested the build. ", count: 200)
        #expect(fastestRun { _ = RuleCleaner.droppingRestarts(in: text) } < .milliseconds(500))
    }
}
