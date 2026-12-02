import Foundation
import Testing
@testable import ZclackCore

struct RestartCase: Sendable, CustomTestStringConvertible {
    let left: String
    let right: String
    var continuing = false
    /// The left text without the restart; nil: the seam is left alone.
    let expected: String?
    var testDescription: String { "\(left.debugDescription) | \(right.debugDescription)" }
}

@Suite struct SeamRestartTests {
    static let cases: [RestartCase] = [
        // A restart split by a pause: the whole previous segment, or its last sentence.
        RestartCase(left: "I want to.", right: "I want to say thanks.", expected: ""),
        RestartCase(left: "Thanks for the update. We should.", right: "We should move it to Thursday.",
                    expected: "Thanks for the update."),
        RestartCase(left: "I don't.", right: "I don't want to change the API.", expected: ""),
        RestartCase(left: "Okay.\nI think", right: "I think we are done.", expected: "Okay.\n"),
        RestartCase(left: "Can you send me", right: "can you send me the slides?", expected: ""),
        RestartCase(left: "Can you send me the", right: "can you send me the slides?", expected: nil), // 5 words
        RestartCase(left: "Hi Sam. I want to...", right: "I want to say thanks.", expected: "Hi Sam."),
        RestartCase(left: "Hi Sam. I want to,", right: "I want to say thanks.", expected: "Hi Sam."),
        RestartCase(left: "Hi Sam. I want to - ", right: "I want to say thanks.", expected: "Hi Sam."),
        RestartCase(left: "The.", right: "The report is ready.", expected: ""),
        RestartCase(left: "Done. We.", right: "We, um, we shipped it.", expected: "Done."),
        RestartCase(left: "At 5.", right: "At 5 we meet.", expected: ""),
        RestartCase(left: "It’s.", right: "It's fine.", expected: ""),
        // Several restarts in a row all go, so a second application changes nothing.
        RestartCase(left: "I want. I want.", right: "I want to go.", expected: ""),
        // An abbreviation's "." does not start the fragment's sentence.
        RestartCase(left: "Call Dr. Smith.", right: "Call Dr. Smith at noon.", expected: ""),
        RestartCase(left: "See Dr. Smith.", right: "Smith is out today.", expected: nil),
        // Continuing a sentence begun before `left`: its start is not a sentence start.
        RestartCase(left: "the dog.", right: "The dog ran away.", continuing: true, expected: nil),
        RestartCase(left: "the dog. I want to.", right: "I want to go.", continuing: true, expected: "the dog."),
        // Not the whole last sentence: words before it in the sentence are not repeated.
        RestartCase(left: "I saw the dog.", right: "The dog ran away.", expected: nil),
        RestartCase(left: "So I want to.", right: "I want to say thanks.", expected: nil),
        RestartCase(left: "We bought apples, oranges.", right: "Oranges are cheap.", expected: nil),
        // More than four words.
        RestartCase(left: "The meeting is at noon.", right: "The meeting is at noon, right?", expected: nil),
        // A lone answer word is a complete reply, not a restart.
        RestartCase(left: "No.", right: "No, I don't think so.", expected: nil),
        RestartCase(left: "Right.", right: "Right now it fails.", expected: nil),
        RestartCase(left: "Yes.", right: "Yes, that works.", expected: nil),
        RestartCase(left: "Five.", right: "Five people came.", expected: nil),
        // A repeated number word that counts as another number in the next segment stays.
        RestartCase(left: "It costs twenty.", right: "It costs twenty five dollars.", expected: nil),
        RestartCase(left: "It costs 20.", right: "It costs 20 in total.", expected: ""),
        // A question or exclamation is complete; so is a fragment the next segment ends too.
        RestartCase(left: "Is it ready?", right: "Is it ready now?", expected: nil),
        RestartCase(left: "Why not!", right: "Why not try it?", expected: nil),
        RestartCase(left: "We should.", right: "We should.", expected: nil),
        RestartCase(left: "We should.", right: "We should. Okay.", expected: nil),
        RestartCase(left: "We should.", right: "We should ...", expected: nil),
        // Words must match exactly, apart from the first word's capital and punctuation.
        RestartCase(left: "I want to.", right: "I wanna say thanks.", expected: nil),
        RestartCase(left: "Pay $5.", right: "Pay 5 people.", expected: nil),
        RestartCase(left: "Call Sam.", right: "Call sam now.", expected: nil),
        RestartCase(left: "Call Sam.", right: "call Sam now.", expected: ""),
        // Line breaks are user commands: never across one.
        RestartCase(left: "I want to.\n", right: "I want to go.", expected: nil),
        RestartCase(left: "I want to.", right: "\nI want to go.", expected: nil),
        RestartCase(left: "I want to.", right: "I want to\ngo.", expected: nil),
        RestartCase(left: "", right: "I want to go.", expected: nil),
        RestartCase(left: "I want to.", right: "", expected: nil),
    ]

