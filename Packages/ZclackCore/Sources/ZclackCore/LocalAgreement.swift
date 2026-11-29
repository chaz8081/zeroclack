import Foundation

/// LocalAgreement-2: commit the longest common prefix of two consecutive hypotheses.
public struct LocalAgreement: Sendable {
    public private(set) var committed: [TimedWord] = []
    private var previous: [TimedWord] = []
    /// Words starting before `committedEnd - tolerance` are treated as already handled.
    public let tolerance: TimeInterval

    public init(tolerance: TimeInterval = 0.2) {
        self.tolerance = tolerance
    }

    public var committedEnd: TimeInterval { committed.last?.span.end ?? 0 }

    /// Feeds a fresh hypothesis (absolute timestamps). Returns newly committed words.
    public mutating func insert(_ hypothesis: [TimedWord]) -> [TimedWord] {
        let fresh = hypothesis.filter { $0.span.start >= committedEnd - tolerance }
        let current = removingCommittedOverlap(fresh)
        var n = 0
        while n < current.count, n < previous.count, Self.key(current[n]) == Self.key(previous[n]) {
            n += 1
        }
        let newly = Array(current.prefix(n))
        committed.append(contentsOf: newly)
        previous = Array(current.dropFirst(n))
        return newly
    }

    /// Commits whatever the last hypothesis still holds (end of session).
    public mutating func flush() -> [TimedWord] {
        let rest = previous
        committed.append(contentsOf: rest)
        previous = []
        return rest
    }

    /// Drops leading words that repeat the committed tail (1- to 5-gram match), only when the
    /// first fresh word starts within 1 s of `committedEnd`.
    private func removingCommittedOverlap(_ words: [TimedWord]) -> [TimedWord] {
        guard !committed.isEmpty, !words.isEmpty else { return words }
        // A repeat after a pause is real speech, not a re-decode of the committed tail.
        guard abs(words[0].span.start - committedEnd) < 1.0 else { return words }
        let maxN = min(5, committed.count, words.count)
        for n in stride(from: maxN, through: 1, by: -1) {
            if committed.suffix(n).map(Self.key) == words.prefix(n).map(Self.key) {
                return Array(words.dropFirst(n))
            }
        }
        return words
    }

    static func key(_ word: TimedWord) -> String {
        TextNormalizer.words(word.text).joined(separator: " ")
    }
}
