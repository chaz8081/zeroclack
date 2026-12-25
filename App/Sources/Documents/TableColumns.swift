import Foundation

/// Shares a table's width among its columns, much as a browser does.
enum TableColumns {
    /// `narrowest` is what a column needs to keep its words whole, `widest` what it needs to
    /// keep every cell on one line. The result never adds up to more than `available`.
    static func widths(narrowest: [CGFloat], widest: [CGFloat], available: CGFloat) -> [CGFloat] {
        let most = widest.reduce(0, +)
        if most <= available { return widest }
        let least = narrowest.reduce(0, +)
        if least >= available { return narrowest.map { ($0 * available / max(least, 1)).rounded(.down) } }
        let share = (available - least) / (most - least)
        return zip(narrowest, widest).map { ($0 + ($1 - $0) * share).rounded(.down) }
    }
}
