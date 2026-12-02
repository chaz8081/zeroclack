import Testing
@testable import ZclackCore

/// SplitMix64: a tiny deterministic PRNG, so the fuzz inputs are the same on every run.
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

@Suite struct RuleCleanerFuzzTests {
    static let words = ["so", "we", "go", "the", "plan", "is", "fine", "okay", "line", "new", "paragraph",
                        "know", "you", "it", "works", "and", "or", "red", "blue", "no", "two",
                        // Restart starters (`seamRestartStarters`) and their capitals, for the seam fuzz.
                        "I", "We", "The", "want", "to", "don't", "It's"]
    static let fillers = ["um", "Um", "uh", "Uh", "hmm", "Hmm", "erm", "you know", "You know"]
    static let commands = ["new line", "New line", "new paragraph", "New paragraph"]
    static let punctuation = [",", ".", "?", "!", ":", ";", "...", "\n"]
    static let others = ["i", "i'm", "3", "5", "3.5", "$5", "Sam", "Priya", "June", "Dr.", "(i)"]
    static let openers = ["so yeah", "So yeah", "so basically", "So basically", "okay so", "Okay so", "ok so",
                          "so um", "So uh", "yeah so", "Alright so", "basically,", "Basically,", "so like,",
                          "Okay, so", "ok, so", "OK so", "So, um,", "so, uh,", "Yeah, so", "alright, so"]

    static let numbers = ["one", "five", "nine", "ten", "twelve", "twenty", "twenty-five", "forty", "hundred",
                          "thousand", "million", "a", "and", "point", "oh", "zero", "percent", "per cent", "dollars",
                          "cents", "PM", "pm", "a.m.", "o'clock", "at", "in", "December", "december", "May", "march",
                          "the", "of", "eighteenth", "first", "twenty first", "six forty five", "5:30", "6pm"]

    static func randomText(_ rng: inout SplitMix64) -> String {
        let count = Int.random(in: 1...14, using: &rng)
        var text = ""
        for _ in 0..<count {
            let token: String
            switch Int.random(in: 0..<13, using: &rng) {
            case 0...2: token = words.randomElement(using: &rng)!
            case 3...4: token = fillers.randomElement(using: &rng)!
            case 5: token = commands.randomElement(using: &rng)!
            case 6...7: token = punctuation.randomElement(using: &rng)!
            case 8: token = openers.randomElement(using: &rng)!
            case 9...10: token = others.randomElement(using: &rng)!
            default: token = numbers.randomElement(using: &rng)!
            }
            // Punctuation is usually attached, sometimes spaced; words always spaced.
            let attach = punctuation.contains(token) && Bool.random(using: &rng)
            text += (text.isEmpty || attach ? "" : " ") + token
        }
        return text
    }

    @Test func cleanIsIdempotentOnRandomText() {
        var rng = SplitMix64(seed: 0x5EED_2026)
        var failures: [String] = []
        let total = 6_000
        for _ in 0..<total {
            let text = Self.randomText(&rng)
            let continuing = Bool.random(using: &rng)
            let once = RuleCleaner.clean(text, continuing: continuing)
            let twice = RuleCleaner.clean(once, continuing: continuing)
            if once != twice, failures.count < 15 {
                failures.append("\(text.debugDescription) -> \(once.debugDescription) -> \(twice.debugDescription)")
            }
        }
        #expect(failures.isEmpty, "\(failures.count)+ of \(total) not idempotent:\n\(failures.joined(separator: "\n"))")
    }
}
