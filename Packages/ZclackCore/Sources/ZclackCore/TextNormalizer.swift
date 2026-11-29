import Foundation

/// Normalizes text for word error rate: lowercase, no punctuation, numbers spelled out.
/// Applied identically to references and hypotheses, so formatting differences are not errors.
///
/// Limitation: years are not special-cased. "2027" is cardinal ("two thousand twenty seven"),
/// so it matches only when both sides use digits; a spoken "twenty twenty seven" will not match.
public enum TextNormalizer {
    public static func words(_ text: String) -> [String] {
        var s = text.lowercased()
        s = s.replacingOccurrences(of: "\u{2019}", with: "'")
        s = normalizeMeridiem(s)
        s = normalizeTitles(s)
        s = normalizeCurrency(s)
        s = normalizeTimes(s)
        s = normalizeOrdinals(s)
        s = s.replacingOccurrences(of: "%", with: " percent ")
        s = s.replacingOccurrences(of: "&", with: " and ")
        s = s.replacingOccurrences(of: #"(?<=\d),(?=\d{3})"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(?<=\d)\.(?=\d)"#, with: " point ", options: .regularExpression)
        s = s.replacingOccurrences(of: "-", with: " ")
        s = s.replacingOccurrences(of: "\u{2014}", with: " ")
        s = s.replacingOccurrences(of: "\u{2013}", with: " ")
        s = s.replacingOccurrences(of: "/", with: " ")

        var result: [String] = []
        for raw in s.split(whereSeparator: \.isWhitespace) {
            let token = clean(String(raw))
            // A standalone "o'clock" is redundant ("ten o'clock" == "10:00").
            guard !token.isEmpty, token != "o'clock" else { continue }
            for piece in splitLetterDigit(token) {
                result.append(contentsOf: spellOut(piece) ?? [piece])
            }
        }
        return result
    }

    /// Keeps letters, digits, and apostrophes inside words.
    static func clean(_ token: String) -> String {
        let kept = token.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == "'" }
        var out = String(String.UnicodeScalarView(kept))
        while out.hasPrefix("'") { out.removeFirst() }
        while out.hasSuffix("'") { out.removeLast() }
        return out
    }

    /// "23" -> ["twenty", "three"]. Returns nil for non-integer tokens.
    static func spellOut(_ token: String) -> [String]? {
        guard token.allSatisfy({ $0.isASCII && $0.isNumber }), let value = Int(token) else { return nil }
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.numberStyle = .spellOut
        guard let spelled = formatter.string(from: NSNumber(value: value)) else { return nil }
        return spelled.replacingOccurrences(of: "-", with: " ").split(separator: " ").map(String.init)
    }

    // MARK: - Rewrite rules (applied to the lowercased string, before tokenization)

    /// Rewrites every match of `pattern` using `transform`, which receives the capture groups
    /// (index 0 is the whole match).
    private static func replace(_ s: String, pattern: String, _ transform: ([String]) -> String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return s }
        let ns = s as NSString
        var out = ""
        var last = 0
        for m in regex.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let groups = (0..<m.numberOfRanges).map { i -> String in
                let r = m.range(at: i)
                return r.location == NSNotFound ? "" : ns.substring(with: r)
            }
            out += transform(groups)
            last = m.range.location + m.range.length
        }
        return out + ns.substring(from: last)
    }

    /// "a.m." / "p.m." -> "am" / "pm".
    private static func normalizeMeridiem(_ s: String) -> String {
        replace(s, pattern: #"\b([ap])\.m\."#) { $0[1] + "m" }
    }

    /// "dr." -> "doctor", "mr." -> "mister", "mrs." -> "missus", "ms." -> "miz".
    private static func normalizeTitles(_ s: String) -> String {
        let spoken = ["dr": "doctor", "mr": "mister", "mrs": "missus", "ms": "miz"]
        return replace(s, pattern: #"\b(dr|mrs|mr|ms)\."#) { " " + (spoken[$0[1]] ?? $0[1]) + " " }
    }

    /// "$2,450" -> "2,450 dollars"; a "dollars" word already following is absorbed, not doubled.
    private static func normalizeCurrency(_ s: String) -> String {
        replace(s, pattern: #"\$(\d[\d,]*(?:\.\d+)?)(\s+dollars\b)?"#) { " " + $0[1] + " dollars " }
    }

    /// "3:30" -> "3 30", "8:05" -> "8 oh 5", "10:00" -> "10" (zero minutes dropped).
    private static func normalizeTimes(_ s: String) -> String {
        replace(s, pattern: #"\b(\d{1,2}):(\d{2})\b"#) { g in
            let minutes = Int(g[2]) ?? 0
            if minutes == 0 { return g[1] }
            return minutes < 10 ? "\(g[1]) oh \(minutes)" : "\(g[1]) \(minutes)"
        }
    }

    /// "18th" -> "eighteenth": spell the cardinal, then convert its last word.
    private static func normalizeOrdinals(_ s: String) -> String {
        replace(s, pattern: #"\b(\d+)(?:st|nd|rd|th)\b"#) { g in
            guard var words = spellOut(g[1]), let last = words.last else { return g[0] }
            words[words.count - 1] = ordinalWord(last)
            return " " + words.joined(separator: " ") + " "
        }
    }

    /// "one" -> "first", "twenty" -> "twentieth", "four" -> "fourth".
    private static func ordinalWord(_ cardinal: String) -> String {
        let irregular = ["one": "first", "two": "second", "three": "third", "five": "fifth",
                         "eight": "eighth", "nine": "ninth", "twelve": "twelfth"]
        if let w = irregular[cardinal] { return w }
        if cardinal.hasSuffix("y") { return String(cardinal.dropLast()) + "ieth" }
        return cardinal + "th"
    }

    /// "argon2" -> ["argon", "2"], "mp3" -> ["mp", "3"]; tokens without a boundary pass through.
    private static func splitLetterDigit(_ token: String) -> [String] {
        let spaced = token.replacingOccurrences(
            of: #"(?<=[^\d'])(?=\d)|(?<=\d)(?=[^\d'])"#, with: " ", options: .regularExpression)
        return spaced.split(separator: " ").map(String.init)
    }
}
