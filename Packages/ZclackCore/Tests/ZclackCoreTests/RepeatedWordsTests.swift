import Foundation
import Testing
@testable import ZclackCore

@Suite struct RepeatedWordsTests {
    @Test(arguments: [
        ("Please send the the report to Sam.", "Please send the report to Sam."),
        ("Please send the, the report to Sam.", "Please send the report to Sam."),
        ("Please send the. The report to Sam.", "Please send the report to Sam."),
        ("Please send the... the report to Sam.", "Please send the report to Sam."),
        ("The the the report is ready.", "The report is ready."),
        ("I bought apples and and oranges.", "I bought apples and oranges."),
        ("I bought apples and, and oranges.", "I bought apples and oranges."),
        ("Yesterday I I called the bank.", "Yesterday I called the bank."),
        ("I, I think so.", "I think so."),
        ("Well, I’m, I'm not sure.", "Well, I’m not sure."),
        ("We should talk to the to the customer first.", "We should talk to the customer first."),
        ("We should talk to the. To the customer first.", "We should talk to the customer first."),
        ("I want to, I want to go home.", "I want to go home."),
        ("Share it with with the team.", "Share it with the team."),
        ("Then and, and, so to speak, we left.", "Then and, so to speak, we left."),
        ("Then restart the server. Server and check the logs.", "Then restart the server and check the logs."),
        ("Restart the new server server and check.", "Restart the new server and check."),
        ("I finished the report. Report for the board.", "I finished the report for the board."),
        ("The problem is. Is that the build fails.", "The problem is that the build fails."),
        ("Okay.\nSend the the report.\n\nBye.", "Okay.\nSend the report.\n\nBye."),
    ])
    func aWordSaidAgainIsDropped(text: String, expected: String) {
        #expect(RepeatedWords.dropping(in: text) == expected)
        #expect(RepeatedWords.dropping(in: expected) == expected)
        #expect(CleanupPipeline(rules: true).rulesOnly(text, context: CleanupContext()).text == expected)
    }

    @Test(arguments: [
        "He had had enough.", "I know that that is wrong.", "That was a very, very good idea.", "No, no, that is wrong.",
        "What it is is a mistake.", "Log in in the morning.", "It is what it is. Is that okay?",
        "I called Sam. Sam said no.", "I called Sam. Sam and I agreed.", "I like the coffee. Coffee is great.",
        "I fixed the tests. Tests for the API are next.", "We need water. Water and food.",
        "So do we. We should go.", "It was Sam and I. I think.", "Neither do I, I think.",
        "I'd love to. To be honest, no.", "I'd love to, to be honest.", "I don't have to. Have to go.",
        "Is it the? The what?", "Send the \"the\" file.", "Plan A a day later.", "I like The The a lot.",
        "Dial 5 5 6.", "Five. Five six.", "Send the\nthe report.", "Send the the.", "New York York.", "the", "",
    ])
    func aRepeatThatCanBeMeantStays(text: String) {
        #expect(RepeatedWords.dropping(in: text) == text)
    }

    @Test func aWordRepeatedAcrossTwoSegmentsIsDropped() {
        #expect(RepeatedWords.droppingAtSeam(left: "Okay. Send the.", right: "The report to Sam.\nThanks.")! == ("Okay. Send the", "report to Sam.\nThanks."))
        #expect(RepeatedWords.droppingAtSeam(left: "Restart the server.", right: "Server and check.")! == ("Restart the server", "and check."))
        #expect(RepeatedWords.droppingAtSeam(left: "We talk to the ", right: "to the customer.")! == ("We talk to the", "customer."))
        #expect(RepeatedWords.droppingAtSeam(left: "The", right: "the report.")! == ("The", "report."))
        #expect(RepeatedWords.droppingAtSeam(left: "Yes.\nI want to", right: "I want to go.")! == ("Yes.\nI want to", "go."))
        #expect(RepeatedWords.droppingAtSeam(left: "I called Sam.", right: "Sam said no.") == nil)
        #expect(RepeatedWords.droppingAtSeam(left: "Send the\n", right: "the report.") == nil)
        #expect(RepeatedWords.droppingAtSeam(left: "", right: "the report.") == nil)
        #expect(RepeatedWords.droppingAtSeam(left: "Send the.", right: "") == nil)

        var merger = TranscriptMerger(pass1FinalIsConfirmed: false, joinsSentencesAtSeams: true, dropsRestartsAtSeams: true)
        let parts = ["Please send the.", "The report to Sam and.", "And we leave at noon."]
        for (index, text) in parts.enumerated() {
            let start = Double(index) * 5
            merger.apply(.pass2(ConfirmedSegment(index: index, text: text, coverage: TimeSpan(start: start, end: start + 2))))
        }
        #expect(merger.snapshot.text == "Please send the report to Sam and we leave at noon.")
    }

    /// The seam check stops early when nothing can repeat; it must decide like the full check.
    @Test func theSeamCheckDecidesLikeTheFullCheck() {
        var rng = SplitMix64(seed: 0x5EA_2)
        let words = ["the", "The", "the.", "server", "server.", "Server", "and", "and.", "And", "to", "I", "I,", "want", "my", "É"]
        var drops = 0
        var differences: [String] = []
        for _ in 0..<20_000 {
            func pick() -> [String] { (0..<Int.random(in: 1...8, using: &rng)).map { _ in words.randomElement(using: &rng)! } }
            let left = pick(), right = pick()
            let full = RepeatedWords.repeatLength(in: (left + right).map { Substring($0) }, at: left.count) != nil
            let seam = RepeatedWords.droppingAtSeam(left: left.joined(separator: " "), right: right.joined(separator: " ")) != nil
            if full { drops += 1 }
            if full != seam { differences.append("\(left) | \(right)") }
        }
        #expect(drops > 200)
        #expect(differences.isEmpty, "\(differences.prefix(10).joined(separator: "\n"))")
    }

    /// On random text: only words that are said again go, numbers, negations and names stay, and a
    /// second run changes nothing.
    @Test func randomTextOnlyLosesRepeats() {
        var rng = SplitMix64(seed: 0x2_DEAD)
        var drops = 0
        var failures: [String] = []
        for _ in 0..<4_000 {
            var words = RuleCleanerFuzzTests.randomText(&rng).split(separator: " ", omittingEmptySubsequences: false).map(String.init)
            let at = Int.random(in: 0..<words.count, using: &rng)
            let extra = ["the the", "and. And", "I, I", "to the to the", "the server. Server and", "had had"].randomElement(using: &rng)!
            words.insert(extra, at: at)
            let text = words.joined(separator: " ")
            let result = RepeatedWords.dropping(in: text)
            guard result != text else { continue }
            drops += 1
            func set(_ text: String) -> Set<String> { Set(CleanupGuard.words(text).map(\.normalized)) }
            let verdict = CleanupGuard.verdict(original: text, candidate: result, maxChangeRatio: 1)
            if set(text) != set(result) || verdict != .accepted || RepeatedWords.dropping(in: result) != result {
                failures.append("\(text.debugDescription) -> \(result.debugDescription) \(verdict)")
            }
        }
        #expect(drops > 1_000)
        #expect(failures.isEmpty, "\(failures.prefix(10).joined(separator: "\n"))")
    }

    @Test func longTextIsQuick() {
        let text = String(repeating: "We tested the build and the server. ", count: 300)
        let clock = ContinuousClock()
        #expect(clock.measure { _ = RepeatedWords.dropping(in: text) } < .milliseconds(500))
    }
}
