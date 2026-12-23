import Foundation
import Testing
@testable import ZclackCore

struct RestartCase: Sendable, CustomTestStringConvertible {
    let left: String
    let right: String
    var continuing = false
    var afterQuestion = false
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
        RestartCase(left: "Okay.\nWe need to", right: "We need to go.", expected: "Okay.\n"),
        RestartCase(left: "Can you send the", right: "can you send the slides?", expected: ""),
        RestartCase(left: "Can you send me the", right: "can you send me the slides?", expected: nil), // 5 words
        RestartCase(left: "Hi Sam. I want to...", right: "I want to say thanks.", expected: "Hi Sam."),
        RestartCase(left: "Hi Sam. I want to,", right: "I want to say thanks.", expected: "Hi Sam."),
        RestartCase(left: "Hi Sam. I want to - ", right: "I want to say thanks.", expected: "Hi Sam."),
        RestartCase(left: "The.", right: "The report is ready.", expected: ""),
        RestartCase(left: "Done. We.", right: "We, um, we shipped it.", expected: "Done."),
        RestartCase(left: "At 5 we.", right: "At 5 we meet.", expected: ""),
        RestartCase(left: "It’s.", right: "It's fine.", expected: ""),
        // Several restarts in a row all go, so a second application changes nothing.
        RestartCase(left: "I want to. I want to.", right: "I want to go.", expected: ""),
        // An abbreviation's "." does not start the fragment's sentence.
        RestartCase(left: "Call Dr. Smith at.", right: "Call Dr. Smith at noon.", expected: ""),
        RestartCase(left: "See Dr. Smith and.", right: "Smith and Ana are out.", expected: nil),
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
        RestartCase(left: "Twenty dollars and.", right: "Twenty dollars and fifty cents.", expected: nil),
        RestartCase(left: "It costs 20 to.", right: "It costs 20 to fix it.", expected: ""),
        // A short answer to a question is not a restart, even when the next segment repeats it.
        RestartCase(left: "Do we need tests? We should.", right: "We should also add docs.", expected: nil),
        RestartCase(left: "Can we ship? We can.", right: "We can ship tomorrow.", expected: nil),
        RestartCase(left: "Is it done? It is.", right: "It is done, mostly.", expected: nil),
        RestartCase(left: "We should.", right: "We should also add docs.", afterQuestion: true, expected: nil),
        // The same when a closing quote or bracket, or a line break, stands between them.
        RestartCase(left: "She asked \"can we ship?\" We can.", right: "We can ship tomorrow.", expected: nil),
        RestartCase(left: "\u{201C}Ship?\u{201D}\nWe can.", right: "We can ship tomorrow.", expected: nil),
        RestartCase(left: "Can we ship?\nWe can.", right: "We can ship tomorrow.", expected: nil),
        RestartCase(left: "\nWe can.", right: "We can ship tomorrow.", afterQuestion: true, expected: nil),
        RestartCase(left: "\nWe can.", right: "We can ship tomorrow.", expected: "\n"),
        RestartCase(left: "Can we ship (today?)\n\nWe can.", right: "We can ship tomorrow.", expected: nil),
        // A complete short sentence (its last word can end one) is kept.
        RestartCase(left: "Thank you.", right: "Thank you so much.", expected: nil),
        RestartCase(left: "I agree.", right: "I agree with Sam.", expected: nil),
        RestartCase(left: "It works.", right: "It works on my machine.", expected: nil),
        RestartCase(left: "I love you.", right: "I love you too.", expected: nil),
        RestartCase(left: "I want.", right: "I want to go.", expected: nil),
        // Never drop an opening quote or bracket: its closing one would be left alone.
        RestartCase(left: "\u{201C}We should.", right: "We should go.", expected: nil),
        RestartCase(left: "Done. \"We should.", right: "We should go.", expected: nil),
        RestartCase(left: "(We should.", right: "We should go.", expected: nil),
        RestartCase(left: "Done. [We should.", right: "We should go.", expected: nil),
        // A question or exclamation is complete; so is a fragment the next segment ends too.
        RestartCase(left: "Is it ready?", right: "Is it ready now?", expected: nil),
        RestartCase(left: "Why not!", right: "Why not try it?", expected: nil),
        RestartCase(left: "We should.", right: "We should.", expected: nil),
        RestartCase(left: "We should.", right: "We should. Okay.", expected: nil),
        RestartCase(left: "We should.", right: "We should ...", expected: nil),
        // Words must match exactly, apart from the first word's capital and punctuation.
        RestartCase(left: "I want to.", right: "I wanna say thanks.", expected: nil),
        RestartCase(left: "Pay $5 to.", right: "Pay 5 to them.", expected: nil),
        RestartCase(left: "Call Sam at.", right: "Call sam at noon.", expected: nil),
        RestartCase(left: "Call Sam at.", right: "call Sam at noon.", expected: ""),
        // Line breaks are user commands: never across one.
        RestartCase(left: "I want to.\n", right: "I want to go.", expected: nil),
        RestartCase(left: "I want to.", right: "\nI want to go.", expected: nil),
        RestartCase(left: "I want to.", right: "I want to\ngo.", expected: nil),
        RestartCase(left: "", right: "I want to go.", expected: nil),
        RestartCase(left: "I want to.", right: "", expected: nil),
    ]

    @Test(arguments: cases)
    func dropsOnlyARestartRepeatedAtTheNextSegmentStart(_ seam: RestartCase) {
        #expect(RuleCleaner.droppingRestartAtSeam(
            left: seam.left, right: seam.right, continuing: seam.continuing, afterQuestion: seam.afterQuestion)
            == seam.expected)
    }

    @Test(arguments: cases)
    func isIdempotent(_ seam: RestartCase) {
        guard let once = RuleCleaner.droppingRestartAtSeam(
            left: seam.left, right: seam.right, continuing: seam.continuing, afterQuestion: seam.afterQuestion)
        else { return }
        #expect(RuleCleaner.droppingRestartAtSeam(
            left: once, right: seam.right, continuing: seam.continuing, afterQuestion: seam.afterQuestion) == nil)
    }

    /// The last word of a 2-4-word fragment must be one that cannot end a sentence.
    @Test(arguments: [
        ("to", true), ("the", true), ("a", true), ("of", true), ("should", true), ("can", true), ("don't", true),
        ("can't", true), ("won't", true), ("my", true), ("their", true), ("and", true), ("because", true),
        ("i", true), ("we", true), ("they", true), ("it's", true), ("i'm", true),
        ("you", false), ("it", false), ("that", false), ("her", false), ("me", false), ("think", false),
        ("agree", false), ("works", false), ("want", false), ("is", false), ("5", false),
    ])
    func restartEnders(_ word: String, _ ender: Bool) {
        #expect(RuleCleaner.seamRestartEnders.contains(word) == ender)
    }

    @Test(arguments: [
        ("Ready?", true), ("Ready? ", true), ("Ready?\n\n", true), ("\u{201C}Ready?\u{201D}", true),
        ("(ready?)\n", true), ("Ready.", false), ("Ready? Yes.", false), ("", false), ("\n", false), ("\"", false),
    ])
    func endsWithQuestion(_ text: String, _ ends: Bool) {
        #expect(RuleCleaner.endsWithQuestion(text) == ends)
    }

    @Test func aFullRestartCacheForgetsOnlyTheOldestDecision() {
        let cache = RestartCache(capacity: 3)
        var computed: [Int] = []
        func ask(_ index: Int) -> String? {
            let key = RestartCache.Key(
                leftIndex: index, rightIndex: index + 1, left: "a", right: "b", continuing: false, afterQuestion: false)
            return cache.value(for: key) {
                computed.append(index)
                return index == 1 ? nil : "\(index)"
            }
        }
        for index in [0, 1, 2, 0, 1, 2] { #expect(ask(index) == (index == 1 ? nil : "\(index)")) }
        #expect(computed == [0, 1, 2]) // "no restart" is remembered too
        _ = ask(3) // in place of 0
        for index in [1, 2, 3] { _ = ask(index) }
        #expect(computed == [0, 1, 2, 3])
        _ = ask(0) // in place of 1
        for index in [2, 3, 0] { _ = ask(index) }
        #expect(computed == [0, 1, 2, 3, 0])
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
            // Often end on a word that leaves the sentence unfinished, as a restart does.
            let ender = ["to", "the", "we", "should", "don't", "and", "my"].randomElement(using: &rng)!
            let left = RuleCleanerFuzzTests.randomText(&rng) + (Bool.random(using: &rng) ? " " + ender + "." : "")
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

    @Test(arguments: [
        ("I want to. I want to say thanks.", "I want to say thanks."),
        ("Hi Sam. We should. We should go. Bye.", "Hi Sam. We should go. Bye."),
        ("I want to. I want to. I want to go.", "I want to go."),
        ("Hi Sam. I want to... I want to say thanks.", "Hi Sam. I want to say thanks."),
        // Not restarts.
        ("Can we ship it today? We can. We can ship it after lunch.", "Can we ship it today? We can. We can ship it after lunch."),
        ("The meeting is on Tuesday. No, the meeting is on Wednesday.", "The meeting is on Tuesday. No, the meeting is on Wednesday."),
        ("Yes. Yes, that works.", "Yes. Yes, that works."),
        ("No. No.", "No. No."),
        ("It costs 3.50. Call Dr. Smith.", "It costs 3.50. Call Dr. Smith."),
        ("", ""),
    ])
    func restartsInsideOneSegmentAreDropped(text: String, expected: String) {
        let result = RuleCleaner.droppingRestarts(in: text)
        #expect(result == expected)
        #expect(RuleCleaner.droppingRestarts(in: result) == result)
    }

    @Test func aRestartInsideASegmentRespectsTheTextBeforeIt() {
        #expect(RuleCleaner.droppingRestarts(in: "We can. We can ship it.", afterQuestion: true) == "We can. We can ship it.")
        #expect(RuleCleaner.droppingRestarts(in: "we should. We should go.", continuing: true) == "we should. We should go.")
        let rules = CleanupPipeline(rules: true).rulesOnly("Um, I want to. I want to say thanks.", context: CleanupContext())
        #expect(rules.text == "I want to say thanks.")
    }

    @Test func aLongSegmentWithoutRestartsIsQuick() {
        let text = String(repeating: "We tested the build. ", count: 200)
        let clock = ContinuousClock()
        #expect(clock.measure { _ = RuleCleaner.droppingRestarts(in: text) } < .milliseconds(500))
    }
}
