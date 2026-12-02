import Foundation
import Testing
@testable import ZclackCore

struct SeamCase: Sendable, CustomTestStringConvertible {
    let left: String
    let right: String
    /// nil: the seam is left alone.
    let expected: (left: String, right: String)?
    var testDescription: String { "\(left.debugDescription) | \(right.debugDescription)" }
}

@Suite struct SeamJoinTests {
    static let cases: [SeamCase] = [
        // Pass 2 ended the first segment at a pause; the next one continues the sentence.
        SeamCase(left: "The API returns a 404 when the user ID is missing.", right: "But it should return a 400.",
                 expected: ("The API returns a 404 when the user ID is missing,", "but it should return a 400.")),
        SeamCase(left: "Lands on December 18th.", right: "So I can meet you.",
                 expected: ("Lands on December 18th,", "so I can meet you.")),
        SeamCase(left: "The office is closed on Monday.", right: "And the garage reopens.",
                 expected: ("The office is closed on Monday,", "and the garage reopens.")),
        SeamCase(left: "We visited Tallinn last summer.", right: "and Tallinn was my favorite.",
                 expected: ("We visited Tallinn last summer,", "and Tallinn was my favorite.")),
        SeamCase(left: "Take the train.", right: "Or a bus.", expected: ("Take the train,", "or a bus.")),
        SeamCase(left: "We moved it.", right: "Because Priya can't come.",
                 expected: ("We moved it,", "because Priya can't come.")),
        SeamCase(left: "It costs 12%.", right: "And rising.", expected: ("It costs 12%,", "and rising.")),
        // Trailing spaces on the left are kept out of the way.
        SeamCase(left: "It works. ", right: "But slowly.", expected: ("It works,", "but slowly.")),
        // Not a sentence end made by the cut: other marks, abbreviations, an ellipsis.
        SeamCase(left: "Can we go?", right: "And when?", expected: nil),
        SeamCase(left: "Wow!", right: "And then it broke.", expected: nil),
        SeamCase(left: "Meet me at 6 p.m.", right: "And bring the notes.", expected: nil),
        SeamCase(left: "Call Dr.", right: "And ask.", expected: nil),
        SeamCase(left: "I was thinking...", right: "And then it hit me.", expected: nil),
        SeamCase(left: "It works,", right: "and it is fast.", expected: nil),
        SeamCase(left: "It works", right: "And it is fast.", expected: nil),
        // Other first words, or the conjunction not standing alone.
        SeamCase(left: "It works.", right: "Then we ship.", expected: nil),
        SeamCase(left: "It works.", right: "Android is next.", expected: nil),
        SeamCase(left: "It works.", right: "So, we ship.", expected: nil),
        SeamCase(left: "It works.", right: "So.", expected: nil),
        SeamCase(left: "It works.", right: "And", expected: nil),
        SeamCase(left: "It works.", right: "OR is the code for it.", expected: nil),
        SeamCase(left: "It works.", right: "AND gates are next.", expected: nil),
        // Line breaks are user commands: never joined across one.
        SeamCase(left: "It works.\n", right: "And it is fast.", expected: nil),
        SeamCase(left: "It works.", right: "\nAnd it is fast.", expected: nil),
        SeamCase(left: "It works.", right: "And\nit is fast.", expected: nil),
        SeamCase(left: "", right: "And it is fast.", expected: nil),
    ]

    @Test(arguments: cases)
    func joinsOnlyAPauseBreakBeforeAConjunction(_ seam: SeamCase) {
        let joined = RuleCleaner.joinedAtSeam(left: seam.left, right: seam.right)
        #expect(joined?.left == seam.expected?.left)
        #expect(joined?.right == seam.expected?.right)
    }

    @Test(arguments: cases)
    func isIdempotent(_ seam: SeamCase) {
        guard let once = RuleCleaner.joinedAtSeam(left: seam.left, right: seam.right) else { return }
        #expect(RuleCleaner.joinedAtSeam(left: once.left, right: once.right) == nil)
    }

    /// Random seams: a join changes only the left "." to "," and the case of the right's first
    /// letter, keeps every word, and never applies twice.
    @Test func joinOnRandomSeamsKeepsWordsAndIsIdempotent() {
        var rng = SplitMix64(seed: 0x5EA_2026)
        let firsts = ["And", "and", "But", "So", "Or", "Because", "AND", "Then", "So,", "Sam", "\nAnd", "and."]
        var failures: [String] = []
        var joins = 0
        for _ in 0..<3_000 {
            let left = RuleCleanerFuzzTests.randomText(&rng) + (Bool.random(using: &rng) ? "." : "")
            let right = firsts.randomElement(using: &rng)! + " " + RuleCleanerFuzzTests.randomText(&rng)
            guard let joined = RuleCleaner.joinedAtSeam(left: left, right: right) else { continue }
            joins += 1
            let trimmed = left.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
            let ok = joined.left == String(trimmed.dropLast()) + ","
                && joined.right.lowercased() == right.lowercased()
                && joined.right.dropFirst() == right.dropFirst()
                && RuleCleaner.joinedAtSeam(left: joined.left, right: joined.right) == nil
            if !ok, failures.count < 10 { failures.append("\(left.debugDescription) | \(right.debugDescription)") }
        }
        #expect(joins > 100)
        #expect(failures.isEmpty, "\(failures.joined(separator: "\n"))")
    }
}
