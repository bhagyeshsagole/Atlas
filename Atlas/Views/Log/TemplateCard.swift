import SwiftUI

// MARK: - TemplateCard

struct TemplateCard: View {
    let template: WorkoutTemplate
    let exerciseCount: Int
    let onStart: () -> Void
    let onTap: () -> Void

    // MARK: - Accent color per workout type

    private var accentColor: Color {
        switch template.workout_type.lowercased() {
        case "lift":    return Theme.accentLifting
        case "run":     return Theme.accentRunning
        case "stretch": return Theme.accentStretching
        case "climb":   return Color(hex: "C8A97E")
        default:        return Theme.accent
        }
    }

    // MARK: - Last used date

    private var lastUsedText: String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: template.updated_at) {
            let display = DateFormatter.cached("MMM d")
            return "Last used: \(display.string(from: date))"
        }
        // fallback without fractional seconds
        let fallback = ISO8601DateFormatter()
        if let date = fallback.date(from: template.updated_at) {
            let display = DateFormatter.cached("MMM d")
            return "Last used: \(display.string(from: date))"
        }
        return "Never used"
    }

    // MARK: - Exercise label

    private var exerciseLabel: String {
        exerciseCount == 1 ? "1 exercise" : "\(exerciseCount) exercises"
    }

    // MARK: - Body

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.md) {

            // ── Left content ──────────────────────────────────────
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text(template.name)
                    .font(Theme.Font.title2)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)

                Text(exerciseLabel)
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.textSecondary)

                Text(lastUsedText)
                    .font(Theme.Font.micro)
                    .foregroundStyle(Theme.textSecondary)
            }

            Spacer()

            // ── Play button ───────────────────────────────────────
            Button(action: onStart) {
                Image(systemName: "play.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(accentColor)
            }
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.circle)
            .tint(accentColor)
        }
        .padding(.horizontal, Theme.Spacing.lg)
        .padding(.vertical, Theme.Spacing.md)
        .frame(maxWidth: .infinity, minHeight: 140)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                .fill(accentColor.opacity(0.08))
        )
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
        .onTapGesture { onTap() }
    }
}
