import SwiftUI

// MARK: - CompactHomeHeaderBar
// Sticky compact header that appears as the user scrolls down.
// Shows readiness dot + label + three metric values in one row.
// Uses a glass-like background so scrolling cards blur behind it.

struct CompactHomeHeaderBar: View {

    let metrics: HealthMetrics?
    let greetingText: String

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Theme.Spacing.sm) {
                // Left: greeting label (short form)
                Text(greetingShort)
                    .font(Theme.Font.rounded(15, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)

                Spacer()

                // Right: readiness pill + metrics
                if let m = metrics {
                    metricsRow(m)
                }
            }
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.vertical, Theme.Spacing.sm)
            .frame(maxWidth: .infinity)
            // Glass background — same warm charcoal + blur
            .background(
                Theme.background.opacity(0.96)
                    .background(.ultraThinMaterial)
            )
        }
    }

    // MARK: - Short greeting (no period)

    private var greetingShort: String {
        greetingText.replacingOccurrences(of: ".", with: "")
    }

    // MARK: - Compact metrics row

    private func metricsRow(_ m: HealthMetrics) -> some View {
        HStack(spacing: Theme.Spacing.xs) {
            // Readiness dot + label
            HStack(spacing: 5) {
                Circle()
                    .fill(readinessColor(m.readinessScore))
                    .frame(width: 8, height: 8)
                    .shadow(color: readinessColor(m.readinessScore).opacity(0.5), radius: 3)
                Text(m.readinessScore.label)
                    .font(Theme.Font.rounded(13, weight: .semibold))
                    .foregroundStyle(readinessColor(m.readinessScore))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(readinessColor(m.readinessScore).opacity(0.12), in: Capsule())

            // Metric values
            Text(compactMetricsText(m))
                .font(Theme.Font.rounded(11, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
        }
    }

    private func compactMetricsText(_ m: HealthMetrics) -> String {
        var parts: [String] = []
        if let rhr = m.restingHeartRate { parts.append("\(Int(rhr))♥") }
        if let hrv = m.hrvMS            { parts.append("\(Int(hrv))HRV") }
        if let sleep = m.sleepHours     { parts.append(String(format: "%.1fh", sleep)) }
        return parts.joined(separator: " · ")
    }

    private func readinessColor(_ score: HealthMetrics.ReadinessScore) -> Color {
        score.uiColor
    }
}
