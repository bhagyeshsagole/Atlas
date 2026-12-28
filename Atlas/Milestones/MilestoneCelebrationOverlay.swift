import SwiftUI

/// The mark of a milestone, in the shape that Atlas uses for everything a person did.
struct MilestoneBadge: View {
    let milestone: Milestone
    var dimension: CGFloat = 120

    var body: some View {
        PartBadge(role: .training, symbol: milestone.iconName, size: dimension)
            .accessibilityElement(children: .ignore).accessibilityLabel("\(milestone.title), reached")
    }
}

/// One full page for a milestone. Up to twelve, every workout, record or week is a small pentagon, and above that a dot. They light up one after another.
/// It leaves by itself, and a tap closes it at once.
struct MilestoneCelebrationOverlay: View {
    let milestone: Milestone
    let onDismiss: () -> Void
    var duration: TimeInterval = 4

    var body: some View {
        ZStack {
            AtlasRoom()
            VStack(alignment: .leading, spacing: 24) {
                Spacer()
                let picture = DotPicture.count(milestone.threshold, palette: Look.shared.palette)
                // The dots stay as small as on the other pages, also when there are few of them.
                DotView(picture: picture, lightsUp: true).aspectRatio(picture.ratio, contentMode: .fit).frame(maxHeight: min(picture.height * 16, 320)).frame(maxWidth: .infinity, alignment: .leading).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Figure(value: milestone.threshold.formatted(), note: milestone.unit)
                    Text(milestone.subtitle).font(.title3).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Text("Tap to close").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
            }
            .foregroundStyle(AtlasDesign.Ink.primary)
            .frame(maxWidth: AtlasDesign.Layout.formWidth).padding(24)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onDismiss)
        .accessibilityElement(children: .combine).accessibilityAddTraits([.isModal, .isButton])
        .task {
            Haptics.success()
            try? await Task.sleep(for: .seconds(duration))
            if !Task.isCancelled { onDismiss() }
        }
    }
}

extension Milestone {
    /// What one of them stands for.
    var unit: String {
        let one = threshold == 1
        switch kind {
        case .workoutCount: return one ? "workout" : "workouts"
        case .prCount: return one ? "record" : "records"
        case .streakWeeks: return one ? "week in a row" : "weeks in a row"
        }
    }
}

extension DotPicture {
    /// A small pentagon for each thing up to twelve, and one lit dot for each above that.
    static func count(_ number: Int, palette: DotPalette) -> DotPicture {
        guard number <= 12 else {
            let columns = max(20, Int((Double(number) * 1.25).squareRoot().rounded(.up))), rows = max(4, Int((Double(number) / Double(columns)).rounded(.up)))
            return grid(columns: columns, rows: rows, palette: palette) { x, y in Cell(.training, lit: y * columns + x < number ? 1 : 0) }
        }
        let row = number <= 5 ? max(number, 1) : (number + 1) / 2, lines = number <= 5 ? 1 : 2
        // How far each line of a pentagon reaches from its middle.
        let reach = [0, 1, 2, 2, 1]
        return grid(columns: row * 6 - 1, rows: lines * 6 - 1, palette: palette) { x, y in
            guard x % 6 < 5, y % 6 < 5, abs(x % 6 - 2) <= reach[y % 6] else { return nil }
            let place = y / 6 * row + x / 6
            return place < number ? Cell(.training, lit: 1, part: place) : nil
        }
    }
}

extension View {
    /// Shows a milestone over the page until it closes.
    func milestoneCelebration(_ milestone: Binding<Milestone?>) -> some View {
        overlay {
            if let value = milestone.wrappedValue { MilestoneCelebrationOverlay(milestone: value) { milestone.wrappedValue = nil }.transition(.opacity) }
        }
        .animation(.smooth(duration: 0.25), value: milestone.wrappedValue)
    }
}

#if DEBUG
#Preview("Milestone") { MilestoneCelebrationOverlay(milestone: Milestone.streakMilestones[0]) {} }
#endif
