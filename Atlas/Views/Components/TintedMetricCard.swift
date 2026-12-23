import SwiftUI

// MARK: - TintedMetricCard
// A card with near-black background + subtle colored gradient overlay.
// Elements inside should use the tint color at higher opacity for contrast.

struct TintedMetricCard<Content: View>: View {

    let tint: Color
    var cornerRadius: CGFloat = 16
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .padding(Theme.Spacing.md)
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color.black)
                    .overlay {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [tint.opacity(0.16), tint.opacity(0.06)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    }
            }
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
                    .foregroundStyle(tint.opacity(0.5))
            }
            Text(label)
                .font(Theme.Font.micro)
                .foregroundStyle(tint.opacity(0.6))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Theme.Spacing.sm)
        .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous))
    }
}
