/// Lines up two hearings of the same speech, to find words that one of them left out.
public enum WordAlignment {
    /// A place where the new words lack some of the old ones.
    public struct Gap: Equatable, Sendable {
        /// The words there, up to the nearest words on both sides that match.
        public var old: Range<Int>
        public var new: Range<Int>
        /// How many old words went without others in their stead.
        public var lost: Int
    }

    private enum Step { case match, replace, remove, insert }

    /// The gaps of at least `minimum` words, in order. A word that matches inside a gap counts
    /// against it by one, so a "the" that happens to match does not split a lost sentence in two.
    public static func gaps(from old: [String], to new: [String], atLeast minimum: Int) -> [Gap] {
        let steps = steps(from: old, to: new)
        var gaps: [Gap] = []
        var index = 0
        while index < steps.count {
            guard steps[index] == .remove else { index += 1; continue }
            // Follow the removals for as long as they outnumber matches and insertions.
            var (here, most, last, next) = (0, 0, index, index)
            while next < steps.count {
                switch steps[next] {
                case .remove: here += 1
                case .match, .insert: here -= 1
                case .replace: break
                }
                if here <= 0 { break }
                if here > most { (most, last) = (here, next) }
                next += 1
            }
            if most >= minimum {
                var first = index
                while first > 0, steps[first - 1] != .match { first -= 1 }
                while last + 1 < steps.count, steps[last + 1] != .match { last += 1 }
                let start = position(before: first, in: steps)
                let end = position(before: last + 1, in: steps)
                gaps.append(Gap(old: start.old..<end.old, new: start.new..<end.new, lost: most))
            }
            index = max(last, index) + 1
        }
        return gaps
    }

    /// The most words lost in one place.
    public static func mostWordsLost(from old: [String], to new: [String]) -> Int {
        gaps(from: old, to: new, atLeast: 1).map(\.lost).max() ?? 0
    }

    private static func position(before index: Int, in steps: [Step]) -> (old: Int, new: Int) {
        (steps[..<index].count { $0 != .insert }, steps[..<index].count { $0 != .remove })
    }

    /// The fewest changes that turn `old` into `new`, in order.
    private static func steps(from old: [String], to new: [String]) -> [Step] {
        // costs[i][j]: the fewest changes between the first i old and the first j new words.
        var costs = [Array(0...new.count)]
        costs.reserveCapacity(old.count + 1)
        for (i, word) in old.enumerated() {
            var row = [i + 1]
            row.reserveCapacity(new.count + 1)
            for (j, other) in new.enumerated() {
                row.append(min(costs[i][j] + (word == other ? 0 : 1), costs[i][j + 1] + 1, row[j] + 1))
            }
            costs.append(row)
        }
        var (i, j) = (old.count, new.count)
        var steps: [Step] = []
        while i > 0 || j > 0 {
            let cost = costs[i][j]
            if i > 0, j > 0, old[i - 1] == new[j - 1], cost == costs[i - 1][j - 1] {
                steps.append(.match)
                (i, j) = (i - 1, j - 1)
            } else if i > 0, j > 0, cost == costs[i - 1][j - 1] + 1 {
                steps.append(.replace)
                (i, j) = (i - 1, j - 1)
            } else if i > 0, cost == costs[i - 1][j] + 1 {
                steps.append(.remove)
                i -= 1
            } else {
                steps.append(.insert)
                j -= 1
            }
        }
        return steps.reversed()
    }
}
