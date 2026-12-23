import Foundation

/// Words said again after a pause (ADR-021): "send the… the report" is transcribed as "send the
/// the report", and with a false sentence break as "restart the server. Server and check the
/// logs." One copy goes. English doubles words on purpose too ("had had", "very, very", "I called
/// Sam. Sam said no."), so only repeats that cannot be meant are dropped; the rest is left to the
/// model.
enum RepeatedWords {
    /// Longest repeat, in words ("I want to I want to go").
    static let maxWords = 4

    /// Cannot end a sentence, so the same word after a period is no new sentence.
    private static let neverEndASentence: Set<String> = [
        "the", "a", "an", "my", "your", "our", "their", "and", "but", "or", "because",
        "i'm", "i've", "i'll", "i'd", "we're", "we've", "we'll", "they're", "it's", "there's",
    ]
    /// Never doubled inside a sentence, but can end one ("So do we. We…", "Sam and I. I…").
    private static let pronouns: Set<String> = ["i", "we", "they", "he", "she"]
    /// A pronoun after one of these can end a clause: "neither do I, I think".
    private static let beforeAClosingPronoun: Set<String> = [
        "and", "or", "nor", "than", "as", "do", "does", "did", "can", "could", "will", "would", "should",
        "am", "are", "is", "was", "were", "have", "has", "had",
    ]
    /// Never doubled without a mark between; with one they can be meant ("I'd love to, to be
    /// honest"). Not "in" or "on" ("log in in the morning").
    private static let neverDoubled: Set<String> = [
        "to", "of", "for", "with", "from", "at", "into", "could", "would", "should", "if",
    ]
    private static let determiners: Set<String> = ["the", "a", "an", "my", "your", "our", "their", "his", "her"]
    /// After a repeated noun, these go on with the sentence from before the pause.
    private static let continuations: Set<String> = [
        "and", "or", "but", "so", "for", "to", "with", "of", "in", "on", "at", "from", "by",
        "that", "because", "before", "after", "when", "until", "if",
    ]

