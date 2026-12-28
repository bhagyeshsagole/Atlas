import SwiftUI

/// Boxes side by side, square until their text needs more height. With the largest text they stand below each other.
/// A last box without a neighbor takes the whole width, so no hole stays beside it.
/// The owner asked for them on December 27, 2026: "perfectly square, rounded square boxes".
struct SquareGrid: Layout {
    var columns = 2
    var spacing = AtlasDesign.Space.related
    /// Height for each point of width. A lower number makes flat boxes.
    var tall = 1.0

    private func isWide(_ index: Int, of count: Int) -> Bool { columns == 2 && index == count - 1 && index.isMultiple(of: 2) }

    private func rows(_ width: CGFloat, _ views: Subviews) -> (side: CGFloat, heights: [CGFloat]) {
        let side = max(0, (width - spacing * CGFloat(columns - 1)) / CGFloat(columns))
        let heights = stride(from: 0, to: views.count, by: columns).map { start in
            isWide(start, of: views.count) ? views[start].sizeThatFits(ProposedViewSize(width: width, height: nil)).height
                : views[start..<min(start + columns, views.count)].map { $0.sizeThatFits(ProposedViewSize(width: side, height: nil)).height }.reduce(side * tall, max)
        }
        return (side, heights)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let width = proposal.width ?? 360, heights = rows(width, subviews).heights
        return CGSize(width: width, height: heights.reduce(0, +) + spacing * CGFloat(max(heights.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        let (side, heights) = rows(bounds.width, subviews)
        var top = bounds.minY
        for (row, height) in heights.enumerated() {
            for column in 0..<columns where row * columns + column < subviews.count {
                subviews[row * columns + column].place(at: CGPoint(x: bounds.minX + CGFloat(column) * (side + spacing), y: top), proposal: ProposedViewSize(width: isWide(row * columns + column, of: subviews.count) ? bounds.width : side, height: height))
            }
            top += height + spacing
        }
    }
}

/// One box: what it is at the top, its content, and nothing below that.
struct SquareBox<Content: View>: View {
    let title: String
    let symbol: String
    let role: DotRole
    @ViewBuilder let content: Content

    init(_ title: String, symbol: String, role: DotRole, @ViewBuilder content: () -> Content) {
        (self.title, self.symbol, self.role, self.content) = (title, symbol, role, content())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AtlasDesign.Space.tight) {
            HStack(spacing: AtlasDesign.Space.tight) {
                PartBadge(role: role, symbol: symbol, size: 28)
                Text(title).font(.headline).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .multilineTextAlignment(.leading)
        .padding(AtlasDesign.Space.inset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .boxed()
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// The white of a box and its edge.
    func boxed() -> some View { modifier(Boxed()) }
}

private struct Boxed: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var isOpaque

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        content
            .foregroundStyle(AtlasDesign.Ink.primary)
            .background(isOpaque ? AnyShapeStyle(AtlasDesign.Paper.solid) : AnyShapeStyle(AtlasDesign.Paper.box(0.62, 0.36)), in: shape)
            .overlay { shape.strokeBorder(isOpaque ? AnyShapeStyle(AtlasDesign.Ink.rule) : AnyShapeStyle(AtlasDesign.Paper.edge)) }
            .contentShape(shape)
    }
}
