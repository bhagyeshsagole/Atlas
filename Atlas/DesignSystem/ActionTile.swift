import SwiftUI

/// Actions side by side, all of them visible at once. The owner found the earlier row hard to read, because it hid half of them at the edge.
struct ActionGrid<Content: View>: View {
    var columns = 4
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        SquareGrid(columns: type.isAccessibilitySize ? 1 : columns, spacing: AtlasDesign.Space.tight, tall: type.isAccessibilitySize ? 0 : 0.76) { content }
    }
}

/// One action with its icon above its name.
struct ActionTile: View {
    let title: String
    let symbol: String
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceTransparency) private var isOpaque

    init(_ title: String, symbol: String, action: @escaping () -> Void) { (self.title, self.symbol, self.action) = (title, symbol, action) }

    var body: some View {
        let layout = type.isAccessibilitySize ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 5))
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        Button(action: action) {
            layout {
                Image(systemName: symbol).font(.body.weight(.medium)).frame(minHeight: 22).accessibilityHidden(true)
                Text(title).font(.caption.weight(.medium)).lineLimit(type.isAccessibilitySize ? nil : 2).multilineTextAlignment(type.isAccessibilitySize ? .leading : .center).minimumScaleFactor(0.85)
            }
            .foregroundStyle(AtlasDesign.Ink.primary)
            .padding(.horizontal, 4).padding(.vertical, 7)
            .frame(maxWidth: .infinity, minHeight: AtlasDesign.Layout.hit, maxHeight: .infinity, alignment: type.isAccessibilitySize ? .leading : .center)
            .background(isOpaque ? AtlasDesign.Paper.solid : AtlasDesign.Paper.white(0.6), in: shape)
            .overlay { shape.strokeBorder(isOpaque ? AtlasDesign.Ink.rule : AtlasDesign.Paper.white(0.7)) }
        }
        .buttonStyle(PressStyle())
    }
}
