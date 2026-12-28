import SwiftUI

/// Sections of a page, one under the other. A section without content takes no space at all, so pages need no conditions for gaps.
struct SectionStack: Layout {
    var spacing = AtlasDesign.Space.section

    private func sizes(_ width: CGFloat?, _ views: Subviews) -> [CGSize] { views.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)) } }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let sizes = sizes(proposal.width, subviews).filter { $0.height > 0.5 }
        return CGSize(width: proposal.width ?? sizes.map(\.width).max() ?? 0, height: sizes.map(\.height).reduce(0, +) + spacing * CGFloat(max(sizes.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        var top = bounds.minY
        for (view, size) in zip(subviews, sizes(bounds.width, subviews)) {
            view.place(at: CGPoint(x: bounds.minX, y: top), proposal: ProposedViewSize(width: bounds.width, height: size.height))
            if size.height > 0.5 { top += size.height + spacing }
        }
    }
}
