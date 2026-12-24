import Foundation

/// Decides whether to accept AI cleanup output (spec §4.3, ADR-010 "Tidy"). Conservative: a
/// rejected candidate costs only the cleanup, never the user's words.
public enum CleanupGuard {
    public enum Verdict: Sendable, Equatable {
        case accepted
        case rejected(String)
    }

    public static func verdict(original: String, candidate: String, maxChangeRatio: Double) -> Verdict {
        // Numbers compare by value: "five" and "5" are one number (ADR-011). Every check reads
        // both texts with every number as digits; line breaks come from the texts as given.
        let before = words(NumberNormalizer.normalize(original, style: .values))
        let after = words(NumberNormalizer.normalize(candidate, style: .values))
        if after.isEmpty, !before.isEmpty { return .rejected("empty output") }
        if lineBreaks(original) != lineBreaks(candidate) { return .rejected("line breaks changed") }
        // Removing restarts ("I want to, I want to say…") is what the cleanup is for, so it does
        // not count as a change: the ratio is the smaller of the one against the true original
        // and the one against the original with restarts collapsed. Every other check below
        // uses the true original.
        let afterNormalized = after.map(\.normalized)
        let collapsed = collapsingRestarts(before)
        // Every new word must stand in for one that went ("a update" → "an update"): anything
        // more is a word nobody said (ADR-024). The words of a removed restart make no room.
        let added = countMissing(from: before.map(\.normalized), of: afterNormalized)
        if added > countMissing(from: afterNormalized, of: collapsed.map(\.normalized)) { return .rejected("added words") }
        let ratio = min(
            Double(editDistance(before.map(\.normalized), afterNormalized)) / Double(max(1, before.count)),
            Double(editDistance(collapsed.map(\.normalized), afterNormalized)) / Double(max(1, collapsed.count)))
        if ratio > maxChangeRatio { return .rejected("changed \(Int((ratio * 100).rounded()))% of words") }
        if numbers(before) != numbers(after) { return .rejected("numbers changed") }
        // An opener ordinal ("First, we…") may be dropped, not added or changed.
        if !Set(after.compactMap(\.ordinalOpener)).isSubset(of: before.compactMap(\.ordinalOpener)) {
            return .rejected("numbers changed")
        }
        if negations(before) != negations(after) { return .rejected("negation changed") }
        let afterRaw = Set(after.map(\.raw))
        let afterNormalizedSet = Set(afterNormalized)
        for name in names(before).sorted(by: { $0.raw < $1.raw }) {
            // A name found only by starting a sentence may lose its capital when it moves.
            let kept = afterRaw.contains(name.raw) || (name.startsSentence && afterNormalizedSet.contains(name.normalized))
            if !kept { return .rejected("name dropped: \(name.raw)") }
        }
        let beforeNormalized = Set(before.map(\.normalized))
        for name in names(after).sorted(by: { $0.raw < $1.raw }) where !beforeNormalized.contains(name.normalized) {
            return .rejected("name added: \(name.raw)")
        }
        return .accepted
    }

    /// How many of `words` are not in `others`, each word of `others` counting once.
    private static func countMissing(from others: [String], of words: [String]) -> Int {
        var left: [String: Int] = [:]
        for word in others { left[word, default: 0] += 1 }
        return words.count { word in
            guard let count = left[word], count > 0 else { return true }
            left[word] = count - 1
            return false
        }
    }

    struct Word {
        /// Punctuation trimmed from the edges, case kept, curly apostrophes made straight.
        var raw: String
        /// Lowercased letters, digits and apostrophes only.
        var normalized: String
        /// First word of the text, of a line, or after ".", "!" or "?" that ends a sentence (not
        /// the "." of "Dr." or of an initial like "J.").
        var startsSentence: Bool
        /// The number as written, with its sign, currency, percent and inner ".,:/-" ("-5",
        /// "$3.50", "50%", "3:30"), lowercased; or a number word ("two", "first"); else nil.
        /// nil for an `ordinalOpener`.
        var number: String?
        /// A sentence-initial ordinal followed by a comma ("First, we…", "1st, we…"): a list marker the
        /// cleanup may drop, not a number in the sentence. Normalized; else nil.
        var ordinalOpener: String?
    }

