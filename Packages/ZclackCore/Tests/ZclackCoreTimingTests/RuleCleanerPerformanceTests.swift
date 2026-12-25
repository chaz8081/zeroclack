import Testing
@testable import ZclackCore

/// Regression guard against catastrophic regex backtracking: long runs of fillers in a spot
/// where an enclosing pattern fails used to take exponential time (17 s at 16 fillers).
@Suite struct RuleCleanerPerformanceTests {
    /// Far above the usual time (at most 36 ms on an M4 Max), because GitHub's Macs are slower and
    /// a limit of 50 ms failed there by 0.08 ms. Backtracking takes many times longer than this.
    static let limit = Duration.milliseconds(500)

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

    @Test(arguments: cases)
    func longFillerRunsCleanQuickly(_ input: Case) {
        _ = RuleCleaner.clean("warm up, um, the regexes")
        var cleaned = ""
        let elapsed = fastestRun { cleaned = RuleCleaner.clean(input.text) }
        #expect(elapsed < Self.limit, "took \(elapsed)")
        #expect(!cleaned.contains("um ") && !cleaned.contains("uh,") && !cleaned.contains("hmm"), "\(cleaned)")
    }

    /// A long run of filler openers, removed as one run, and the same run where the text after
    /// it is not a word (so the opener pattern fails after the run at every sentence start).
    @Test(arguments: [30, 200])
    func longOpenerRunsCleanQuickly(_ count: Int) {
        _ = RuleCleaner.clean("So yeah, warm up the regexes.")
        let run = Array(repeating: "so yeah, okay so, basically,", count: count).joined(separator: " ")
        var cleaned = ""
        var elapsed = fastestRun { cleaned = RuleCleaner.clean("Okay. " + run + " fine.") }
        #expect(elapsed < Self.limit, "took \(elapsed)")
        #expect(cleaned == "Okay. Fine.")
        elapsed = fastestRun { _ = RuleCleaner.clean("Okay. " + run + " ... " + run + " .") }
        #expect(elapsed < Self.limit, "took \(elapsed)")
    }

    @Test func mixedTwoThousandWordsCleanQuickly() {
        let sentence = "So, um, I think we should, uh, ship 3 builds by June 5. Hmm? you know, it works, you know. "
            + "New line. Okay, uh, uh, uh, fine; erm, maybe: um um um later. "
        var text = ""
        while text.split(separator: " ").count < 2_000 { text += sentence }
        _ = RuleCleaner.clean(sentence)
        let elapsed = fastestRun { _ = RuleCleaner.clean(text) }
        #expect(elapsed < Self.limit, "took \(elapsed)")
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
        let elapsed = fastestRun { _ = RuleCleaner.clean(text) }
        #expect(elapsed < Self.limit, "took \(elapsed)")
    }
}
