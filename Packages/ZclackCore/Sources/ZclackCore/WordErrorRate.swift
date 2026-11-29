import Foundation

public struct WERResult: Sendable, Equatable, Codable {
    public var substitutions: Int
    public var deletions: Int
    public var insertions: Int
    public var referenceWords: Int

    public init(substitutions: Int = 0, deletions: Int = 0, insertions: Int = 0, referenceWords: Int = 0) {
        self.substitutions = substitutions
        self.deletions = deletions
        self.insertions = insertions
        self.referenceWords = referenceWords
    }

    public var errors: Int { substitutions + deletions + insertions }

    public var rate: Double {
        if referenceWords == 0 { return errors == 0 ? 0 : 1 }
        return Double(errors) / Double(referenceWords)
    }

    public static func + (a: WERResult, b: WERResult) -> WERResult {
        WERResult(
            substitutions: a.substitutions + b.substitutions,
            deletions: a.deletions + b.deletions,
            insertions: a.insertions + b.insertions,
            referenceWords: a.referenceWords + b.referenceWords
        )
    }
}

public enum WordErrorRate {
    public static func compute(reference: String, hypothesis: String) -> WERResult {
        align(reference: TextNormalizer.words(reference), hypothesis: TextNormalizer.words(hypothesis))
    }

    /// Levenshtein alignment over words, tracking the error breakdown.
    public static func align(reference r: [String], hypothesis h: [String]) -> WERResult {
        guard !r.isEmpty else { return WERResult(insertions: h.count, referenceWords: 0) }

        struct Cell { var cost: Int; var s: Int; var d: Int; var i: Int }
        var previous = (0...h.count).map { Cell(cost: $0, s: 0, d: 0, i: $0) }

        for row in 1...r.count {
            var current = [Cell(cost: row, s: 0, d: row, i: 0)]
            current.reserveCapacity(h.count + 1)
            for col in stride(from: 1, through: h.count, by: 1) {
                if r[row - 1] == h[col - 1] {
                    current.append(previous[col - 1])
                    continue
                }
                var sub = previous[col - 1]; sub.cost += 1; sub.s += 1
                var del = previous[col]; del.cost += 1; del.d += 1
                var ins = current[col - 1]; ins.cost += 1; ins.i += 1
                current.append([sub, del, ins].min { $0.cost < $1.cost }!)
            }
            previous = current
        }
        let cell = previous[h.count]
        return WERResult(substitutions: cell.s, deletions: cell.d, insertions: cell.i, referenceWords: r.count)
    }
}