    static func words(_ text: String) -> [Word] {
        var result: [Word] = []
        var startsSentence = true
        var token = ""
        var sawLineBreak = false
        func flush() {
            guard !token.isEmpty else { return }
            if sawLineBreak { startsSentence = true }
            let straight = token.replacingOccurrences(of: "’", with: "'")
            let raw = straight.trimmingCharacters(in: .punctuationCharacters.union(.symbols))
            let normalized = String(raw.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "'" })
            if !normalized.isEmpty {
                let opener = startsSentence && straight.hasSuffix(",")
                    && (ordinalWords.contains(normalized) || isDigitOrdinal(normalized))
                result.append(Word(
                    raw: raw, normalized: normalized, startsSentence: startsSentence,
                    number: opener ? nil : number(in: straight, normalized: normalized),
                    ordinalOpener: opener ? normalized : nil))
            }
            startsSentence = endsSentence(straight)
            token = ""
            sawLineBreak = false
        }
        for character in text {
            if character.isWhitespace {
                flush()
                if character.isNewline { sawLineBreak = true }
            } else {
                token.append(character)
            }
        }
        flush()
        return result
    }

    private static let abbreviations: Set<String> = [
        "mr", "mrs", "ms", "dr", "st", "jr", "sr", "vs", "inc", "ltd", "co",
    ]

    /// The token ends with ".", "!" or "?", and a "." does not close an abbreviation or initial.
    private static func endsSentence(_ token: String) -> Bool {
        guard let last = token.last, ".!?".contains(last) else { return false }
        guard last == "." else { return true }
        let word = token.trimmingCharacters(in: CharacterSet(charactersIn: ".!?\"')”’"))
            .drop { !$0.isLetter && !$0.isNumber }
        if word.contains(".") { return false } // "e.g.", "p.m."
        if word.count == 1, word.first?.isLetter == true { return false } // "J."
        return !abbreviations.contains(word.lowercased())
    }

    private static let ordinalWords: Set<String> = [
        "first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth",
        "eleventh", "twelfth", "thirteenth", "fourteenth", "fifteenth", "sixteenth", "seventeenth",
        "eighteenth", "nineteenth", "twentieth",
    ]

    /// "1st", "22nd", "10th".
    private static func isDigitOrdinal(_ normalized: String) -> Bool {
        let digits = normalized.prefix { $0.isASCII && $0.isNumber }
        return !digits.isEmpty && ["st", "nd", "rd", "th"].contains(String(normalized.dropFirst(digits.count)))
    }

    private static let numberWords: Set<String> = ordinalWords.union([
        "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
        "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen",
        "nineteen", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety",
        "hundred", "thousand", "million", "billion", "half", "dozen", "once", "twice",
    ])

    private static let leadingNumberPunctuation = CharacterSet(charactersIn: "\"'(“‘[")
    private static let trailingNumberPunctuation = CharacterSet(charactersIn: ".,!?;:)\"'”’]")

    private static func number(in token: String, normalized: String) -> String? {
        var trimmed = Substring(token)
        while let first = trimmed.unicodeScalars.first, leadingNumberPunctuation.contains(first) {
            trimmed = trimmed.dropFirst()
        }
        while let last = trimmed.unicodeScalars.last, trailingNumberPunctuation.contains(last) {
            trimmed = trimmed.dropLast()
        }
        if trimmed.contains(where: \.isNumber) { return trimmed.lowercased() }
        return numberWords.contains(normalized) ? normalized : nil
    }

    /// The size of each run of line breaks, in order ("a\n\nb\nc" → [2, 1]).
    static func lineBreaks(_ text: String) -> [Int] {
        var runs: [Int] = []
        var current = 0
        for character in text {
            if character.isNewline {
                current += 1
            } else if character != " ", character != "\t", current > 0 {
                runs.append(current)
                current = 0
            }
        }
        if current > 0 { runs.append(current) }
        return runs
    }

    private static let negationWords: Set<String> = [
        "not", "no", "never", "nothing", "nobody", "none", "nowhere", "neither", "nor", "cannot", "without",
    ]

    static func negations(_ words: [Word]) -> Set<String> {
        Set(words.map(\.normalized).filter { negationWords.contains($0) || $0.hasSuffix("n't") })
    }

    static func numbers(_ words: [Word]) -> Set<String> {
        Set(words.compactMap(\.number))
    }

    private static let commonWords: Set<String> = [
        "the", "a", "an", "i", "it", "this", "that", "we", "you", "he", "she", "they", "so", "and", "but",
        "or", "if", "then", "when", "what", "why", "how", "yes", "no", "okay", "ok", "well", "hey", "hi",
        "please", "thanks", "let's", "can", "could", "would", "should", "will", "my", "our", "your",
        "there", "here", "now", "just", "also", "maybe", "sure", "sorry", "great",
        // Discourse openers the cleanup may drop ("Actually, we…" → "We…").
        "actually", "yeah", "yep", "nope", "like", "right", "anyway", "anyways", "honestly", "basically",
        "literally", "alright", "all", "oh", "ah", "uhhuh", "um", "uh", "hmm", "look", "listen", "see",
        "totally", "seriously", "really", "obviously", "apparently", "frankly", "first", "second", "third",
        "finally", "plus", "besides",
    ]

    /// Capitalized words other than "I" and its contractions that don't start a sentence, plus
    /// sentence-initial ones that never appear lowercase elsewhere in the text and are not common
    /// sentence openers ("Priya called." but not "So we…").
    static func names(_ words: [Word]) -> [Word] {
        let lowercased = Set(words.filter { $0.raw.first?.isLowercase == true }.map(\.normalized))
        return words.filter { word in
            guard let first = word.raw.first, first.isUppercase, word.raw != "I", !word.raw.hasPrefix("I'")
            else { return false }
            return !word.startsSentence
                || !(lowercased.contains(word.normalized) || commonWords.contains(word.normalized))
        }
    }

    /// Longest repeated run of words treated as a restart.
    static let maxRestartWords = 4

    /// `words` with each restart collapsed to its last occurrence: a run of 1 to
    /// `maxRestartWords` words said again right after itself, ignoring case and punctuation (so
    /// commas between them don't matter), within one sentence and line ("We should, we should,
    /// we should go" → "we should go"; "Stop. Stop." stays). Longer runs are tried first.
    static func collapsingRestarts(_ words: [Word]) -> [Word] {
        var result = words
        var index = 0
        while index < result.count {
            var collapsed = false
            for length in stride(from: maxRestartWords, through: 1, by: -1) where index + 2 * length <= result.count {
                let first = result[index..<(index + length)].map(\.normalized)
                let second = result[(index + length)..<(index + 2 * length)].map(\.normalized)
                let sameSentence = !result[(index + 1)..<(index + 2 * length)].contains(where: \.startsSentence)
                if first == second, sameSentence {
                    result.removeSubrange(index..<(index + length))
                    collapsed = true
                    break
                }
            }
            if !collapsed { index += 1 }
        }
        return result
    }

    static func editDistance(_ a: [String], _ b: [String]) -> Int {
        guard !a.isEmpty else { return b.count }
        guard !b.isEmpty else { return a.count }
        var previous = Array(0...b.count)
        for (i, left) in a.enumerated() {
            var current = [i + 1] + Array(repeating: 0, count: b.count)
            for (j, right) in b.enumerated() {
                current[j + 1] = left == right
                    ? previous[j]
                    : 1 + min(previous[j], previous[j + 1], current[j])
            }
            previous = current
        }
        return previous[b.count]
    }
}
