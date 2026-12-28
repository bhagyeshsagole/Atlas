import SwiftUI

/// The names of the parts around the pentagon, each in the empty room next to its corner, with what is left of it.
/// They are for the eye. VoiceOver reads the pentagon itself.
struct PartNames: View {
    let shape: DayShape
    let choose: (DayPart) -> Void

    private func place(_ index: Int) -> Alignment {
        switch Double(index) / Double(max(shape.corners.count, 1)) {
        case ..<0.05: .top
        case ..<0.3: .topTrailing
        case ..<0.55: .bottomTrailing
        case ..<0.7: .bottomLeading
        default: .topLeading
        }
    }

    var body: some View {
        Color.clear.overlay {
            ForEach(Array(shape.corners.enumerated()), id: \.element.kind) { index, corner in
                let place = place(index)
                name(corner, isAtTip: place == .top, side: place.horizontal)
                    .contentShape(Rectangle())
                    .onTapGesture { choose(DayPart(corner.kind)) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: place)
            }
        }
        .accessibilityHidden(true)
    }

    private func name(_ corner: DayShape.Corner, isAtTip: Bool, side: HorizontalAlignment) -> some View {
        let part = DayPart(corner.kind), layout = isAtTip ? AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 6)) : AnyLayout(VStackLayout(alignment: side, spacing: 0))
        return layout {
            Text(part.title).font(.subheadline.weight(.semibold))
            Text(corner.short).font(.footnote.monospacedDigit()).foregroundStyle(AtlasDesign.Ink.secondary)
        }
        .lineLimit(1).fixedSize()
        .frame(minHeight: isAtTip ? 24 : AtlasDesign.Layout.hit)
    }
}
