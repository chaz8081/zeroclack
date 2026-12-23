import Foundation

/// Joins a dictation to the one pasted just before it, at the same cursor (ADR-019, a trial):
/// "First one." and "Second one." become "First one. Second one." Only the ending of the earlier
/// text is needed, so that is all the app remembers of it.
public enum DictationJoin {
    /// How the earlier text ended.
    public enum Ending: Sendable, Equatable {
        /// With ".", "!", "?", "…" or ":" (closing quotes and brackets may follow).
        case sentence
        /// In the middle of a sentence: a word, a comma, a dash.
        case midSentence
        /// With a space, a line break, or a mark that text follows directly, such as "(".
        case open
    }

    public static func ending(of text: String) -> Ending {
        guard let last = text.last, !last.isWhitespace, !openers.contains(last) else { return .open }
        guard let mark = text.last(where: { !closers.contains($0) }), !mark.isWhitespace, !openers.contains(mark)
        else { return .sentence } // only quotes or brackets: leave the capital alone
        return ".!?…:".contains(mark) ? .sentence : .midSentence
    }

    /// `text` as it should be pasted right after text that ended with `ending`: with a space
    /// before it, and in the middle of a sentence without the capital of its first word. Only
    /// words that are never names lose their capital: a wrong "sam" is worse than a wrong "Went".
    public static func joined(_ text: String, after ending: Ending) -> String {
        guard ending != .open, let first = text.first, !first.isWhitespace, !",.;:!?…)]\u{201D}".contains(first)
        else { return text }
        return " " + (ending == .midSentence ? lowercasingFirstWord(text) : text)
    }

    private static let openers: Set<Character> = ["(", "[", "{", "\u{201C}", "\u{2018}", "/"]
    private static let closers: Set<Character> = [")", "]", "}", "\u{201D}", "\u{2019}", "\"", "'"]

    /// Not "I" and its forms, nor "will", "may" and "mark", which are names too.
    static let lowercasedWords: Set<String> = [
        "a", "an", "the", "this", "that", "these", "those", "my", "your", "our", "his", "her", "its", "their",
        "you", "he", "she", "it", "we", "they", "it's", "that's", "we're", "you're", "they're", "there", "there's",
        "and", "but", "or", "nor", "so", "because", "if", "when", "while", "although", "unless", "until", "since",
        "then", "than", "as", "to", "of", "in", "on", "at", "for", "with", "without", "from", "by", "into", "onto",
        "about", "after", "before", "between", "during", "over", "under", "through",
        "is", "are", "was", "were", "be", "been", "has", "have", "had", "do", "does", "did", "can", "could", "would",
        "should", "might", "must", "not", "don't", "doesn't", "didn't", "can't", "won't", "isn't", "aren't",
        "what", "which", "who", "where", "how", "why", "also", "just", "maybe", "probably", "instead", "especially",
    ]

    private static func lowercasingFirstWord(_ text: String) -> String {
        let word = text.prefix { $0.isLetter || $0 == "'" || $0 == "\u{2019}" }
        guard let first = word.first, first.isUppercase, word.dropFirst().allSatisfy({ !$0.isUppercase }),
              // "The-", "It.com": part of something longer.
              text.dropFirst(word.count).first.map({ $0.isWhitespace || ",.;:!?…".contains($0) }) ?? true,
              lowercasedWords.contains(word.lowercased().replacingOccurrences(of: "\u{2019}", with: "'"))
        else { return text }
        return first.lowercased() + text.dropFirst()
    }
}
