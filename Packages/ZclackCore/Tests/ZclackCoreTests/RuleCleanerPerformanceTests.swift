import Testing
@testable import ZclackCore

/// Regression guard against catastrophic regex backtracking: long runs of fillers in a spot
/// where an enclosing pattern fails used to take exponential time (17 s at 16 fillers).
@Suite struct RuleCleanerPerformanceTests {
    struct Case: Sendable, CustomTestStringConvertible {
        let prefix: String
        let filler: String
        let count: Int
        let suffix: String
        var text: String { prefix + Array(repeating: filler, count: count).joined(separator: " ") + suffix }
        var testDescription: String { "\(prefix.debugDescription) + \(count)× \(filler.debugDescription)" }
    }

    static let cases: [Case] = [30, 200].flatMap { count in
        [
            Case(prefix: "Okay. ", filler: "um", count: count, suffix: " okay"),
            Case(prefix: "Okay, ", filler: "um", count: count, suffix: " okay"),
            Case(prefix: "Okay. ", filler: "uh,", count: count, suffix: " okay"),
            Case(prefix: "Okay, ", filler: "uh,", count: count, suffix: " okay"),
            Case(prefix: "Okay: ", filler: "hmm", count: count, suffix: " fine."),
        ]
    }

    /// The fastest of 5 runs: other suites run in parallel, so one run can be slowed by load,
    /// while backtracking makes every run slow.
    private static func time(_ work: () -> Void) -> Duration {
        let clock = ContinuousClock()
        return (0..<5).map { _ in clock.measure(work) }.min()!
    }

    @Test(arguments: cases)
    func longFillerRunsCleanQuickly(_ input: Case) {
        _ = RuleCleaner.clean("warm up, um, the regexes")
        var cleaned = ""
        let elapsed = Self.time { cleaned = RuleCleaner.clean(input.text) }
        #expect(elapsed < .milliseconds(50), "took \(elapsed)")
        #expect(!cleaned.contains("um ") && !cleaned.contains("uh,") && !cleaned.contains("hmm"), "\(cleaned)")
    }

    /// A long run of filler openers, removed as one run, and the same run where the text after
    /// it is not a word (so the opener pattern fails after the run at every sentence start).
    @Test(arguments: [30, 200])
    func longOpenerRunsCleanQuickly(_ count: Int) {
        _ = RuleCleaner.clean("So yeah, warm up the regexes.")
        let run = Array(repeating: "so yeah, okay so, basically,", count: count).joined(separator: " ")
        var cleaned = ""
        var elapsed = Self.time { cleaned = RuleCleaner.clean("Okay. " + run + " fine.") }
        #expect(elapsed < .milliseconds(50), "took \(elapsed)")
        #expect(cleaned == "Okay. Fine.")
        elapsed = Self.time { _ = RuleCleaner.clean("Okay. " + run + " ... " + run + " .") }
        #expect(elapsed < .milliseconds(50), "took \(elapsed)")
    }

    @Test func mixedTwoThousandWordsCleanQuickly() {
        let sentence = "So, um, I think we should, uh, ship 3 builds by June 5. Hmm? you know, it works, you know. "
            + "New line. Okay, uh, uh, uh, fine; erm, maybe: um um um later. "
        var text = ""
        while text.split(separator: " ").count < 2_000 { text += sentence }
        _ = RuleCleaner.clean(sentence)
        let elapsed = Self.time { _ = RuleCleaner.clean(text) }
        #expect(elapsed < .milliseconds(100), "took \(elapsed)")
    }

    /// Number words in long runs: back-to-back phrases kept as words, one long digit run,
    /// and repeated times, dates, money and decimals. The scan never steps back.
    @Test(arguments: [
        "twenty five ", "five ", "one hundred and ", "at three thirty ", "six forty five PM on december eighteenth, ",
        "twenty dollars and fifty cents, ", "three point five ", "the eighteenth of ", "a hundred ",
    ])
    func longNumberRunsCleanQuickly(_ unit: String) {
        var text = ""
        while text.split(separator: " ").count < 2_000 { text += unit }
        _ = RuleCleaner.clean(unit)
        let elapsed = Self.time { _ = RuleCleaner.clean(text) }
        #expect(elapsed < .milliseconds(100), "took \(elapsed)")
    }
}