    /// `text` without the second copy of each repeat, line by line. The mark between the copies
    /// goes with it: "the server. Server and check" → "the server and check".
    static func dropping(in text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            var tokens = line.split(separator: " ", omittingEmptySubsequences: false)
            var changed = false
            var index = 1
            while index < tokens.count {
                if let count = repeatLength(in: tokens, at: index) {
                    merge(&tokens, at: index, count: count)
                    changed = true
                    // The words before may now repeat as well ("the the the").
                    index = max(1, index - maxWords)
                } else {
                    index += 1
                }
            }
            return changed ? tokens.joined(separator: " ") : String(line)
        }.joined(separator: "\n")
    }

    /// The same between the end of `left` and the start of `right` (two segments). nil when the
    /// seam stays as it is; else `left` without its final mark and `right` without the repeat.
    static func droppingAtSeam(left: String, right: String) -> (left: String, right: String)? {
        // Every snapshot asks at every seam, so stop early: a repeat starts with the same letter as
        // one of the last words. Only those matter; `left` may be the whole text so far.
        guard let initial = right.utf8.first, initial != UInt8(ascii: "\n") else { return nil }
        let bytes = left.utf8
        var end = bytes.endIndex
        while end > bytes.startIndex, isBlank(bytes[bytes.index(before: end)]) { end = bytes.index(before: end) }
        var start = end
        var spaces = 0
        var mayRepeat = false
        while start > bytes.startIndex {
            let before = bytes.index(before: start)
            let isEdge = isBlank(bytes[before]) || bytes[before] == UInt8(ascii: "\n")
            if isEdge, start < end {
                if spaces < maxWords, sameLetter(bytes[start], initial) { mayRepeat = true }
                spaces += 1
                if spaces == maxWords, !mayRepeat { return nil }
            }
            if bytes[before] == UInt8(ascii: "\n") || spaces > maxWords + 3 { break }
            start = before
        }
        if start == bytes.startIndex, start < end, spaces < maxWords, sameLetter(bytes[start], initial) { mayRepeat = true }
        guard mayRepeat else { return nil }

        let line = right.prefix { $0 != "\n" }
        var tokens = left[start..<end].split(separator: " ")
        let seam = tokens.count
        tokens += line.split(separator: " ")
        guard seam > 0, let count = repeatLength(in: tokens, at: seam) else { return nil }
        merge(&tokens, at: seam, count: count)
        return (left[..<start] + tokens[..<seam].joined(separator: " "),
                tokens[seam...].joined(separator: " ") + right[line.endIndex...])
    }

    private static func isBlank(_ byte: UInt8) -> Bool { byte == UInt8(ascii: " ") || byte == UInt8(ascii: "\t") }

    /// Without case for ASCII letters; every word the rule drops starts with one or is compared
    /// again in full.
    private static func sameLetter(_ one: UInt8, _ two: UInt8) -> Bool { one | 0x20 == two | 0x20 }

    /// How many words starting at `index` repeat the words right before it and can go; nil: none.
    /// The sentence must go on after them.
    static func repeatLength(in tokens: [Substring], at index: Int) -> Int? {
        for count in stride(from: min(maxWords, index, tokens.count - index - 1), through: 1, by: -1) {
            let first = tokens[(index - count)..<index].map { RuleCleaner.seamComparable($0) }
            let second = tokens[index..<(index + count)].map { RuleCleaner.seamComparable($0) }
            guard !first.contains(""), first.map({ $0.lowercased() }) == second.map({ $0.lowercased() }),
                  canGo(first, second, in: tokens, at: index)
            else { continue }
            return count
        }
        return nil
    }

    private static func canGo(_ first: [String], _ second: [String], in tokens: [Substring], at index: Int) -> Bool {
        let count = first.count
        // Marks only between the copies and after the second one.
        for offset in 0..<count {
            let one = tokens[index - count + offset].replacingOccurrences(of: "’", with: "'")
            let two = tokens[index + offset].replacingOccurrences(of: "’", with: "'")
            guard one.hasPrefix(first[offset]), two.hasPrefix(second[offset]),
                  offset == count - 1 || (one == first[offset] && two == second[offset])
            else { return false }
        }
        let mark = String(tokens[index - 1].replacingOccurrences(of: "’", with: "'").dropFirst(first[count - 1].count))
        let after = tokens[index + count - 1].replacingOccurrences(of: "’", with: "'").dropFirst(second[count - 1].count)
        guard ["", ",", ".", "...", "…", "-", "—"].contains(mark), after.isEmpty || after == ",",
              tokens[index + count].contains(where: { $0.isLetter || $0.isNumber })
        else { return false }
        // Capitals inside a sentence are a name ("plan A", "The The"); a new sentence has one.
        for (offset, word) in second.enumerated() where word != word.lowercased() {
            let isI = word == "I" || word.hasPrefix("I'")
            guard isI || word == first[offset] && offset > 0 || (offset == 0 && mark == ".") else { return false }
        }
        if let word = first.last, word == "A" { return false }

        let last = first[count - 1].lowercased()
        let previous = index - count > 0 ? RuleCleaner.seamComparable(tokens[index - count - 1]).lowercased() : ""
        if neverEndASentence.contains(last) { return true }
        if pronouns.contains(last) {
            return mark != "." && !beforeAClosingPronoun.contains(count > 1 ? first[count - 2].lowercased() : previous)
        }
        if neverDoubled.contains(last) { return mark.isEmpty || (count > 1 && mark == ",") }
        guard count == 1 else { return false }
        return repeatsNoun(last, mark: mark, in: tokens, at: index) || repeatsIs(last, in: tokens, at: index)
    }

    /// "the server. Server and check", "the new report report for Sam": a noun that had an article
    /// comes again without one, and the next word goes on with the sentence. Not plurals, which
    /// need no article ("I fixed the tests. Tests for the API are next.").
    private static func repeatsNoun(_ word: String, mark: String, in tokens: [Substring], at index: Int) -> Bool {
        guard word.count >= 3, word.allSatisfy(\.isLetter), !word.hasSuffix("s") || word.hasSuffix("ss"),
              tokens[index - 1].first?.isLowercase == true, !tokens[index].hasSuffix(","),
              continuations.contains(RuleCleaner.seamComparable(tokens[index + 1]).lowercased())
        else { return false }
        // The article is right before the noun, or before one adjective, in the same sentence.
        for distance in 2...3 where index - distance >= 0 {
            let token = tokens[index - distance]
            if determiners.contains(token.lowercased()) { return true }
            if !token.allSatisfy({ $0.isLetter || $0 == "-" }) { return false }
        }
        return false
    }

    /// "The problem is. Is that the build fails": a sentence that is only "The … is" is unfinished.
    private static func repeatsIs(_ word: String, in tokens: [Substring], at index: Int) -> Bool {
        guard word == "is" || word == "was", index >= 3 else { return false }
        for start in [index - 3, index - 4] where start >= 0 {
            guard ["The", "My", "Our", "Your", "Their"].contains(tokens[start]) else { continue }
            let between = tokens[(start + 1)..<(index - 1)]
            let opens = start == 0 || tokens[start - 1].last.map { ".!?".contains($0) } == true
            return opens && between.allSatisfy { $0.allSatisfy(\.isLetter) }
        }
        return false
    }

    /// Removes the second copy; the first one gets the mark that followed the second.
    private static func merge(_ tokens: inout [Substring], at index: Int, count: Int) {
        let marks = CharacterSet(charactersIn: ",.…-—")
        let word = tokens[index - 1].trimmingCharacters(in: marks)
        let mark = tokens[index + count - 1].hasSuffix(",") ? "," : ""
        tokens[index - 1] = Substring(word + mark)
        tokens.removeSubrange(index..<(index + count))
    }
}
