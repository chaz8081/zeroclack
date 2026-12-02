import Foundation

/// Pass 3, spoken numbers written as digits (spec §4.3, ADR-011, design
/// `docs/superpowers/specs/2026-12-01-spoken-numbers-design.md`). Plain code over word tokens,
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

    /// "6" or "6:45": an hour 1–12 and optional minutes 00–59, ASCII digits only.
    static func isClock(_ text: String) -> Bool {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count <= 2, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } }),
              parts[0].count <= 2, let hour = Int(parts[0]), (1...12).contains(hour)
        else { return false }
        guard parts.count == 2 else { return true }
        return parts[1].count == 2 && Int(parts[1]).map { (0...59).contains($0) } == true
    }

    static let months = [
        "january": "January", "february": "February", "march": "March", "april": "April", "may": "May",
        "june": "June", "july": "July", "august": "August", "september": "September", "october": "October",
        "november": "November", "december": "December",
    ]
    static let yearWords: Set<String> = ["in", "since", "by", "of", "until", "from", "before", "after"]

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
            if let match = digitTime(at: index) ?? date(at: index) ?? aHundred(at: index) { return match }
            return time(at: index) ?? contextYear(at: index) ?? digitRun(at: index) ?? amount(at: index)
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

        // MARK: Times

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

        // MARK: Dates and years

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
            // "December three PM": a time follows the month, not a day.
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

        // MARK: Digit runs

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
    }
}
