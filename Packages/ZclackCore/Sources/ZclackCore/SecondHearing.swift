import Foundation

/// Checks what pass 2 wrote when it heard speech again together with what followed (ADR-020).
/// Now and then Parakeet leaves out a whole phrase of the longer audio, which it had written when
/// it heard that part alone (ADR-024).
enum SecondHearing {
    /// This many words gone in one place are a lost phrase. Fewer can be a correction.
    static let lostPhrase = 3

    /// Whether `text` still says what `parts` say, one after the other, give or take a few words.
    static func keepsTheWords(of parts: [String], in text: String) -> Bool {
        mostWordsLostInOnePlace(from: parts.flatMap(TextNormalizer.words), to: TextNormalizer.words(text)) < lostPhrase
    }

    /// Lines up the two texts with the fewest changes and finds the place where the most words
    /// went without others in their stead. A word that matches in between counts against it by
    /// one, so a "the" that happens to match does not split a lost sentence in two.
    static func mostWordsLostInOnePlace(from old: [String], to new: [String]) -> Int {
        // costs[i][j]: the fewest changes between the first i old and the first j new words.
        var costs = [Array(0...new.count)]
        for (i, word) in old.enumerated() {
            var row = [i + 1]
            for (j, other) in new.enumerated() {
                row.append(min(costs[i][j] + (word == other ? 0 : 1), costs[i][j + 1] + 1, row[j] + 1))
            }
            costs.append(row)
        }
        var (i, j) = (old.count, new.count)
        var (here, most) = (0, 0)
        while i > 0 || j > 0 {
            let cost = costs[i][j]
            if i > 0, j > 0, old[i - 1] == new[j - 1], cost == costs[i - 1][j - 1] {
                here -= 1
                (i, j) = (i - 1, j - 1)
            } else if i > 0, j > 0, cost == costs[i - 1][j - 1] + 1 {
                (i, j) = (i - 1, j - 1)
            } else if i > 0, cost == costs[i - 1][j] + 1 {
                here += 1
                i -= 1
            } else {
                here -= 1
                j -= 1
            }
            here = max(0, here)
            most = max(most, here)
        }
        return most
    }
}
