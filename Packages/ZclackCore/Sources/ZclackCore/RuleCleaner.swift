import Foundation

/// Pass 3, deterministic part (spec §4.3, ADR-010). Spoken "new line" / "new paragraph" become
/// line breaks, filler words go, spacing and sentence capitals are fixed. Never lowercases,
/// never touches numbers or negations, and is idempotent. Leading and trailing line breaks are
/// kept (a stretch may start with "new line"); the caller trims the final text.
public enum RuleCleaner {
    /// - Parameter continuing: the text continues a sentence begun in earlier text, so its first
    ///   word keeps its case.
    public static func clean(_ text: String, continuing: Bool = false) -> String {
        var result = replaceSpokenLineBreaks(in: text)
        result = removeFillers(from: result)
        result = fixSpacing(result)
        result = capitalizeSentences(result, continuing: continuing)
        return capitalizePronounI(result)
    }

    // MARK: Spoken line breaks

    /// "new line" / "new paragraph" said as their own phrase: at the start of the text, or right
    /// after punctuation (where the recognizer heard a pause). Never inside a phrase ("a new line
    /// of products"). Sentence-ending punctuation and a colon before the break are kept; a comma
    /// or semicolon is dropped.
    static func replaceSpokenLineBreaks(in text: String) -> String {
        let regex = try! NSRegularExpression(
            pattern: #"(^|[.!?,;:])[ \t]*\bnew (paragraph|line)\b[.!?,;:]*[ \t]*"#,
            options: [.caseInsensitive, .anchorsMatchLines])
        let ns = text as NSString
        var result = ""
        var cursor = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            result += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            let before = ns.substring(with: match.range(at: 1))
            if !before.isEmpty, ".!?:".contains(before) { result += before }
            result += ns.substring(with: match.range(at: 2)).lowercased() == "paragraph" ? "\n\n" : "\n"
            cursor = match.range.location + match.range.length
        }
        result += ns.substring(from: cursor)
        return result
    }

    // MARK: Fillers

    /// "um", "uh", "erm", "hmm" (any length) as whole words, with the commas around them; not
    /// "uh-huh" or "umbrella". "you know" only as its own phrase: between commas, after sentence
    /// punctuation and followed by a comma, or closing a sentence.
    static func removeFillers(from text: String) -> String {
        var result = replace(
            #"(?:,[ \t]*)?(?<![\w'’-])(?:u+m+|u+h+m*|e+r+m+|h+m+)(?![\w'’-])(?:[ \t]*,)?[ \t]*"#,
            in: text, with: " ", options: [.caseInsensitive])
        result = replace(#",[ \t]*you know,[ \t]*"#, in: result, with: " ", options: [.caseInsensitive])
        result = replace(#"(^|[.;!?])[ \t]*you know,[ \t]*"#, in: result, with: "$1 ",
                         options: [.caseInsensitive, .anchorsMatchLines])
        result = replace(#",[ \t]*you know(?=[.!?]|$)"#, in: result, with: "",
                         options: [.caseInsensitive, .anchorsMatchLines])
        return result
    }

    // MARK: Spacing

    static func fixSpacing(_ text: String) -> String {
        var result = replace(#"[ \t]+"#, in: text, with: " ")
        result = replace(#" +([,.;:!?])"#, in: result, with: "$1")
        result = replace(#",(?:[ \t]*,)+"#, in: result, with: ",")
        result = replace(#",[ \t]*([.!?])"#, in: result, with: "$1")
        result = replace(#"([.!?])[ \t]+[.,](?![\w.])"#, in: result, with: "$1")
        result = replace(#"(?<![.])([.!?])\.(?![.])"#, in: result, with: "$1")
        result = replace(#"^[ \t,;:.]+"#, in: result, with: "", options: [.anchorsMatchLines])
        result = replace(#"[ \t]+$"#, in: result, with: "", options: [.anchorsMatchLines])
        result = replace(#"[ \t]*\n[ \t]*"#, in: result, with: "\n")
        result = replace(#"\n{3,}"#, in: result, with: "\n\n")
        result = replace(#"[ \t,;]+\z"#, in: result, with: "")
        return result.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
    }

    // MARK: Capitals

    private static let abbreviations: Set<String> = ["mr", "mrs", "ms", "dr", "st", "vs", "etc", "approx", "jr", "sr"]

    /// Uppercases the first letter of the text (unless `continuing`), after a line break, and
    /// after ". ", "! " or "? " that ends a sentence. Never lowercases.
    static func capitalizeSentences(_ text: String, continuing: Bool) -> String {
        var chars = Array(text)
        var capitalizeNext = !continuing
        for index in chars.indices {
            let character = chars[index]
            if capitalizeNext, character.isLetter {
                let upper = String(character).uppercased()
                if upper.count == 1 { chars[index] = Character(upper) }
                capitalizeNext = false
            } else if capitalizeNext, character.isNumber {
                capitalizeNext = false
            }
            if character == "\n" {
                capitalizeNext = true
            } else if "!?.".contains(character), endsSentence(chars, at: index) {
                capitalizeNext = true
            }
        }
        return String(chars)
    }

    /// Whitespace follows, and a "." does not close an abbreviation ("Dr.", "e.g.", "p.m.").
    private static func endsSentence(_ chars: [Character], at index: Int) -> Bool {
        guard index + 1 < chars.count, chars[index + 1].isWhitespace else { return false }
        guard chars[index] == "." else { return true }
        var start = index
        while start > 0, !chars[start - 1].isWhitespace { start -= 1 }
        let word = String(chars[start..<index])
        return !word.contains(".") && !abbreviations.contains(word.lowercased())
    }

    /// "i", "i'm", "i'll", "i've", "i'd" → "I…"; not "i.e." or "i" inside a word.
    static func capitalizePronounI(_ text: String) -> String {
        replace(#"(?<![\w'’.-])i(?![\w-]|\.\w)"#, in: text, with: "I", options: [])
    }

    private static func replace(
        _ pattern: String, in text: String, with template: String, options: NSRegularExpression.Options = []
    ) -> String {
        let regex = try! NSRegularExpression(pattern: pattern, options: options)
        return regex.stringByReplacingMatches(
            in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }
}
