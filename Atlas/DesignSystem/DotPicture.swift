import Foundation

/// How dots show their meaning.
enum DisplayUse: Equatable, Sendable {
    case color
    /// Differentiate Without Color is on: the forms of gray, in color.
    case formAndColor
    case gray
    var usesForm: Bool { self != .color }
}

/// A picture made of dots on a square grid. Lit means it happened, a hint means it is usual or planned, and everything else is open.
struct DotPicture: Equatable, Sendable {
    struct Dot: Equatable, Sendable {
        /// The center, in steps of the grid.
        var x: Double
        var y: Double
        var tone: Tone
        /// How dark it is without color.
        var gray: Double
        /// The body answered. Without color it is a ring.
        var isBody = false
        /// What it belongs to, so a page can bring one part forward.
        var part = 0
        /// Its turn when new dots light one after another, from 0 to 1.
        var order = 0.0
        /// The way from the middle to the edge, for the wave.
        var reach = 0.0
        /// From 0 to 1.
        var lit = 0.0
        /// From 0 to 1.
        var hint = 0.0
    }

    var dots: [Dot]
    /// The size of the grid in steps. Dots sit half a step from its edges.
    var width: Double
    var height: Double
    var ratio: Double { width / height }

    static let empty = DotPicture(dots: [], width: 1, height: 1)

    /// The dot nearest to a place, at most a step and a half away.
    func dot(near x: Double, _ y: Double) -> Dot? {
        let found = dots.min { hypot($0.x - x, $0.y - y) < hypot($1.x - x, $1.y - y) }
        return found.flatMap { hypot($0.x - x, $0.y - y) < 1.6 ? $0 : nil }
    }

    func with(_ change: (inout Dot) -> Void) -> DotPicture {
        var copy = self
        for index in copy.dots.indices { change(&copy.dots[index]) }
        return copy
    }

    /// The same picture before anything happened, for loading and empty pages.
    var unlit: DotPicture { with { ($0.lit, $0.hint) = (0, 0) } }
}

/// Rectangles of dots: nights, sets, weeks, columns.
extension DotPicture {
    struct Cell: Equatable, Sendable {
        var role: DotRole
        var lit = 0.0
        var hint = 0.0
        var part = 0
        /// Replaces the tone that falls out of the place.
        var shade: Double?
        init(_ role: DotRole, lit: Double = 0, hint: Double = 0, part: Int = 0, shade: Double? = nil) {
            (self.role, self.lit, self.hint, self.part, self.shade) = (role, lit, hint, part, shade)
        }
    }

    /// One dot for each cell. Nil leaves the place empty.
    static func grid(columns: Int, rows: Int, palette: DotPalette, cell: (_ column: Int, _ row: Int) -> Cell?) -> DotPicture {
        var dots: [Dot] = []
        dots.reserveCapacity(columns * rows)
        for row in 0..<max(rows, 0) {
            for column in 0..<max(columns, 0) {
                guard let cell = cell(column, row) else { continue }
                // One soft light from the top left over the whole picture.
                let light = 0.5 - (Double(column) / Double(max(columns - 1, 1)) - 0.5) * 0.35 - (Double(row) / Double(max(rows - 1, 1)) - 0.5) * 0.45
                dots.append(Dot(x: Double(column) + 0.5, y: Double(row) + 0.5, tone: palette.tone(cell.role, cell.shade ?? 0.4 + 0.24 * light), gray: cell.role.gray, isBody: cell.role.isBody,
                                part: cell.part, order: (Double(column) + Double(row) / Double(max(rows, 1))) / Double(max(columns, 1)), reach: Double(column) / Double(max(columns, 1)), lit: cell.lit, hint: cell.hint))
            }
        }
        return DotPicture(dots: dots, width: Double(max(columns, 1)), height: Double(max(rows, 1)))
    }

    struct Column: Equatable, Sendable {
        /// The share of the height, from 0 to 1. Nil means unknown.
        var value: Double?
        var role: DotRole
        /// The normal range as shares of the height.
        var usual: ClosedRange<Double>?
        var part = 0
        init(_ value: Double?, _ role: DotRole, usual: ClosedRange<Double>? = nil, part: Int = 0) { (self.value, self.role, self.usual, self.part) = (value, role, usual, part) }
    }

    /// Columns that fill from the ground up, each `thick` dots wide with `gap` empty ones between them.
    static func columns(_ columns: [Column], rows: Int, thick: Int = 1, gap: Int = 0, palette: DotPalette) -> DotPicture {
        let step = thick + gap, count = max(columns.count * step - gap, 1)
        return grid(columns: count, rows: rows, palette: palette) { x, y in
            guard x % step < thick, columns.indices.contains(x / step) else { return nil }
            let column = columns[x / step], height = rows - y, share = (Double(height) - 0.5) / Double(rows)
            let filled = column.value.map { $0 > 0 ? max(1, Int((min($0, 1) * Double(rows)).rounded())) : 0 } ?? 0
            return Cell(column.role, lit: height <= filled ? 1 : 0, hint: column.usual?.contains(share) == true ? 1 : 0, part: column.part)
        }
    }

    /// One row that fills from the left, such as a share of a target.
    static func bar(_ value: Double, _ role: DotRole, dots: Int = 24, rows: Int = 2, usual: Double? = nil, palette: DotPalette) -> DotPicture {
        let filled = value > 0 ? max(1, Int((min(value, 1) * Double(dots)).rounded())) : 0
        return grid(columns: dots, rows: rows, palette: palette) { x, _ in Cell(role, lit: x < filled ? 1 : 0, hint: usual.map { Double(x) < $0 * Double(dots) } == true ? 1 : 0) }
    }
}
