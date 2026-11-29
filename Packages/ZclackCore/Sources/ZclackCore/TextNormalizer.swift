import Foundation

/// Normalizes text for word error rate: lowercase, no punctuation, numbers spelled out.
/// Applied identically to references and hypotheses, so formatting differences are not errors.
public enum TextNormalizer {
    public static func words(_ text: String) -> [String] {
        var s = text.lowercased()
        s = s.replacingOccurrences(of: "\u{2019}", with: "'")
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
            guard !token.isEmpty else { continue }
            if let spelled = spellOut(token) {
                result.append(contentsOf: spelled)
            } else {
                result.append(token)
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
}
