import SwiftUI

/// A name under one part of a dot picture. `start` is where the part begins, from 0 at the leading edge to 1.
nonisolated struct PictureLabel: Equatable {
    let text: String
    let start: Double
}

/// Puts each name under its part, and moves neighbors aside when the text is large or a part is narrow.
nonisolated struct PictureLabelLayout: Layout {
    let starts: [Double]
    private static let gap: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        return CGSize(width: proposal.width ?? sizes.map(\.width).reduce(0, +), height: sizes.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let widths = subviews.map { $0.sizeThatFits(.unspecified).width }
        // Names that can't fit side by side shrink their room evenly and get cut, so none covers another.
        let share = min(1, (bounds.width - Self.gap * CGFloat(max(widths.count - 1, 0))) / max(widths.reduce(0, +), 1))
        let places = Self.places(starts: starts, widths: widths.map { $0 * share }, room: bounds.width)
        for (index, view) in subviews.enumerated() {
            view.place(at: CGPoint(x: bounds.minX + places[index], y: bounds.minY), proposal: ProposedViewSize(width: widths[index] * share, height: bounds.height))
        }
    }

    static func places(starts: [Double], widths: [CGFloat], room: CGFloat) -> [CGFloat] {
        var places: [CGFloat] = [], end = -gap
        for (start, width) in zip(starts, widths) {
            places.append(max(CGFloat(start) * room, end + gap))
            end = places[places.count - 1] + width
        }
        var limit = room
        for index in places.indices.reversed() {
            places[index] = min(places[index], limit - widths[index])
            limit = places[index] - gap
        }
        return places
    }
}
