# Spoken Numbers as Digits Implementation Plan

> **Record, not instructions.** Plan of 2026-12-01, carried out as [ADR-011](../../../DECISIONS.md#adr-011-spoken-numbers-as-digits). For zclack as it is now, read [the architecture](../../architecture.md).

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Pass 3 rules write spoken numbers as digits where a writer would (design:
`docs/records/specs/2026-12-01-spoken-numbers.md`), and `CleanupGuard` compares
numbers by value so "five" and "5" are the same number.

**Architecture:** A new `NumberNormalizer` enum in ZclackCore scans word tokens left to right
with a small hand-written parser (no regex over number phrases, bounded lookahead, never steps
back). `RuleCleaner.pass` calls it with `.prose` after fillers and line breaks. `CleanupGuard`
runs it with `.values` (every number as digits) on both texts before its checks.

**Tech Stack:** Swift 6, Swift Testing, Foundation only. No new dependencies, no network.

**Toolchain:** always `export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` and
`xcrun swift …`. Package tests: `xcrun swift test --package-path Packages/ZclackCore --filter <Suite>`.

---

## File map

| File | Change |
|---|---|
| `Packages/ZclackCore/Sources/ZclackCore/NumberNormalizer.swift` | New: tokens, number words, parser, forms |
| `Packages/ZclackCore/Tests/ZclackCoreTests/NumberNormalizerTests.swift` | New: one parameterized table per form |
| `Packages/ZclackCore/Tests/ZclackCoreTests/NumberNormalizerFuzzTests.swift` | New: idempotence fuzz, both styles |
| `Packages/ZclackCore/Sources/ZclackCore/RuleCleaner.swift` | Call the normalizer in `pass`; doc comment |
| `Packages/ZclackCore/Tests/ZclackCoreTests/RuleCleanerTests.swift` | Integration cases (d09, d02, fillers inside numbers) |
| `Packages/ZclackCore/Tests/ZclackCoreTests/RuleCleanerFuzzTests.swift` | Number vocabulary |
| `Packages/ZclackCore/Tests/ZclackCoreTests/RuleCleanerPerformanceTests.swift` | Long number runs |
| `Packages/ZclackCore/Sources/ZclackCore/CleanupGuard.swift` | Compare `.values` texts; digit ordinal openers |
| `Packages/ZclackCore/Tests/ZclackCoreTests/CleanupGuardTests.swift` | "five" vs "5" accepted, "five" vs "6" rejected, … |
| `DECISIONS.md` | ADR-011; ADR-010 points to it |
| `docs/records/specs/2026-11-29-app-design.md` | §4.3 items 1 and 3 |
| `docs/records/evaluations/2026-12-01-spoken-numbers.md` | New: `zclack-spike cleanup --rules-only` rows with numbers |

---

### Task 1: Tokens, number words, counts and ordinals

**Files:**
- Create: `Packages/ZclackCore/Sources/ZclackCore/NumberNormalizer.swift`
- Create: `Packages/ZclackCore/Tests/ZclackCoreTests/NumberNormalizerTests.swift`

- [ ] **Step 1: Write the failing tests**

```swift
import Testing
@testable import ZclackCore

struct NumberCase: Sendable, CustomTestStringConvertible {
    let input: String
    let expected: String
    var testDescription: String { input.debugDescription }
}

private func cases(_ pairs: [(String, String)]) -> [NumberCase] {
    pairs.map { NumberCase(input: $0.0, expected: $0.1) }
}

/// Inputs that stay exactly as they are.
private func unchanged(_ inputs: [String]) -> [NumberCase] {
    inputs.map { NumberCase(input: $0, expected: $0) }
}

@Suite struct NumberNormalizerTests {
    static let counts = cases([
        ("I'm running about ten minutes late.", "I'm running about 10 minutes late."),
        ("We invited twenty five people.", "We invited 25 people."),
        ("We invited twenty-five people.", "We invited 25 people."),
        ("Twenty five people signed up.", "25 people signed up."),
        ("It weighs twelve hundred pounds.", "It weighs 1,200 pounds."),
        ("We sold three thousand five hundred and twenty units.", "We sold 3,520 units."),
        ("About two hundred and fifty, give or take.", "About 250, give or take."),
        ("We need ten thousand rows.", "We need 10,000 rows."),
        ("Try twenty, thirty, forty.", "Try 20, 30, 40."),
        ("Meet at eleven.", "Meet at 11."),
        ("We march ten miles.", "We march 10 miles."),
        ("twenty\nfive", "20\nfive"),
        ("(fifteen)", "(15)"),
    ])

    static let ordinals = cases([
        ("For the tenth time.", "For the 10th time."),
        ("She works on the twenty first floor.", "She works on the 21st floor."),
        ("It is our twenty-third try.", "It is our 23rd try."),
        ("Our fifteenth anniversary.", "Our 15th anniversary."),
        ("The one hundredth visitor.", "The 100th visitor."),
        ("The eleventh, twelfth and thirteenth.", "The 11th, 12th and 13th."),
    ])

    static let leftAsWords = unchanged([
        "Order three boxes of printer paper, two packs of blue pens and one large whiteboard eraser.",
        "It's the one that adds offline model loading.",
        "Can we move our one on one?",
        "We came in second place.",
        "At first I wasn't sure.",
        "I told you a hundred times.",
        "A thousand thanks.",
        "I got hundreds of emails.",
        "She is twenty-something.",
        "We split it fifty-fifty.",
        "A nine-to-five job.",
        "One of them left.",
        "It was two thirty.",
        "Count one two.",
        "Ten five.",
        "It costs 3.5 dollars.",
        "The offsite is on March 12th.",
        "",
        "  \n",
    ])

    static let values = cases([
        ("I have two cats.", "I have 2 cats."),
        ("It's the one that works.", "It's the 1 that works."),
        ("First, we go.", "1st, we go."),
        ("zero", "0"),
        ("It was two thirty.", "It was two thirty."),
    ])

    @Test(arguments: counts + ordinals + leftAsWords)
    func prose(_ number: NumberCase) {
        #expect(NumberNormalizer.normalize(number.input, style: .prose) == number.expected)
    }

    @Test(arguments: values)
    func valuesStyle(_ number: NumberCase) {
        #expect(NumberNormalizer.normalize(number.input, style: .values) == number.expected)
    }

    @Test(arguments: counts + ordinals + leftAsWords)
    func proseIsIdempotent(_ number: NumberCase) {
        let once = NumberNormalizer.normalize(number.input, style: .prose)
        #expect(NumberNormalizer.normalize(once, style: .prose) == once)
    }
}
```

- [ ] **Step 2: Run to verify it fails**

Run: `xcrun swift test --package-path Packages/ZclackCore --filter NumberNormalizerTests`
Expected: build error, `cannot find 'NumberNormalizer' in scope`.

- [ ] **Step 3: Implement**

```swift
import Foundation

/// Pass 3, spoken numbers written as digits (spec §4.3, ADR-011, design
/// `docs/records/specs/2026-12-01-spoken-numbers.md`). Plain code over word tokens,
/// no regex over number phrases: each form looks ahead a bounded number of tokens and the scan
/// never steps back, so the work grows in step with the text. The output is a fixed point:
/// digits never match again, and every output form is left alone.
public enum NumberNormalizer {
    public enum Style: Sendable {
        /// What the rules write (ADR-011): counts and ordinals from 10 up; times, dates, years,
        /// money, percent, decimals, scale numbers and digit runs at any size.
        case prose
        /// Every number as digits, one to nine and "a hundred" included, so two texts can be
        /// compared by value (`CleanupGuard`). Never shown.
        case values
    }

    public static func normalize(_ text: String, style: Style) -> String {
        let (tokens, tail) = tokenize(text)
        var scanner = Scanner(tokens: tokens, style: style)
        return scanner.run() + tail
    }

    // MARK: Tokens

    /// A run of non-space characters, split into leading marks, core and trailing marks, with
    /// the whitespace before it.
    struct Token {
        static let leadingMarks: Set<Character> = ["(", "[", "{", "\"", "'", "“", "‘"]
        static let trailingMarks: Set<Character> = [".", ",", "!", "?", ";", ":", ")", "]", "}", "\"", "'", "”", "’", "…"]

        var separator: String
        var leading: String
        var core: String
        var trailing: String
        /// `core` lowercased, curly apostrophes made straight.
        var lower: String
        var word: Word?

        init(separator: String, raw: String) {
            let chars = Array(raw)
            var start = 0
            var end = chars.count
            while start < end, Self.leadingMarks.contains(chars[start]) { start += 1 }
            while end > start, Self.trailingMarks.contains(chars[end - 1]) { end -= 1 }
            self.separator = separator
            leading = String(chars[..<start])
            core = String(chars[start..<end])
            trailing = String(chars[end...])
            var lower = core.lowercased()
            if lower.contains("’") { lower = lower.replacingOccurrences(of: "’", with: "'") }
            self.lower = lower
            word = NumberNormalizer.word(lower)
        }

        var text: String { separator + leading + core + trailing }
    }

    /// The tokens, and the whitespace after the last one.
    static func tokenize(_ text: String) -> ([Token], String) {
        var tokens: [Token] = []
        var separator = ""
        var raw = ""
        for character in text {
            if character.isWhitespace {
                if !raw.isEmpty {
                    tokens.append(Token(separator: separator, raw: raw))
                    separator = ""
                    raw = ""
                }
                separator.append(character)
            } else {
                raw.append(character)
            }
        }
        if !raw.isEmpty {
            tokens.append(Token(separator: separator, raw: raw))
            separator = ""
        }
        return (tokens, separator)
    }

    // MARK: Number words

    enum Word: Equatable {
        /// zero…nine
        case digit(Int)
        /// "oh": a zero inside digit runs, minutes, decimals and years
        case oh
        /// ten…nineteen
        case teen(Int)
        /// twenty…ninety
        case tens(Int)
        /// twenty-one…ninety-nine, written with a hyphen
        case compound(Int)
        case hundred
        /// thousand, million, billion, trillion
        case scale(Int)
        /// first…ninth, tenth…nineteenth, twentieth…ninetieth, twenty-first…ninety-ninth
        /// (hyphenated), hundredth, thousandth
        case ordinal(Int)

        var isScale: Bool {
            if case .scale = self { return true }
            return false
        }
    }

    static let units = [
        "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
    ]
    static let teens = [
        "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16,
        "seventeen": 17, "eighteen": 18, "nineteen": 19,
    ]
    static let tens = [
        "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
    ]
    static let scales = ["thousand": 1_000, "million": 1_000_000, "billion": 1_000_000_000, "trillion": 1_000_000_000_000]
    static let scaleNames = [1_000_000: "million", 1_000_000_000: "billion", 1_000_000_000_000: "trillion"]
    static let ordinals = [
        "first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5, "sixth": 6, "seventh": 7, "eighth": 8,
        "ninth": 9, "tenth": 10, "eleventh": 11, "twelfth": 12, "thirteenth": 13, "fourteenth": 14,
        "fifteenth": 15, "sixteenth": 16, "seventeenth": 17, "eighteenth": 18, "nineteenth": 19,
        "twentieth": 20, "thirtieth": 30, "fortieth": 40, "fiftieth": 50, "sixtieth": 60, "seventieth": 70,
        "eightieth": 80, "ninetieth": 90, "hundredth": 100, "thousandth": 1_000,
    ]

    static func word(_ lower: String) -> Word? {
        if let value = units[lower] { return .digit(value) }
        if let value = teens[lower] { return .teen(value) }
        if let value = tens[lower] { return .tens(value) }
        if let value = ordinals[lower] { return .ordinal(value) }
        if let value = scales[lower] { return .scale(value) }
        if lower == "hundred" { return .hundred }
        if lower == "oh" { return .oh }
        // "twenty-five", "twenty-first"; never "fifty-fifty" or "twenty-something".
        let parts = lower.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2, let ten = tens[String(parts[0])] else { return nil }
        if let unit = units[String(parts[1])], unit > 0 { return .compound(ten + unit) }
        if let unit = ordinals[String(parts[1])], unit < 10 { return .ordinal(ten + unit) }
        return nil
    }

    /// "1,200"; no comma below 1,000.
    static func grouped(_ value: Int) -> String {
        let digits = Array(String(value))
        var result = ""
        for (index, digit) in digits.enumerated() {
            if index > 0, (digits.count - index) % 3 == 0 { result.append(",") }
            result.append(digit)
        }
        return result
    }

    static func ordinalSuffix(_ value: Int) -> String {
        if (11...13).contains(value % 100) { return "th" }
        switch value % 10 {
        case 1: return "st"
        case 2: return "nd"
        case 3: return "rd"
        default: return "th"
        }
    }

    // MARK: Scanner

    /// A number below 100, or below 10,000 with "hundred" ("twelve hundred").
    struct Part {
        var value: Int
        var end: Int
        var ordinal: Bool
    }

    struct NumberParse {
        var value: Int
        var end: Int
        var ordinal: Bool
        /// "five million": one scale word of a million or more, nothing after it.
        var scale: (mantissa: Int, name: String)?
    }

    /// Tokens from the match's start up to `end` become `text`, or stay as they are (nil).
    struct Match {
        var end: Int
        var text: String?
    }

    struct Scanner {
        let tokens: [Token]
        let style: Style
        var output = ""

        mutating func run() -> String {
            var index = 0
            while index < tokens.count {
                let match = match(at: index) ?? Match(end: index + 1, text: nil)
                emit(from: index, match)
                index = match.end
            }
            return output
        }

        mutating func emit(from start: Int, _ match: Match) {
            guard let text = match.text else {
                for index in start..<match.end { output += tokens[index].text }
                return
            }
            var trailing = tokens[match.end - 1].trailing
            // "PM." → "p.m.": the sentence period merges into the abbreviation's.
            if text.hasSuffix("."), trailing.hasPrefix(".") { trailing.removeFirst() }
            output += tokens[start].separator + tokens[start].leading + text + trailing
        }

        func match(at index: Int) -> Match? {
            amount(at: index)
        }

        // MARK: Token access

        /// Tokens `index` and `index + 1` can be one phrase: no punctuation or line break between.
        func joins(_ index: Int) -> Bool {
            guard index >= 0, index + 1 < tokens.count else { return false }
            return tokens[index].trailing.isEmpty && tokens[index + 1].leading.isEmpty
                && !tokens[index + 1].separator.contains(where: \.isNewline)
        }

        func word(_ index: Int) -> Word? {
            index >= 0 && index < tokens.count ? tokens[index].word : nil
        }

        func lower(_ index: Int) -> String {
            index >= 0 && index < tokens.count ? tokens[index].lower : ""
        }

        /// A word that can start a number.
        func isNumberStart(_ index: Int) -> Bool {
            switch word(index) {
            case .digit?, .teen?, .tens?, .compound?: return true
            case .ordinal(let value)?: return value < 100
            default: return false
            }
        }

        /// Keeps the tokens up to `end`, and any number words joined after them, as words.
        func keepWords(after end: Int) -> Match {
            var end = end
            while word(end) != nil, joins(end - 1) { end += 1 }
            return Match(end: end, text: nil)
        }

        // MARK: Number phrases

        func sub99(at index: Int) -> Part? {
            switch word(index) {
            case .digit(let value)?: return Part(value: value, end: index + 1, ordinal: false)
            case .teen(let value)?, .compound(let value)?: return Part(value: value, end: index + 1, ordinal: false)
            case .tens(let value)?:
                if joins(index) {
                    switch word(index + 1) {
                    case .digit(let unit)? where unit > 0: return Part(value: value + unit, end: index + 2, ordinal: false)
                    case .ordinal(let unit)? where unit < 10: return Part(value: value + unit, end: index + 2, ordinal: true)
                    default: break
                    }
                }
                return Part(value: value, end: index + 1, ordinal: false)
            case .ordinal(let value)? where value < 100: return Part(value: value, end: index + 1, ordinal: true)
            default: return nil
            }
        }

        func group(at index: Int) -> Part? {
            guard let part = sub99(at: index) else { return nil }
            guard !part.ordinal, part.value > 0, joins(part.end - 1) else { return part }
            switch word(part.end) {
            case .hundred?: return hundreds(part.value, at: part.end)
            case .ordinal(100)?: return Part(value: part.value * 100, end: part.end + 1, ordinal: true)
            default: return part
            }
        }

        /// `multiplier` hundred, with "hundred" at `index`, and what follows it ("and fifty").
        func hundreds(_ multiplier: Int, at index: Int) -> Part {
            let value = multiplier * 100
            if joins(index) {
                var next = index + 1
                if lower(next) == "and", joins(next) { next += 1 }
                if let rest = sub99(at: next), rest.value > 0 {
                    return Part(value: value + rest.value, end: rest.end, ordinal: rest.ordinal)
                }
            }
            return Part(value: value, end: index + 1, ordinal: false)
        }

        /// A whole number phrase. `implicitOne`: `index` is the "hundred" or "thousand" of "a hundred".
        func number(at index: Int, implicitOne: Bool = false) -> NumberParse? {
            var part: Part
            if implicitOne {
                switch word(index) {
                case .hundred?: part = hundreds(1, at: index)
                case .scale(1_000)?: part = Part(value: 1, end: index, ordinal: false)
                default: return nil
                }
            } else {
                guard let first = group(at: index) else { return nil }
                part = first
            }
            var total = 0
            var current = part.value
            var end = part.end
            var ordinal = part.ordinal
            var scalesUsed: [Int] = []
            var lastScale = Int.max
            while !ordinal, current > 0, current < 1_000, end == index || joins(end - 1) {
                if case .scale(let scale)? = word(end), scale < lastScale {
                    total += current * scale
                    current = 0
                    lastScale = scale
                    scalesUsed.append(scale)
                    end += 1
                    guard joins(end - 1) else { break }
                    var next = end
                    if lower(next) == "and", joins(next) { next += 1 }
                    if let rest = group(at: next), rest.value > 0, rest.value < 1_000 {
                        current = rest.value
                        end = rest.end
                        ordinal = rest.ordinal
                    }
                    continue
                }
                if word(end) == .ordinal(1_000) {
                    total += current * 1_000
                    current = 0
                    end += 1
                    ordinal = true
                }
                break
            }
            var scale: (mantissa: Int, name: String)?
            if scalesUsed.count == 1, current == 0, !ordinal, let name = NumberNormalizer.scaleNames[scalesUsed[0]] {
                scale = (total / scalesUsed[0], name)
            }
            return NumberParse(value: total + current, end: end, ordinal: ordinal, scale: scale)
        }

        // MARK: Counts and ordinals

        func amount(at index: Int) -> Match? {
            guard let number = number(at: index) else { return nil }
            return finish(index, number, idiom: false)
        }

        /// Writes a parsed number. `idiom`: it began with "a" ("a hundred"), which prose keeps as
        /// words. Two number phrases back to back that don't combine stay as words.
        func finish(_ start: Int, _ number: NumberParse, idiom: Bool) -> Match? {
            let end = number.end
            if joins(end - 1), isNumberStart(end) { return keepWords(after: end) }
            if idiom, style == .prose { return Match(end: end, text: nil) }
            if let scale = number.scale { return Match(end: end, text: "\(scale.mantissa) \(scale.name)") }
            guard number.value >= (style == .prose ? 10 : 0) else { return nil }
            let digits = NumberNormalizer.grouped(number.value)
            return Match(end: end, text: number.ordinal ? digits + NumberNormalizer.ordinalSuffix(number.value) : digits)
        }
    }
}
```

Note on `number(at:)`: the loop condition `end == index || joins(end - 1)` covers "a thousand",
where the "thousand" at `index` is read by the loop itself.

- [ ] **Step 4: Run to verify it passes**

Run: `xcrun swift test --package-path Packages/ZclackCore --filter NumberNormalizerTests`
Expected: all pass. ("A hundred and fifty people came." is tested in Task 2: without `aHundred`
its "fifty" would convert.)

- [ ] **Step 5: Commit**

```bash
git add Packages/ZclackCore/Sources/ZclackCore/NumberNormalizer.swift Packages/ZclackCore/Tests/ZclackCoreTests/NumberNormalizerTests.swift
git commit -m "feat(core): NumberNormalizer counts and ordinals"
```

---

### Task 2: Decimals, scale numbers, percent, money, "a hundred"

**Files:**
- Modify: `Packages/ZclackCore/Sources/ZclackCore/NumberNormalizer.swift`
- Modify: `Packages/ZclackCore/Tests/ZclackCoreTests/NumberNormalizerTests.swift`

- [ ] **Step 1: Write the failing tests** (add to the suite; add `amounts` to the `prose` and
  `proseIsIdempotent` arguments, and the two values cases to `values`)

```swift
    static let amounts = cases([
        ("It is three point five.", "It is 3.5."),
        ("Use zero point two.", "Use 0.2."),
        ("Version ten point oh five.", "Version 10.05."),
        ("We have five million users.", "We have 5 million users."),
        ("It sold two point five billion.", "It sold 2.5 billion."),
        ("Five million two hundred thousand rows.", "5,200,000 rows."),
        ("It went up five percent.", "It went up 5%."),
        ("It is twelve point five percent.", "It is 12.5%."),
        ("I'm a hundred percent sure.", "I'm 100% sure."),
        ("I'm one hundred percent sure.", "I'm 100% sure."),
        ("Fifty per cent off.", "50% off."),
        ("It costs five dollars.", "It costs $5."),
        ("It costs one dollar.", "It costs $1."),
        ("Pay twenty dollars and fifty cents.", "Pay $20.50."),
        ("Pay five dollars and five cents.", "Pay $5.05."),
        ("It was five dollars fifty.", "It was $5.50."),
        ("It costs three point five dollars.", "It costs $3.50."),
        ("It costs fifty cents.", "It costs 50 cents."),
        ("It costs five cents.", "It costs 5 cents."),
        ("They raised five million dollars.", "They raised $5 million."),
        ("It costs a hundred dollars.", "It costs $100."),
    ])

    static let amountsLeftAsWords = unchanged([
        "At this point five people left.",
        "I told you a hundred times.",
        "A hundred and fifty people came.",
    ])
```

Values additions: `("a hundred times", "100 times")`, `("a thousand thanks", "1,000 thanks")`.

- [ ] **Step 2: Run to verify it fails**

Run: `xcrun swift test --package-path Packages/ZclackCore --filter NumberNormalizerTests`
Expected: FAIL, e.g. `"It is three point five."` ≠ `"It is 3.5."` and `"It went up five percent."`
≠ `"It went up 5%."`.

- [ ] **Step 3: Implement** — replace `finish` and add the helpers; `match(at:)` becomes
  `aHundred(at: index) ?? amount(at: index)`.

```swift
        /// "a hundred" / "a thousand": words in prose unless "percent" or "dollars" follows.
        func aHundred(at index: Int) -> Match? {
            guard lower(index) == "a", joins(index), let number = number(at: index + 1, implicitOne: true)
            else { return nil }
            return finish(index, number, idiom: true)
        }

        /// Writes a parsed number, with a decimal part, "percent", "dollars" or "cents" after it.
        /// `idiom`: it began with "a" ("a hundred"), which prose keeps as words unless a unit
        /// follows. Two number phrases back to back that don't combine stay as words.
        func finish(_ start: Int, _ number: NumberParse, idiom: Bool) -> Match? {
            var end = number.end
            var fraction: String?
            var scaleName = number.scale?.name
            let integer = number.scale.map { String($0.mantissa) } ?? NumberNormalizer.grouped(number.value)
            if !number.ordinal, number.scale == nil, let point = decimal(at: end) {
                fraction = point.fraction
                end = point.end
                if joins(end - 1), case .scale(let scale)? = word(end), let name = NumberNormalizer.scaleNames[scale] {
                    scaleName = name
                    end += 1
                }
            }
            let plain = integer + (fraction.map { "." + $0 } ?? "") + (scaleName.map { " " + $0 } ?? "")
            if !number.ordinal, joins(end - 1) {
                if lower(end) == "percent" { return Match(end: end + 1, text: plain + "%") }
                if lower(end) == "per", joins(end), lower(end + 1) == "cent" { return Match(end: end + 2, text: plain + "%") }
                if lower(end) == "dollar" || lower(end) == "dollars" {
                    var amount = plain
                    var after = end + 1
                    if scaleName == nil, let fraction, fraction.count == 1 { amount += "0" }
                    if fraction == nil, scaleName == nil, let cents = cents(after: end) {
                        amount += "." + cents.text
                        after = cents.end
                    }
                    return Match(end: after, text: "$" + amount)
                }
                if fraction == nil, scaleName == nil, lower(end) == "cent" || lower(end) == "cents" {
                    return Match(end: end + 1, text: plain + " " + tokens[end].core)
                }
            }
            if joins(end - 1), isNumberStart(end) { return keepWords(after: end) }
            if fraction != nil || scaleName != nil { return Match(end: end, text: plain) }
            if idiom, style == .prose { return Match(end: end, text: nil) }
            guard number.value >= (style == .prose ? 10 : 0) else { return nil }
            return Match(end: end, text: number.ordinal ? integer + NumberNormalizer.ordinalSuffix(number.value) : plain)
        }

        /// "point" and single digits after a number at `index`: "point oh five" → "05".
        func decimal(at index: Int) -> (fraction: String, end: Int)? {
            guard joins(index - 1), lower(index) == "point", joins(index) else { return nil }
            var fraction = ""
            var end = index + 1
            while let digit = digitValue(end) {
                fraction += String(digit)
                end += 1
                if !joins(end - 1) { break }
            }
            return fraction.isEmpty ? nil : (fraction, end)
        }

        func digitValue(_ index: Int) -> Int? {
            switch word(index) {
            case .digit(let value)?: return value
            case .oh?: return 0
            default: return nil
            }
        }

        /// After "dollars" at `index`: "and fifty cents", or a 1–99 that ends the phrase
        /// ("five dollars fifty.").
        func cents(after index: Int) -> (text: String, end: Int)? {
            guard joins(index) else { return nil }
            var next = index + 1
            let saidAnd = lower(next) == "and"
            if saidAnd {
                guard joins(next) else { return nil }
                next += 1
            }
            guard let cents = sub99(at: next), !cents.ordinal, cents.value > 0 else { return nil }
            let text = cents.value < 10 ? "0\(cents.value)" : "\(cents.value)"
            if joins(cents.end - 1), lower(cents.end) == "cent" || lower(cents.end) == "cents" {
                return (text, cents.end + 1)
            }
            return !saidAnd && !joins(cents.end - 1) ? (text, cents.end) : nil
        }
```

- [ ] **Step 4: Run to verify it passes**

Run: `xcrun swift test --package-path Packages/ZclackCore --filter NumberNormalizerTests`
Expected: all pass.

- [ ] **Step 5: Commit**

```bash
git add Packages/ZclackCore/Sources/ZclackCore/NumberNormalizer.swift Packages/ZclackCore/Tests/ZclackCoreTests/NumberNormalizerTests.swift
git commit -m "feat(core): decimals, scale numbers, percent and money as digits"
```

---

### Task 3: Times

**Files:**
- Modify: `Packages/ZclackCore/Sources/ZclackCore/NumberNormalizer.swift`
- Modify: `Packages/ZclackCore/Tests/ZclackCoreTests/NumberNormalizerTests.swift`

- [ ] **Step 1: Write the failing tests** (add `times` to `prose` / `proseIsIdempotent`, and the
  values case `("six forty five PM", "6:45 p.m.")`)

```swift
    static let times = cases([
        ("My flight lands at six forty five PM.", "My flight lands at 6:45 p.m."),
        ("Call at six PM tonight.", "Call at 6 p.m. tonight."),
        ("It starts at twelve oh five am sharp.", "It starts at 12:05 a.m. sharp."),
        ("Meet at 6:45 PM today.", "Meet at 6:45 p.m. today."),
        ("Doors open at 6pm.", "Doors open at 6 p.m."),
        ("Doors open at 6:45P.M. today.", "Doors open at 6:45 p.m. today."),
        ("The slides from the three o'clock meeting.", "The slides from the 3 o'clock meeting."),
        ("Thursday at three thirty?", "Thursday at 3:30?"),
        ("Wait until twelve fifteen please.", "Wait until 12:15 please."),
        ("Around nine forty five we left.", "Around 9:45 we left."),
    ])

    static let timesLeftAsWords = unchanged([
        "Meet at 3 p.m. then we eat.",
        "We met at 6:45 p.m.",
        "See you around eight.",
        "Print three thirty-page reports.",
        "It was two thirty.",
    ])
```

- [ ] **Step 2: Run to verify it fails**

Run: `xcrun swift test --package-path Packages/ZclackCore --filter NumberNormalizerTests`
Expected: FAIL, e.g. `"My flight lands at six 45 PM."` ≠ `"My flight lands at 6:45 p.m."`.

- [ ] **Step 3: Implement** — `match(at:)` becomes
  `digitTime(at: index) ?? aHundred(at: index) ?? time(at: index) ?? amount(at: index)`; add:

```swift
        static let timeWords: Set<String> = ["at", "by", "until", "till", "from", "before", "after", "around"]

        /// "am", "AM", "a.m.", "pm", "PM", "p.m." at `index` (the caller checks it joins).
        func meridiem(at index: Int) -> String? {
            guard index < tokens.count, tokens[index].leading.isEmpty else { return nil }
            switch lower(index) {
            case "am", "a.m": return "a.m."
            case "pm", "p.m": return "p.m."
            default: return nil
            }
        }

        /// A time already in digits: "6pm", "6:45 PM", "6:45P.M." → "6 p.m.", "6:45 p.m.".
        func digitTime(at index: Int) -> Match? {
            let core = tokens[index].core
            guard core.first?.isNumber == true else { return nil }
            for (suffix, period) in [("a.m", "a.m."), ("p.m", "p.m."), ("am", "a.m."), ("pm", "p.m.")]
            where tokens[index].lower.hasSuffix(suffix) {
                let clock = String(core.dropLast(suffix.count))
                if NumberNormalizer.isClock(clock) { return Match(end: index + 1, text: "\(clock) \(period)") }
            }
            guard NumberNormalizer.isClock(core), joins(index), let period = meridiem(at: index + 1) else { return nil }
            return Match(end: index + 2, text: "\(core) \(period)")
        }

        /// "six forty five PM" → "6:45 p.m."; "six PM" → "6 p.m."; "three o'clock" → "3 o'clock";
        /// after a time word, "at three thirty" → "at 3:30".
        func time(at index: Int) -> Match? {
            guard let hour = hour(at: index), joins(index) else { return nil }
            if let period = meridiem(at: index + 1) { return Match(end: index + 2, text: "\(hour) \(period)") }
            if lower(index + 1) == "o'clock" { return Match(end: index + 2, text: "\(hour) \(tokens[index + 1].core)") }
            guard let minutes = minutes(at: index + 1) else { return nil }
            if joins(minutes.end - 1), let period = meridiem(at: minutes.end) {
                return Match(end: minutes.end + 1, text: "\(hour):\(minutes.text) \(period)")
            }
            guard joins(index - 1), Self.timeWords.contains(lower(index - 1)),
                  !(joins(minutes.end - 1) && isNumberStart(minutes.end))
            else { return nil }
            return Match(end: minutes.end, text: "\(hour):\(minutes.text)")
        }

        func hour(at index: Int) -> Int? {
            switch word(index) {
            case .digit(let value)? where value >= 1: return value
            case .teen(let value)? where value <= 12: return value
            default: return nil
            }
        }

        /// "oh five" → "05", "fifteen", "forty five"; at most 59.
        func minutes(at index: Int) -> (text: String, end: Int)? {
            switch word(index) {
            case .oh?, .digit(0)?:
                guard joins(index), case .digit(let unit)? = word(index + 1), unit > 0 else { return nil }
                return ("0\(unit)", index + 2)
            case .teen(let value)?:
                return ("\(value)", index + 1)
            case .tens(let value)? where value <= 50:
                if joins(index), case .digit(let unit)? = word(index + 1), unit > 0 { return ("\(value + unit)", index + 2) }
                return ("\(value)", index + 1)
            case .compound(let value)? where value <= 59:
                return ("\(value)", index + 1)
            default:
                return nil
            }
        }
```

And at enum level:

```swift
    /// "6" or "6:45": an hour 1–12 and optional minutes 00–59, ASCII digits only.
    static func isClock(_ text: String) -> Bool {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count <= 2, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } }),
              parts[0].count <= 2, let hour = Int(parts[0]), (1...12).contains(hour)
        else { return false }
        guard parts.count == 2 else { return true }
        return parts[1].count == 2 && Int(parts[1]).map { (0...59).contains($0) } == true
    }
```

- [ ] **Step 4: Run to verify it passes** — same command, all pass.

- [ ] **Step 5: Commit**

```bash
git add Packages/ZclackCore/Sources/ZclackCore/NumberNormalizer.swift Packages/ZclackCore/Tests/ZclackCoreTests/NumberNormalizerTests.swift
git commit -m "feat(core): spoken and digit times as 6:45 p.m."
```

---

### Task 4: Dates and years

**Files:**
- Modify: `Packages/ZclackCore/Sources/ZclackCore/NumberNormalizer.swift`
- Modify: `Packages/ZclackCore/Tests/ZclackCoreTests/NumberNormalizerTests.swift`

- [ ] **Step 1: Write the failing tests** (add both to `prose` / `proseIsIdempotent`, and the
  values case `("It is due the third of May.", "It is due May 3.")`)

```swift
    static let dates = cases([
        ("I land on december eighteenth, so we meet.", "I land on December 18, so we meet."),
        ("It is due the eighteenth of december.", "It is due December 18."),
        ("The offsite is March fifth twenty twenty six.", "The offsite is March 5, 2026."),
        ("June first, twenty twenty five works.", "June 1, 2025 works."),
        ("Is May first okay?", "Is May 1 okay?"),
        ("See you december twenty fifth.", "See you December 25."),
        ("Back in twenty twenty six we moved.", "Back in 2026 we moved."),
        ("It has run since nineteen ninety nine.", "It has run since 1999."),
        ("Done by two thousand eight.", "Done by 2008."),
        ("Done by two thousand and eight.", "Done by 2008."),
        ("Built in twenty oh five.", "Built in 2005."),
        ("The class of twenty ten.", "The class of 2010."),
        ("Founded in nineteen hundred.", "Founded in 1900."),
        ("Back in twenty five minutes.", "Back in 25 minutes."),
        ("We have two thousand eight people.", "We have 2,008 people."),
    ])

    static let datesLeftAsWords = unchanged([
        "We may first check the logs.",
        "She has twenty twenty vision.",
        "We march on.",
    ])
```

- [ ] **Step 2: Run to verify it fails** — same command; e.g. `"I land on december 18th, so we
  meet."` (the ordinal rule) ≠ `"I land on December 18, so we meet."`.

- [ ] **Step 3: Implement** — `match(at:)` becomes:

```swift
        func match(at index: Int) -> Match? {
            if let match = digitTime(at: index) ?? date(at: index) ?? aHundred(at: index) { return match }
            return time(at: index) ?? contextYear(at: index) ?? amount(at: index)
        }
```

Add at enum level:

```swift
    static let months = [
        "january": "January", "february": "February", "march": "March", "april": "April", "may": "May",
        "june": "June", "july": "July", "august": "August", "september": "September", "october": "October",
        "november": "November", "december": "December",
    ]
    static let yearWords: Set<String> = ["in", "since", "by", "of", "until", "from", "before", "after"]
```

Add to `Scanner`:

```swift
        /// A month name, capitalized. "may" and "march" are also verbs: months only when capitalized.
        func month(at index: Int) -> String? {
            guard let name = NumberNormalizer.months[lower(index)] else { return nil }
            if name == "May" || name == "March", tokens[index].core.first?.isUppercase != true { return nil }
            return name
        }

        /// "december eighteenth" → "December 18"; "the eighteenth of december" → "December 18";
        /// a year may follow ("March 5, 2026").
        func date(at index: Int) -> Match? {
            if lower(index) == "the", joins(index), let day = sub99(at: index + 1), day.ordinal,
               (1...31).contains(day.value), joins(day.end - 1), lower(day.end) == "of", joins(day.end),
               let name = month(at: day.end + 1)
            {
                return dated(name, day.value, end: day.end + 2)
            }
            guard let name = month(at: index), joins(index), let day = sub99(at: index + 1), (1...31).contains(day.value)
            else { return nil }
            if joins(day.end - 1), let next = word(day.end), next == .hundred || next.isScale { return nil }
            // "December three PM": a time follows the month, not a day (found by the fuzz, Task 8).
            if joins(day.end - 1), meridiem(at: day.end) != nil { return nil }
            return dated(name, day.value, end: day.end)
        }

        func dated(_ name: String, _ day: Int, end: Int) -> Match {
            let last = end - 1
            let commaBeforeYear = tokens[last].trailing == "," && end < tokens.count && tokens[end].leading.isEmpty
                && !tokens[end].separator.contains(where: \.isNewline)
            if joins(last) || commaBeforeYear, let year = year(at: end) {
                return Match(end: year.end, text: "\(name) \(day), \(year.text)")
            }
            return Match(end: end, text: "\(name) \(day)")
        }

        /// A year after in, since, by, of, until, from, before or after.
        func contextYear(at index: Int) -> Match? {
            guard joins(index - 1), NumberNormalizer.yearWords.contains(lower(index - 1)), let year = year(at: index)
            else { return nil }
            return Match(end: year.end, text: year.text)
        }

        /// "twenty twenty six" → "2026", "nineteen ninety nine" → "1999", "twenty oh five" →
        /// "2005", "two thousand eight" → "2008", "nineteen hundred" → "1900". No comma.
        func year(at index: Int) -> (text: String, end: Int)? {
            guard let first = sub99(at: index), !first.ordinal else { return nil }
            var result: (text: String, end: Int)?
            if (11...29).contains(first.value), joins(first.end - 1) {
                let next = first.end
                if word(next) == .oh || word(next) == .digit(0), joins(next), case .digit(let unit)? = word(next + 1), unit > 0 {
                    result = ("\(first.value)0\(unit)", next + 2)
                } else if let second = sub99(at: next), !second.ordinal, second.value >= 10 {
                    result = ("\(first.value * 100 + second.value)", second.end)
                }
            }
            if result == nil, let number = number(at: index), !number.ordinal, joins(first.end - 1) {
                let hundredForm = first.value >= 11 && word(first.end) == .hundred && (1_100...2_099).contains(number.value)
                let thousandForm = first.value == 2 && word(first.end) == .scale(1_000) && (2_000...2_099).contains(number.value)
                if hundredForm || thousandForm { result = ("\(number.value)", number.end) }
            }
            guard let result, !(joins(result.end - 1) && isNumberStart(result.end)) else { return nil }
            return result
        }
```

- [ ] **Step 4: Run to verify it passes** — same command, all pass.

- [ ] **Step 5: Commit**

```bash
git add Packages/ZclackCore/Sources/ZclackCore/NumberNormalizer.swift Packages/ZclackCore/Tests/ZclackCoreTests/NumberNormalizerTests.swift
git commit -m "feat(core): spoken dates and years as digits"
```

---

### Task 5: Digit runs

**Files:**
- Modify: `Packages/ZclackCore/Sources/ZclackCore/NumberNormalizer.swift`
- Modify: `Packages/ZclackCore/Tests/ZclackCoreTests/NumberNormalizerTests.swift`

- [ ] **Step 1: Write the failing tests** (add to `prose` / `proseIsIdempotent`)

```swift
    static let digitRuns = cases([
        ("Call me at five five five one two three four.", "Call me at 5551234."),
        ("The code is four two seven nine.", "The code is 4279."),
        ("Dial nine one one.", "Dial 911."),
        ("Room five oh five.", "Room 505."),
        ("Agent zero zero seven.", "Agent 007."),
    ])

    static let digitRunsLeftAsWords = unchanged([
        "Count one two.",
        "Five five five twenty.",
    ])
```

- [ ] **Step 2: Run to verify it fails** — expect `"Call me at five five five one two three four."`
  unchanged (back-to-back phrases stay as words).

- [ ] **Step 3: Implement** — in `match(at:)`, the second line becomes
  `return time(at: index) ?? contextYear(at: index) ?? digitRun(at: index) ?? amount(at: index)`; add:

```swift
        /// Three or more single digits in a row, "oh" only between them: "nine one one" → "911".
        func digitRun(at index: Int) -> Match? {
            guard case .digit? = word(index) else { return nil }
            var digits = ""
            var kept = ""
            var end = index
            var next = index
            while let digit = digitValue(next) {
                digits += String(digit)
                if word(next) != .oh {
                    kept = digits
                    end = next + 1
                }
                next += 1
                if !joins(next - 1) { break }
            }
            guard kept.count >= 3 else { return nil }
            if joins(end - 1), isNumberStart(end) { return keepWords(after: end) }
            return Match(end: end, text: kept)
        }
```

- [ ] **Step 4: Run to verify it passes** — same command, all pass.

- [ ] **Step 5: Commit**

```bash
git add Packages/ZclackCore/Sources/ZclackCore/NumberNormalizer.swift Packages/ZclackCore/Tests/ZclackCoreTests/NumberNormalizerTests.swift
git commit -m "feat(core): spoken digit runs as digits"
```

---

### Task 6: Rules call the normalizer

**Files:**
- Modify: `Packages/ZclackCore/Sources/ZclackCore/RuleCleaner.swift` (doc comment lines 3–8; `pass`, lines 26–35)
- Modify: `Packages/ZclackCore/Tests/ZclackCoreTests/RuleCleanerTests.swift`

- [ ] **Step 1: Write the failing tests** — append to `RuleCleanerTests.cases`:

```swift
        // Spoken numbers as digits (ADR-011), after fillers are gone.
        RuleCase(
            input: "My flight lands at six forty five PM on december eighteenth, so I can meet you at the hotel around eight.",
            expected: "My flight lands at 6:45 p.m. on December 18, so I can meet you at the hotel around eight."),
        RuleCase(
            input: "Can we move our one on one to Thursday at three thirty? Something came up on Wednesday.",
            expected: "Can we move our one on one to Thursday at 3:30? Something came up on Wednesday."),
        RuleCase(input: "We need twenty um five boxes.", expected: "We need 25 boxes."),
        RuleCase(input: "december eighteenth works.", expected: "December 18 works."),
        RuleCase(input: "i'm about ten minutes late.", expected: "I'm about 10 minutes late."),
        RuleCase(input: "It went up, uh, five percent.", expected: "It went up 5%."),
```

- [ ] **Step 2: Run to verify it fails**

Run: `xcrun swift test --package-path Packages/ZclackCore --filter RuleCleanerTests`
Expected: FAIL on the six new cases (numbers stay as words).

- [ ] **Step 3: Implement** — in `RuleCleaner.pass`:

```swift
        var result = removeFillerOpeners(from: text, continuing: continuing)
        result = removeFillers(from: result)
        result = replaceSpokenLineBreaks(in: result)
        // Numbers after fillers, so "twenty um five" is one number (ADR-011).
        result = NumberNormalizer.normalize(result, style: .prose)
        result = fixSpacing(result)
```

Doc comment, replace "Never lowercases, never touches numbers or negations" with "Spoken numbers
become digits (`NumberNormalizer`, ADR-011). Never lowercases, never changes a number's value or
a negation".

- [ ] **Step 4: Run the whole ZclackCore suite**

Run: `xcrun swift test --package-path Packages/ZclackCore`
Expected: all pass, including the existing fuzz and performance tests.

- [ ] **Step 5: Commit**

```bash
git add Packages/ZclackCore/Sources/ZclackCore/RuleCleaner.swift Packages/ZclackCore/Tests/ZclackCoreTests/RuleCleanerTests.swift
git commit -m "feat(core): cleanup rules write spoken numbers as digits"
```

---

### Task 7: Guard compares numbers by value

**Files:**
- Modify: `Packages/ZclackCore/Sources/ZclackCore/CleanupGuard.swift` (`verdict`, `words`)
- Modify: `Packages/ZclackCore/Tests/ZclackCoreTests/CleanupGuardTests.swift`

- [ ] **Step 1: Write the failing tests** — in `rejectsChangedNumberWords`, the line
  `#expect(verdict("I have two cats at home.", "I have 2 cats at home.") == .rejected("numbers changed"))`
  becomes the first line of a new test:

```swift
    @Test func aNumberWordAndItsDigitsAreTheSameNumber() {
        #expect(verdict("I have two cats at home.", "I have 2 cats at home.") == .accepted)
        #expect(verdict("We need five boxes today.", "We need 5 boxes today.") == .accepted)
        #expect(verdict("We need five boxes today.", "We need 6 boxes today.") == .rejected("numbers changed"))
        #expect(verdict("My flight lands at six forty five PM today.", "My flight lands at 6:45 p.m. today.") == .accepted)
        #expect(verdict("We invited twenty five people today.", "We invited 25 people today.") == .accepted)
        #expect(verdict("We invited twenty five people today.", "We invited 26 people today.") == .rejected("numbers changed"))
    }

    @Test func aDigitOrdinalOpenerCountsAsAnOpener() {
        #expect(verdict("1st, we test the build today.", "We test the build today.") == .accepted)
        #expect(verdict("First, we test the build today.", "1st, we test the build today.") == .accepted)
        #expect(verdict("1st, we test the build today.", "2nd, we test the build today.") == .rejected("numbers changed"))
    }
```

- [ ] **Step 2: Run to verify it fails**

Run: `xcrun swift test --package-path Packages/ZclackCore --filter CleanupGuardTests`
Expected: FAIL: `.rejected("numbers changed")` where `.accepted` is expected.

- [ ] **Step 3: Implement** — at the top of `verdict`:

```swift
        // Numbers compare by value: "five" and "5" are one number (ADR-011). Every check reads
        // both texts with every number as digits; line breaks come from the texts as given.
        let before = words(NumberNormalizer.normalize(original, style: .values))
        let after = words(NumberNormalizer.normalize(candidate, style: .values))
```

In `words`, the opener line becomes:

```swift
                let opener = startsSentence && straight.hasSuffix(",")
                    && (ordinalWords.contains(normalized) || isDigitOrdinal(normalized))
```

and add:

```swift
    /// "1st", "22nd", "10th".
    private static func isDigitOrdinal(_ normalized: String) -> Bool {
        let digits = normalized.prefix { $0.isASCII && $0.isNumber }
        return !digits.isEmpty && ["st", "nd", "rd", "th"].contains(String(normalized.dropFirst(digits.count)))
    }
```

Update the `Word.ordinalOpener` doc comment: "A sentence-initial ordinal followed by a comma
("First, we…", "1st, we…")".

- [ ] **Step 4: Run the whole ZclackCore suite** — `xcrun swift test --package-path Packages/ZclackCore`, all pass.

- [ ] **Step 5: Commit**

```bash
git add Packages/ZclackCore/Sources/ZclackCore/CleanupGuard.swift Packages/ZclackCore/Tests/ZclackCoreTests/CleanupGuardTests.swift
git commit -m "feat(core): cleanup guard compares numbers by value"
```

---

### Task 8: Fuzz and performance

**Files:**
- Create: `Packages/ZclackCore/Tests/ZclackCoreTests/NumberNormalizerFuzzTests.swift`
- Modify: `Packages/ZclackCore/Tests/ZclackCoreTests/RuleCleanerFuzzTests.swift`
- Modify: `Packages/ZclackCore/Tests/ZclackCoreTests/RuleCleanerPerformanceTests.swift`

- [ ] **Step 1: Extend the rules fuzz** — add to `RuleCleanerFuzzTests`:

```swift
    static let numbers = ["one", "five", "nine", "ten", "twelve", "twenty", "twenty-five", "forty", "hundred",
                          "thousand", "million", "a", "and", "point", "oh", "zero", "percent", "per cent", "dollars",
                          "cents", "PM", "pm", "a.m.", "o'clock", "at", "in", "December", "december", "May", "march",
                          "the", "of", "eighteenth", "first", "twenty first", "six forty five", "5:30", "6pm"]
```

and in `randomText`, `switch Int.random(in: 0..<13, using: &rng)` with `case 9...10: token =
others.randomElement(using: &rng)!` and `default: token = numbers.randomElement(using: &rng)!`.

- [ ] **Step 2: Add the normalizer fuzz**

```swift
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
```

- [ ] **Step 3: Add performance cases** to `RuleCleanerPerformanceTests`:

```swift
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
```

- [ ] **Step 4: Run** — `xcrun swift test --package-path Packages/ZclackCore`. Expected: all pass. A
  fuzz failure prints the input; fix the form it names (add the input to the matching
  `…LeftAsWords` or form table first, then fix), never loosen the fuzz. If a performance case
  fails in a debug build, profile it (`swift test -c release` for comparison) and remove the
  repeated work rather than raising the limit.

- [ ] **Step 5: Commit**

```bash
git add Packages/ZclackCore/Tests/ZclackCoreTests/NumberNormalizerFuzzTests.swift Packages/ZclackCore/Tests/ZclackCoreTests/RuleCleanerFuzzTests.swift Packages/ZclackCore/Tests/ZclackCoreTests/RuleCleanerPerformanceTests.swift
git commit -m "test(core): number fuzz and performance cases"
```

---

### Task 9: Docs

**Files:**
- Modify: `DECISIONS.md` (new ADR-011 after ADR-010; ADR-010 rules and guard bullets)
- Modify: `docs/records/specs/2026-11-29-app-design.md` (§4.3 items 1 and 3)

- [ ] **Step 1: ADR-011** — append to `DECISIONS.md`:

```markdown
## ADR-011: Spoken numbers as digits
- **Date:** 2026-12-01
- **Status:** Accepted (owner, 2026-12-01)
- **Context:** In the owner's check (`docs/records/checks/2026-12-01-text-cleanup.md`), numbers were typed as words ("five" instead of "5"): Apple SpeechAnalyzer and Parakeet emit them that way, and the rules (ADR-010) never changed numbers. Design: `docs/records/specs/2026-12-01-spoken-numbers.md`; plan: `docs/records/plans/2026-12-01-spoken-numbers.md`.
- **Decision:**
  - The cleanup rules write spoken numbers as digits (`NumberNormalizer`, part of "Clean Up Text", no separate toggle). AP style, adjusted for dictation:
    - Counts and ordinals from 10 up: "ten minutes" → "10 minutes", "twenty five" → "25", "twelve hundred" → "1,200", "twenty first" → "21st". One to nine stay words ("three boxes", "the one that", "second place").
    - Always digits: times ("six forty five PM" → "6:45 p.m.", "three o'clock" → "3 o'clock", "at three thirty" → "at 3:30" after at, by, until, till, from, before, after or around; digit times are restyled, "6 PM" → "6 p.m."), dates ("december eighteenth" → "December 18", "the eighteenth of december" → "December 18", with a year "March 5, 2026"; "May" and "March" only when capitalized), years after a date or after in, since, by, of, until, from, before, after ("twenty twenty six" → "2026"), money ("five dollars" → "$5", "twenty dollars and fifty cents" → "$20.50", "fifty cents" → "50 cents"), percent ("five percent" → "5%"), decimals ("three point five" → "3.5"), scale numbers ("five million" → "5 million") and runs of three or more single digits ("nine one one" → "911").
    - Numbers at the start of a sentence convert too ("25 people signed up.").
    - Left as words: "a hundred" / "a thousand" (unless "percent" or "dollars" follows), plurals ("hundreds of"), a bare "point five" ("at this point five people left"), two number phrases back to back that don't combine ("two thirty" with no time word), and hyphenated words that aren't numbers ("fifty-fifty").
    - A number phrase never spans a comma, sentence punctuation or a line break, except the comma between a date and its year.
  - Implementation: plain Swift over word tokens, no regex over number phrases, bounded lookahead, so the work grows in step with the text. It runs in each rules pass after fillers and line breaks (so "twenty um five" → "25"), and its output is a fixed point. Rules never turn digits into words.
  - The guard compares numbers by value: it converts every number in both texts to digits (one to nine and "a hundred" included) before all its checks, so "five" and "5" are the same number and "five" against "6" is rejected. A digit ordinal with a comma at a sentence start ("1st,") is a list opener like "First,".
  - Tests: a table per form and per left-alone case, idempotence fuzz of the normalizer alone (6,000 texts per style) and of the rules with number vocabulary, and performance cases (2,000-word number runs under 100 ms).
- **Consequences:**
  - The rules contract is now "never change a number's value" instead of "never touch numbers".
  - The model may write a one-to-nine number as digits ("3 boxes"); the guard accepts it and the rules don't undo it.
  - A number split across two pass-2 segments (a pause of 0.5 s or more inside it) is formatted per segment ("20 five").
  - After "PM." the sentence period merges into "p.m.", and the rules never capitalize after "p.m." (an abbreviation), so a following lowercase word stays lowercase.
```

- [ ] **Step 2: ADR-010** — in the rules bullet "Rules never lowercase and never touch numbers or
  negations." write "Rules never lowercase, never change a number's value (spoken numbers become
  digits, ADR-011) and never touch negations."; in the guard bullet "The set of numbers is
  identical." add "Numbers compare by value: both texts get every number as digits first
  (ADR-011), so "five" and "5" are equal."

