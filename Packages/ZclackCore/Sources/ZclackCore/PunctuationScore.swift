import Foundation

/// A punctuation mark after a word, as the punctuation metric sees it.
public enum PunctuationMark: String, CaseIterable, Sendable, Codable, Comparable {
    case period = "."
    case comma = ","
    case question = "?"
    case exclamation = "!"
    /// ";", ":" or an ellipsis.
    case other = ";"

    /// Ends a sentence.
    public var endsSentence: Bool { self == .period || self == .question || self == .exclamation }

    public static func < (a: Self, b: Self) -> Bool {
        allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)!
    }
}

/// One word boundary where the hypothesis punctuates differently from the reference.
public struct PunctuationError: Sendable, Equatable {
    public enum Kind: String, CaseIterable, Sendable {
        /// The reference has a comma, the hypothesis nothing.
        case missingComma
        /// The hypothesis has a comma where the reference has nothing.
        case extraComma
        /// The hypothesis ends a sentence where the reference does not (no mark or a comma).
        case falseBreak
        /// The reference ends a sentence where the hypothesis does not (a run-on).
        case runOn
        /// A question mark missing, or one where the reference has none.
        case question
        /// Any other difference (".", "!", ";" or ":" swapped).
        case other
        /// The reference starts a sentence with a capital, the hypothesis with a lowercase
        /// letter. Reported, not counted in precision and recall.
        case lowercaseStart
    }

    public var kind: Kind
    public var reference: PunctuationMark?
    public var hypothesis: PunctuationMark?
    /// The boundary is where pass 2 cut the audio between two segments.
    public var atSeam: Bool
    /// A few words around the boundary, "‸" marking it.
    public var referenceExcerpt: String
    public var hypothesisExcerpt: String
}

/// Per-mark counts, summed over word boundaries.
public struct PunctuationCounts: Sendable, Equatable {
    public var truePositives: Int
    public var falsePositives: Int
    public var falseNegatives: Int

    public init(truePositives: Int = 0, falsePositives: Int = 0, falseNegatives: Int = 0) {
        self.truePositives = truePositives
        self.falsePositives = falsePositives
        self.falseNegatives = falseNegatives
    }

    /// 1 when nothing was predicted (no false positive possible).
    public var precision: Double {
        let predicted = truePositives + falsePositives
        return predicted == 0 ? 1 : Double(truePositives) / Double(predicted)
    }

    /// 1 when the reference has none of this mark.
    public var recall: Double {
        let actual = truePositives + falseNegatives
        return actual == 0 ? 1 : Double(truePositives) / Double(actual)
    }

    public var f1: Double {
        let (p, r) = (precision, recall)
        return p + r == 0 ? 0 : 2 * p * r / (p + r)
    }

    public static func + (a: Self, b: Self) -> Self {
        Self(truePositives: a.truePositives + b.truePositives,
             falsePositives: a.falsePositives + b.falsePositives,
             falseNegatives: a.falseNegatives + b.falseNegatives)
    }
}

public struct PunctuationResult: Sendable, Equatable {
    public var counts: [PunctuationMark: PunctuationCounts]
    public var errors: [PunctuationError]
    /// Segment seams that fell inside the reference (boundaries after a reference word).
    public var seams: Int

    public init(counts: [PunctuationMark: PunctuationCounts] = [:], errors: [PunctuationError] = [], seams: Int = 0) {
        self.counts = counts
        self.errors = errors
        self.seams = seams
    }

    /// All marks together (micro average).
    public var total: PunctuationCounts { counts.values.reduce(PunctuationCounts(), +) }

    public static func + (a: Self, b: Self) -> Self {
        Self(counts: a.counts.merging(b.counts, uniquingKeysWith: +), errors: a.errors + b.errors, seams: a.seams + b.seams)
    }
}

