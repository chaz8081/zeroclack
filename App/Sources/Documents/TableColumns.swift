import Foundation

/// Shares a table's width among its columns, much as a browser does.
enum TableColumns {
    /// `narrowest` is what a column needs to keep its words whole, `widest` what it needs to
    /// keep every cell on one line. The result never adds up to more than `available`.
    static func widths(narrowest: [CGFloat], widest: [CGFloat], available: CGFloat) -> [CGFloat] {
        let most = widest.reduce(0, +)
        if most <= available { return widest }
        let least = narrowest.reduce(0, +)
        if least >= available { return capped(narrowest, to: available) }
        let share = (available - least) / (most - least)
        return zip(narrowest, widest).map { ($0 + ($1 - $0) * share).rounded(.down) }
    }

    /// Narrows only the widest columns, so that a short column such as a date stays whole.
    private static func capped(_ widths: [CGFloat], to available: CGFloat) -> [CGFloat] {
        var rest = available
        var left = widths.count
        var limit = CGFloat.greatestFiniteMagnitude
        for width in widths.sorted() {
            if width * CGFloat(left) > rest {
                limit = (rest / CGFloat(left)).rounded(.down)
                break
            }
            rest -= width
            left -= 1
        }
        return widths.map { min($0, limit) }
    }
}
