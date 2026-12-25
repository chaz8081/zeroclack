import Foundation

/// Puts back phrases that pass 2 skipped and pass 1 heard (ADR-026). Pass 2's text takes the place
/// of pass 1's, and Parakeet now and then leaves a whole phrase out of the middle or the end of a
/// segment without a trace.
enum SkippedPhrases {
    /// This many words gone in one place are a skipped phrase. With fewer, pass 2 is trusted: it
    /// also leaves out fillers and slips on purpose.
    static let minimumWords = 3

    /// `text` (pass 2) with the phrases put back that only `heard` has: pass 1's final words for
    /// the same audio. Unchanged when nothing is missing.
    static func restored(in text: String, from heard: [String]) -> String {
        guard heard.count >= minimumWords else { return text }
        let tokens = text.split(whereSeparator: \.isWhitespace).map(String.init)
        let old = Spoken(heard)
        let new = Spoken(tokens)
        let gaps = WordAlignment.gaps(from: old.words, to: new.words, atLeast: minimumWords)
            .filter { !isRestart(old.words[$0.old], after: new.words[..<$0.new.lowerBound], before: new.words[$0.new.upperBound...]) }
            .map { Gap(old: old.tokens(for: $0.old), new: new.tokens(for: $0.new)) }
            .filter { isSkipped(Array(heard[$0.old]), leaving: Array(tokens[$0.new])) }
        guard !gaps.isEmpty else { return text }

        var result = tokens
        for gap in gaps.reversed() {
            var phrase = Array(heard[gap.old])
            var before = Array(result[..<gap.new.lowerBound])
            // The phrase starts a sentence when either pass ended one before it.
            if let last = before.last, !RuleCleaner.endsSentence(last), gap.old.lowerBound > 0,
               let mark = heard[gap.old.lowerBound - 1].last, ".?!".contains(mark)
            {
                before[before.count - 1] = last.trimmingCharacters(in: CharacterSet(charactersIn: ",;:")) + String(mark)
            }
            if before.last.map(RuleCleaner.endsSentence) ?? true { phrase[0] = TranscriptMerger.capitalizingFirst(phrase[0]) }
            // What follows starts a sentence only if the phrase ended one.
            var after = Array(result[gap.new.upperBound...])
            if let next = after.first, let last = phrase.last {
                if RuleCleaner.endsSentence(last) {
                    after[0] = TranscriptMerger.capitalizingFirst(next)
                } else if gap.old.upperBound < heard.count, heard[gap.old.upperBound].first?.isLowercase == true {
                    after[0] = next.prefix(1).lowercased() + next.dropFirst()
                }
            }
            result = before + phrase + after
        }
        return result.joined(separator: " ")
    }

    private struct Gap {
        var old: Range<Int>
        var new: Range<Int>
    }

    /// Whether `phrase` is a false start ("I want to go, I want to drive") or said twice: pass 2
    /// leaves those out, and rightly.
    private static func isRestart(
        _ phrase: ArraySlice<String>, after before: ArraySlice<String>, before after: ArraySlice<String>
    ) -> Bool {
        phrase.prefix(2) == after.prefix(2) || before.suffix(phrase.count) == phrase
    }

    /// Whether `phrase` was really skipped, and is not only written shorter ("one two three four"
    /// and "1234", "w w w dot" and "www.") or made of fillers.
    private static func isSkipped(_ phrase: [String], leaving rest: [String]) -> Bool {
        guard !rest.contains(where: { $0.contains(where: \.isNumber) }) else { return false }
        // Fillers, which the rules would take out again.
        let cleaned = RuleCleaner.clean(phrase.joined(separator: " "))
        guard TextNormalizer.words(cleaned).count - Spoken(rest).words.count >= minimumWords else { return false }
        return letters(rest) * 2 <= letters(phrase)
    }

    private static func letters(_ tokens: [String]) -> Int {
        tokens.reduce(0) { $0 + $1.count { $0.isLetter || $0.isNumber } }
    }

    /// Tokens as spoken words, with the token each word came from.
    private struct Spoken {
        var words: [String] = []
        private var token: [Int] = []
        private let count: Int

        init(_ tokens: [String]) {
            count = tokens.count
            for (index, text) in tokens.enumerated() {
                for word in TextNormalizer.words(text) {
                    words.append(word)
                    token.append(index)
                }
            }
        }

        func tokens(for range: Range<Int>) -> Range<Int> {
            let start = range.lowerBound < token.count ? token[range.lowerBound] : count
            return start..<(range.isEmpty ? start : token[range.upperBound - 1] + 1)
        }
    }
}
