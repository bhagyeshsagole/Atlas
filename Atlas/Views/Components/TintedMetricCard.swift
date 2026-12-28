import SwiftUI

// MARK: - TintedMetricCard

struct TintedMetricCard<Content: View>: View {

    let tint: Color
    var cornerRadius: CGFloat = 16
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .padding(Theme.Spacing.md)
            .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(tint.opacity(0.20), lineWidth: 0.5)
            }
    }
}

// MARK: - TintedStatCell
// A single metric cell inside a TintedMetricCard.
// Background is slightly darker than the card, creating an inset/embossed look.

struct TintedStatCell: View {
    let label: String
    let value: String
    let unit: String
    let tint: Color
    var valueFontSize: CGFloat = 20

    var body: some View {
        VStack(spacing: 3) {
            Text(value)
                .font(Theme.Font.rounded(valueFontSize, weight: .bold))
                .foregroundStyle(tint)
            if !unit.isEmpty {
                Text(unit)
                    .font(Theme.Font.micro)
                    .foregroundStyle(Theme.textSecondary)
            }
            Text(label)
                .font(Theme.Font.micro)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Theme.Spacing.sm)
        .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous))
    }
}