- [ ] **Step 3: Spec §4.3** — item 1 gains "Spoken numbers become digits where a writer would use
  them (counts from 10, times, dates, years, money, percent, decimals, digit runs; ADR-011)."; item 3,
  "adds or drops any number" becomes "adds, drops or changes the value of any number ("five" and "5"
  are equal)".

- [ ] **Step 4: Commit**

```bash
git add DECISIONS.md docs/records/specs/2026-11-29-app-design.md
git commit -m "docs: ADR-011 spoken numbers as digits"
```

---

### Task 10: Full check and spike re-run

- [ ] **Step 1: Full check**

Run: `Tools/ci/run-all.sh` (background; several minutes).
Expected: ends with `All checks passed.`

- [ ] **Step 2: Spike re-run (rules only, no model needed)**

Run: `xcrun swift run --package-path Tools/spike zclack-spike cleanup --rules-only > /tmp/numbers-eval.md`
Expected: d09 rules column "My flight lands at 6:45 p.m. on December 18, so I can meet you at
the hotel around eight."; d02 "… Thursday at 3:30? …"; d24 "… about 10 minutes late …"; d12
unchanged.

- [ ] **Step 3: Record** — write `docs/records/evaluations/2026-12-01-spoken-numbers.md`: date, commit, command, and
  the table rows (id, input, rules) for every sample whose input contains a number word or digit,
  plus a line per sample whose rules output changed versus `docs/records/evaluations/2026-12-01-text-cleanup.md`.

- [ ] **Step 4: Commit**

```bash
git add docs/records/evaluations/2026-12-01-spoken-numbers.md
git commit -m "docs: rules-only cleanup re-run with spoken numbers"
```
