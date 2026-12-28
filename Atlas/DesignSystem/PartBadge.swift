import SwiftUI

/// A part of the day as a small pentagon with its sign, for switching and for lists.
struct PartBadge: View {
    let role: DotRole
    let symbol: String
    var isOn = true
    var size: CGFloat = 34

    var body: some View {
        let palette = Look.shared.palette
        Image(systemName: symbol)
            .font(.system(size: size * 0.4, weight: .medium))
            .foregroundStyle(isOn ? AtlasDesign.Ink.onColor : AtlasDesign.Ink.primary)
            .offset(y: size * 0.03)
            .frame(width: size, height: size)
            .background {
                if isOn {
                    PentagonShape().fill(.linearGradient(colors: [palette.tone(role, 0.78).color, palette.tone(role, 0.5).color], startPoint: .topLeading, endPoint: .bottomTrailing))
                } else {
                    PentagonShape().fill(AtlasDesign.Paper.white(0.55))
                }
            }
            .accessibilityHidden(true)
    }
}

extension DayPart {
    var role: DotRole {
        switch self { case .sleep: .sleep; case .energy: .energy; case .protein: .protein; case .training: .training; case .goalStep: .goalStep; case .body: .hrv }
    }

    var symbol: String {
        switch self { case .sleep: "moon"; case .energy: "flame"; case .protein: "fish"; case .training: "dumbbell"; case .goalStep: "flag"; case .body: "heart" }
    }

    /// Under its badge, where six names share one line.
    var shortTitle: String { self == .goalStep ? "Goal" : self == .body ? "Body" : title }

    var title: String {
        switch self { case .sleep: "Sleep"; case .energy: "Energy"; case .protein: "Protein"; case .training: "Training"; case .goalStep: "Goal step"; case .body: "Your body" }
    }
}