/// Punctuation metric for the spike: aligns reference and hypothesis words (normalized as for
/// WER, so "3:30" matches "three thirty") and compares the mark after each reference word.
///
/// - A boundary is the gap after a reference word. Its hypothesis mark is the mark after the
///   aligned hypothesis word and after any words inserted right after it; when several, the
///   strongest counts ("?" > "!" > "." > ";" > ","). A deleted reference word's mark moves to the
///   boundary before it if that has none, so a missed word does not count as a moved comma.
/// - Abbreviation periods ("Dr.", "e.g.", "p.m.") are not marks.
/// - Case is ignored except for `lowercaseStart`, which is reported but not scored.
public enum PunctuationScore {
    public static func compute(reference: String, hypothesis: String, referenceSeams: Set<Int> = []) -> PunctuationResult {
        let ref = Tokenized(reference)
        let hyp = Tokenized(hypothesis)
        let alignment = Alignment(ref.words.map(\.text), hyp.words.map(\.text))

        var refMarks = ref.words.map(\.mark)
        var hypMarks = [PunctuationMark?](repeating: nil, count: ref.words.count)
        var hypToken = [Int?](repeating: nil, count: ref.words.count)
        var pairedHyp = [Int?](repeating: nil, count: ref.words.count)
        var anchor = -1
        for op in alignment.ops {
            switch op {
            case .pair(let i, let j):
                anchor = i
                pairedHyp[i] = j
                hypMarks[i] = strongest(hypMarks[i], hyp.words[j].mark)
                hypToken[i] = hyp.words[j].token
            case .deletion(let i):
                if anchor >= 0, refMarks[anchor] == nil, let mark = refMarks[i] {
                    refMarks[anchor] = mark
                    refMarks[i] = nil
                }
            case .insertion(let j):
                guard anchor >= 0 else { continue }
                hypMarks[anchor] = strongest(hypMarks[anchor], hyp.words[j].mark)
                hypToken[anchor] = hyp.words[j].token
            }
        }

        var result = PunctuationResult(seams: referenceSeams.filter { ref.words.indices.contains($0) }.count)
        for i in ref.words.indices {
            let (r, h) = (refMarks[i], hypMarks[i])
            func error(_ kind: PunctuationError.Kind, at index: Int, token: Int?) -> PunctuationError {
                PunctuationError(
                    kind: kind, reference: kind == .lowercaseStart ? nil : r, hypothesis: kind == .lowercaseStart ? nil : h,
                    atSeam: referenceSeams.contains(index),
                    referenceExcerpt: ref.excerpt(after: ref.words[index].token),
                    hypothesisExcerpt: token.map { hyp.excerpt(after: $0) } ?? "")
            }
            // A lowercase sentence start belongs to the boundary before the word. After a run-on
            // (no sentence end in the hypothesis either) the lowercase word is right.
            let startsSentence = i == 0
                || (refMarks[i - 1]?.endsSentence == true && hypMarks[i - 1]?.endsSentence == true)
            if startsSentence, ref.words[i].capitalized, let j = pairedHyp[i], hyp.words[j].lowercase {
                result.errors.append(error(.lowercaseStart, at: max(0, i - 1), token: hyp.words[j].token - (i == 0 ? 0 : 1)))
            }
            if let r, r == h {
                result.counts[r, default: PunctuationCounts()].truePositives += 1
                continue
            }
            if let r { result.counts[r, default: PunctuationCounts()].falseNegatives += 1 }
            if let h { result.counts[h, default: PunctuationCounts()].falsePositives += 1 }
            guard r != nil || h != nil else { continue }
            result.errors.append(error(kind(reference: r, hypothesis: h), at: i, token: hypToken[i]))
        }
        return result
    }

    /// Reference word indices after which pass 2 cut between `segments` (whose joined text is
    /// the hypothesis), found by aligning the hypothesis with the reference.
    public static func referenceSeams(reference: String, segments: [String]) -> Set<Int> {
        let ref = Tokenized(reference)
        var seamWords: Set<Int> = []
        var hypWords: [String] = []
        for (index, segment) in segments.enumerated() {
            hypWords += Tokenized(segment).words.map(\.text)
            if index < segments.count - 1, !hypWords.isEmpty { seamWords.insert(hypWords.count - 1) }
        }
        var seams: Set<Int> = []
        var anchor = -1
        for op in Alignment(ref.words.map(\.text), hypWords).ops {
            switch op {
            case .pair(let i, let j):
                anchor = i
                if seamWords.contains(j) { seams.insert(i) }
            case .deletion: break
            case .insertion(let j):
                if anchor >= 0, seamWords.contains(j) { seams.insert(anchor) }
            }
        }
        return seams
    }

    static func kind(reference r: PunctuationMark?, hypothesis h: PunctuationMark?) -> PunctuationError.Kind {
        if r == .question || h == .question { return .question }
        switch (r, h) {
        case (.comma, nil): return .missingComma
        case (nil, .comma): return .extraComma
        default: break
        }
        let refEnds = r?.endsSentence ?? false
        let hypEnds = h?.endsSentence ?? false
        if hypEnds, !refEnds { return .falseBreak }
        if refEnds, !hypEnds { return .runOn }
        return .other
    }

