import Foundation

extension DotPicture {
    static let trendLength = 14

    /// The best set of each session as a column, the newest on the right. The best one is warm. The scale starts just under the lowest session, so a small gain shows.
    static func trend(_ values: [Double], role: DotRole = .training, rows: Int = 9, palette: DotPalette) -> DotPicture {
        let shown = Array(values.suffix(trendLength)), best = shown.count > 1 ? values.max() : nil, low = shown.min() ?? 0, high = shown.max() ?? 1
        let room = max(high - low, high * 0.05, 0.001), empty = trendLength - shown.count
        return columns(shown.enumerated().map { index, value in Column(0.35 + 0.65 * (value - low) / room, value == best ? .breathing : role, part: index + 1) } + Array(repeating: Column(nil, role), count: empty),
                       rows: rows, thick: 2, gap: 1, palette: palette)
    }

    /// The big three side by side. A lift without an estimate stays open.
    static func three(_ kg: [Double?], palette: DotPalette) -> DotPicture {
        let most = max(kg.compactMap(\.self).max() ?? 1, 1)
        return columns(kg.map { Column($0.map { $0 / most }, .training) }, rows: 9, thick: 8, gap: 2, palette: palette)
    }
}
