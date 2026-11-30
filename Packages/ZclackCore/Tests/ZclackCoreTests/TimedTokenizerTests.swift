import Testing
@testable import ZclackCore

@Suite struct TimedTokenizerTests {
    private func piece(_ text: String, _ start: Double? = nil, _ end: Double? = nil) -> TimedTokenizer.Piece {
        TimedTokenizer.Piece(text: text, span: start.map { TimeSpan(start: $0, end: end!) })
    }
    private let whole = TimeSpan(start: 0, end: 5)

    @Test func leadingSpacesSplitWordsAndPunctuationStaysAttached() {
        let words = TimedTokenizer.words(from: [piece("Hello", 0, 0.5), piece(" world", 0.5, 1.0), piece(".")], fallback: whole)
        #expect(words.map(\.text) == ["Hello", "world."])
        #expect(words[0].span == TimeSpan(start: 0, end: 0.5))
        #expect(words[1].span == TimeSpan(start: 0.5, end: 1.0))
    }

    @Test func wordSplitAcrossPiecesUnionsTheirSpans() {
        let words = TimedTokenizer.words(from: [piece("Hel", 0, 0.2), piece("lo", 0.2, 0.4), piece(" there", 0.5, 0.9)], fallback: whole)
        #expect(words.map(\.text) == ["Hello", "there"])
        #expect(words[0].span == TimeSpan(start: 0, end: 0.4))
    }

    @Test func wordsInOnePieceShareItsSpan() {
        let words = TimedTokenizer.words(from: [piece("good morning", 1, 2)], fallback: whole)
        #expect(words.map(\.span) == [TimeSpan(start: 1, end: 2), TimeSpan(start: 1, end: 2)])
    }

    @Test func untimedFirstWordAnchorsAtFallbackStart() {
        let words = TimedTokenizer.words(from: [piece("Um"), piece(" yes", 3, 3.4)], fallback: TimeSpan(start: 2.5, end: 4))
        #expect(words[0] == TimedWord(text: "Um", span: TimeSpan(start: 2.5, end: 2.5)))
        #expect(words[1].span == TimeSpan(start: 3, end: 3.4))
    }

    @Test func untimedLaterWordAnchorsAtPreviousWordEnd() {
        let words = TimedTokenizer.words(from: [piece("ok", 1, 1.3), piece(" then")], fallback: whole)
        #expect(words[1] == TimedWord(text: "then", span: TimeSpan(start: 1.3, end: 1.3)))
    }

    @Test func whitespaceOnlyGivesNoWords() {
        #expect(TimedTokenizer.words(from: [piece("  ", 0, 1), piece("\n")], fallback: whole).isEmpty)
    }

    @Test func joinedWordsReproduceTextWithCollapsedWhitespace() {
        let words = TimedTokenizer.words(from: [piece(" It's", 0, 0.3), piece("  3:30", 0.3, 0.8), piece(" p.m.", 0.8, 1.2)], fallback: whole)
        #expect(words.joinedText == "It's 3:30 p.m.")
    }
}