    @Test(arguments: cases)
    func dropsOnlyARestartRepeatedAtTheNextSegmentStart(_ seam: RestartCase) {
        #expect(RuleCleaner.droppingRestartAtSeam(left: seam.left, right: seam.right, continuing: seam.continuing)
            == seam.expected)
    }

    @Test(arguments: cases)
    func isIdempotent(_ seam: RestartCase) {
        guard let once = RuleCleaner.droppingRestartAtSeam(left: seam.left, right: seam.right, continuing: seam.continuing)
        else { return }
        #expect(RuleCleaner.droppingRestartAtSeam(left: once, right: seam.right, continuing: seam.continuing) == nil)
    }

    @Test(arguments: [
        ("It works.", true), ("It works!", true), ("Really?", true), ("Thanks.\n", true), ("", true), ("  ", true),
        ("It works", false), ("It works,", false), ("Call Dr.", false), ("at 6 p.m.", false), ("No.  ", true),
    ])
    func endsSentence(_ text: String, _ ends: Bool) {
        #expect(RuleCleaner.endsSentence(text) == ends)
    }

    /// Random seams: a drop removes only the end of `left` (a whole last sentence of at most four
    /// words, all repeated at the start of `right`), and the guard's number, negation and name
    /// checks accept the joined text without it. Applying it again changes nothing.
    @Test func dropOnRandomSeamsRemovesOnlyRepeatedWordsAndIsIdempotent() {
        var rng = SplitMix64(seed: 0x5EA_7E57)
        var failures: [String] = []
        var drops = 0
        for _ in 0..<4_000 {
            let left = RuleCleanerFuzzTests.randomText(&rng)
            let tail = Array(RuleCleanerFuzzTests.randomText(&rng).split(separator: " ").prefix(Int.random(in: 1...5, using: &rng)))
            // Often repeat the end of `left` at the start of `right`, as a restart would.
            let leftWords = left.split(separator: " ")
            let repeated = leftWords.suffix(Int.random(in: 1...5, using: &rng))
                .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:")) }
            let right = (Bool.random(using: &rng) ? repeated.joined(separator: " ") + " " : "") + tail.joined(separator: " ")
            let continuing = Int.random(in: 0..<4, using: &rng) == 0
            guard let kept = RuleCleaner.droppingRestartAtSeam(left: left, right: right, continuing: continuing) else { continue }
            drops += 1
            let dropped = left.dropFirst(kept.count)
            // Lone marks (" .", " ,,") are the fragment's punctuation, not words.
            let droppedWords = dropped.split(whereSeparator: \.isWhitespace).map { RuleCleaner.seamComparable($0).lowercased() }
                .filter { !$0.isEmpty }
            let rightWords = right.split(whereSeparator: \.isWhitespace).map { RuleCleaner.seamComparable($0).lowercased() }
            let verdict = CleanupGuard.verdict(original: left + " " + right, candidate: kept + " " + right, maxChangeRatio: 1)
            // Each dropped sentence repeats the first words of `right`, so every dropped word is
            // one of them.
            let ok = left.hasPrefix(kept)
                && !dropped.contains("\n")
                && !droppedWords.isEmpty
                && Set(droppedWords).isSubset(of: rightWords.prefix(RuleCleaner.maxSeamRestartWords))
                && verdict == .accepted
                && RuleCleaner.droppingRestartAtSeam(left: kept, right: right, continuing: continuing) == nil
            if !ok, failures.count < 10 {
                failures.append("\(left.debugDescription) | \(right.debugDescription) -> \(kept.debugDescription) \(verdict)")
            }
        }
        #expect(drops > 100, "only \(drops) drops")
        #expect(failures.isEmpty, "\(failures.joined(separator: "\n"))")
    }
}
