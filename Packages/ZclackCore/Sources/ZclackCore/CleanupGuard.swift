import Foundation

/// Decides whether to accept AI cleanup output (spec §4.3, ADR-010 "Tidy"). Conservative: a
/// rejected candidate costs only the cleanup, never the user's words.
public enum CleanupGuard {
    public enum Verdict: Sendable, Equatable {
        case accepted
        case rejected(String)
    }

    public static func verdict(original: String, candidate: String, maxChangeRatio: Double) -> Verdict {
        let before = words(original)
        let after = words(candidate)
        if after.isEmpty, !before.isEmpty { return .rejected("empty output") }
        if Double(after.count) > Double(before.count) * 1.2 + 1 { return .rejected("added words") }
        let distance = editDistance(before.map(\.normalized), after.map(\.normalized))
        let ratio = Double(distance) / Double(max(1, before.count))
        if ratio > maxChangeRatio { return .rejected("changed \(Int((ratio * 100).rounded()))% of words") }
        if numbers(before) != numbers(after) { return .rejected("numbers changed") }
        if negations(before) != negations(after) { return .rejected("negation changed") }
        let afterRaw = Set(after.map(\.raw))
        for name in names(before).sorted() where !afterRaw.contains(name) {
            return .rejected("name dropped: \(name)")
        }
        let beforeNormalized = Set(before.map(\.normalized))
        for name in names(after).sorted() where !beforeNormalized.contains(name.lowercased()) {
            return .rejected("name added: \(name)")
        }
        return .accepted
    }

    struct Word {
        /// Punctuation trimmed from the edges, case kept, curly apostrophes made straight.
        var raw: String
        /// Lowercased letters, digits and apostrophes only.
        var normalized: String
        var startsSentence: Bool
    }

    static func words(_ text: String) -> [Word] {
        var result: [Word] = []
        var startsSentence = true
        for token in text.split(whereSeparator: \.isWhitespace).map(String.init) {
            let straight = token.replacingOccurrences(of: "’", with: "'")
            let raw = straight.trimmingCharacters(in: .punctuationCharacters.union(.symbols))
            let normalized = String(raw.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "'" })
            if !normalized.isEmpty {
                result.append(Word(raw: raw, normalized: normalized, startsSentence: startsSentence))
            }
            if let last = straight.last { startsSentence = ".!?".contains(last) }
        }
        return result
    }

    private static let negationWords: Set<String> = [
        "not", "no", "never", "nothing", "nobody", "none", "nowhere", "neither", "nor", "cannot", "without",
    ]

    static func negations(_ words: [Word]) -> Set<String> {
        Set(words.map(\.normalized).filter { negationWords.contains($0) || $0.hasSuffix("n't") })
    }

    static func numbers(_ words: [Word]) -> Set<String> {
        Set(words.map(\.normalized).filter { $0.contains(where: \.isNumber) })
    }

    /// Capitalized words that don't start a sentence, other than "I" and its contractions.
    static func names(_ words: [Word]) -> Set<String> {
        Set(words.filter { word in
            guard !word.startsSentence, let first = word.raw.first, first.isUppercase else { return false }
            return word.raw != "I" && !word.raw.hasPrefix("I'")
        }.map(\.raw))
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
