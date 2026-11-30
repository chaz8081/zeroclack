import Foundation

/// Splits recognizer output into whitespace-delimited words, each timed by the audio ranges of
/// the text pieces its characters came from. Punctuation stays attached to its word, so joining
/// the words with single spaces reproduces the recognizer's text.
public enum TimedTokenizer {
    /// A run of recognizer text and the audio it covers (nil when the recognizer gave no time).
    public struct Piece: Sendable, Equatable {
        public var text: String
        public var span: TimeSpan?

        public init(text: String, span: TimeSpan?) {
            self.text = text
            self.span = span
        }
    }

    /// Words in order. A word with no timed characters gets a zero-length span at the end of the
    /// previous word, or at `fallback.start` for the first word.
    public static func words(from pieces: [Piece], fallback: TimeSpan) -> [TimedWord] {
        var words: [TimedWord] = []
        var text = ""
        var span: TimeSpan?

        func finishWord() {
            guard !text.isEmpty else { return }
            let anchor = words.last?.span.end ?? fallback.start
            words.append(TimedWord(text: text, span: span ?? TimeSpan(start: anchor, end: anchor)))
            text = ""
            span = nil
        }

        for piece in pieces {
            for character in piece.text {
                if character.isWhitespace {
                    finishWord()
                    continue
                }
                text.append(character)
                if let pieceSpan = piece.span {
                    span = span.map {
                        TimeSpan(start: min($0.start, pieceSpan.start), end: max($0.end, pieceSpan.end))
                    } ?? pieceSpan
                }
            }
        }
        finishWord()
        return words
    }
}