    private static func strongest(_ a: PunctuationMark?, _ b: PunctuationMark?) -> PunctuationMark? {
        let rank: [PunctuationMark: Int] = [.question: 4, .exclamation: 3, .period: 2, .other: 1, .comma: 0]
        guard let a else { return b }
        guard let b else { return a }
        return rank[a]! >= rank[b]! ? a : b
    }

    /// Words with periods that are not sentence ends (compared lowercased, with the period).
    static let abbreviations: Set<String> = [
        "dr.", "mr.", "mrs.", "ms.", "st.", "vs.", "jr.", "sr.", "prof.", "e.g.", "i.e.", "a.m.", "p.m.", "no.",
    ]

    struct Word {
        var text: String
        var mark: PunctuationMark?
        /// Index of the whitespace token it came from.
        var token: Int
        var capitalized: Bool
        var lowercase: Bool
    }

    /// Text split into normalized words, each with the mark after it.
    struct Tokenized {
        var tokens: [String]
        var words: [Word] = []

        init(_ text: String) {
            tokens = text.split(whereSeparator: \.isWhitespace).map(String.init)
            for (index, token) in tokens.enumerated() {
                let mark = Self.trailingMark(token)
                let normalized = TextNormalizer.words(token)
                guard !normalized.isEmpty else {
                    // A punctuation-only token ("—", "?"): its mark goes to the word before.
                    if let mark, !words.isEmpty { words[words.count - 1].mark = strongest(words[words.count - 1].mark, mark) }
                    continue
                }
                let first = token.first { $0.isLetter }
                for (offset, word) in normalized.enumerated() {
                    words.append(Word(
                        text: word, mark: offset == normalized.count - 1 ? mark : nil, token: index,
                        capitalized: offset == 0 && first?.isUppercase == true,
                        lowercase: offset == 0 && first?.isLowercase == true))
                }
            }
        }

        static func trailingMark(_ token: String) -> PunctuationMark? {
            var core = Substring(token)
            while let last = core.last, "\"')]}”’".contains(last) { core.removeLast() }
            if core.hasSuffix("...") || core.hasSuffix("…") { return .other }
            guard let last = core.last else { return nil }
            switch last {
            case ".":
                return abbreviations.contains(core.lowercased()) ? nil : .period
            case ",": return .comma
            case "?": return .question
            case "!": return .exclamation
            case ";", ":": return .other
            default: return nil
            }
        }

        /// Up to 3 tokens up to `token`, "‸", and up to 3 tokens after it.
        func excerpt(after token: Int) -> String {
            guard tokens.indices.contains(token) else { return "" }
            let before = tokens[max(0, token - 2)...token].joined(separator: " ")
            let after = tokens[(token + 1)..<min(tokens.count, token + 4)].joined(separator: " ")
            return after.isEmpty ? before + " ‸" : before + " ‸ " + after
        }
    }

    /// Word-level Levenshtein alignment with a backtrace (pairs are matches or substitutions).
    struct Alignment {
        enum Op: Equatable {
            case pair(Int, Int)
            case deletion(Int)
            case insertion(Int)
        }

        var ops: [Op] = []

        init(_ r: [String], _ h: [String]) {
            var cost = [[Int]](repeating: [Int](repeating: 0, count: h.count + 1), count: r.count + 1)
            for i in 0...r.count { cost[i][0] = i }
            for j in 0...h.count { cost[0][j] = j }
            for i in stride(from: 1, through: r.count, by: 1) {
                for j in stride(from: 1, through: h.count, by: 1) {
                    let sub = cost[i - 1][j - 1] + (r[i - 1] == h[j - 1] ? 0 : 1)
                    cost[i][j] = min(sub, cost[i - 1][j] + 1, cost[i][j - 1] + 1)
                }
            }
            var (i, j) = (r.count, h.count)
            var reversed: [Op] = []
            while i > 0 || j > 0 {
                if i > 0, j > 0, cost[i][j] == cost[i - 1][j - 1] + (r[i - 1] == h[j - 1] ? 0 : 1) {
                    reversed.append(.pair(i - 1, j - 1))
                    (i, j) = (i - 1, j - 1)
                } else if i > 0, cost[i][j] == cost[i - 1][j] + 1 {
                    reversed.append(.deletion(i - 1))
                    i -= 1
                } else {
                    reversed.append(.insertion(j - 1))
                    j -= 1
                }
            }
            ops = reversed.reversed()
        }
    }
}
