import Testing
@testable import ZclackCore

@Suite struct NumberNormalizerFuzzTests {
    static let vocabulary = RuleCleanerFuzzTests.numbers + [
        "we", "go", "people", "boxes", "Sam", "3", "$5", "5%", "6:45", "p.m.", "two", "three", "since", "by",
        "until", "dollar", "cent", "fifty", "nineteen", "ninety", "thousandth", "twenty-third", "June",
    ]
    static let punctuation = [",", ".", "?", "\n", ";", "("]

    static func randomText(_ rng: inout SplitMix64) -> String {
        var text = ""
        for _ in 0..<Int.random(in: 1...16, using: &rng) {
            let mark = Int.random(in: 0..<5, using: &rng) == 0
            let token = mark ? punctuation.randomElement(using: &rng)! : vocabulary.randomElement(using: &rng)!
            text += (text.isEmpty || (mark && token != "(") ? "" : " ") + token
        }
        return text
    }

    @Test(arguments: [NumberNormalizer.Style.prose, .values])
    func normalizeIsIdempotent(_ style: NumberNormalizer.Style) {
        var rng = SplitMix64(seed: 0x0123_2026)
        var failures: [String] = []
        let total = 6_000
        for _ in 0..<total {
            let text = Self.randomText(&rng)
            let once = NumberNormalizer.normalize(text, style: style)
            let twice = NumberNormalizer.normalize(once, style: style)
            if once != twice, failures.count < 15 {
                failures.append("\(text.debugDescription) -> \(once.debugDescription) -> \(twice.debugDescription)")
            }
        }
        #expect(failures.isEmpty, "\(failures.count)+ of \(total) not idempotent:\n\(failures.joined(separator: "\n"))")
    }
}
