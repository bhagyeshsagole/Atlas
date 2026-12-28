import SwiftUI

/// Chips next to each other that continue on the next line.
struct ChipFlow: Layout {
    var spacing = AtlasDesign.Space.tight

    private func places(_ width: CGFloat, _ views: Subviews) -> (spots: [CGRect], size: CGSize) {
        var spots: [CGRect] = [], x = 0.0, y = 0.0, line = 0.0, widest = 0.0
        for view in views {
            let size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + size.width > width { (x, y, line) = (0, y + line + spacing, 0) }
            spots.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            (x, line, widest) = (x + size.width + spacing, max(line, size.height), max(widest, x + size.width))
        }
        return (spots, CGSize(width: widest, height: y + line))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let size = places(proposal.width ?? .infinity, subviews).size
        return CGSize(width: proposal.width ?? size.width, height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        for (view, spot) in zip(subviews, places(bounds.width, subviews).spots) {
            view.place(at: CGPoint(x: bounds.minX + spot.minX, y: bounds.minY + spot.minY), proposal: ProposedViewSize(spot.size))
        }
    }
}
