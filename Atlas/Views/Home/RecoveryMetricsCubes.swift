import SwiftUI

// MARK: - RecoveryMetricsCubes
// Readiness badge + 3 tappable glass cubes (Sleep · RHR · HRV).
// Supports 5 readiness states: peak / optimal / adequate / fatigued / recovery.

struct RecoveryMetricsCubes: View {

    let metrics: HealthMetrics?
    let extended: ExtendedHealthMetrics
    var averages: (hrv: Double?, rhr: Double?) = (nil, nil)
    var loadFailed = false
    let isLoading: Bool
    let onConnectHealth: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var showDashboard = false
    @State private var showReadinessDetail = false

    var body: some View {
        VStack(spacing: Theme.Spacing.sm) {
            if isLoading && metrics == nil {
                loadingRow
            } else if let m = metrics, let score = m.readiness {
                Button { showReadinessDetail = true } label: {
                    ReadinessBadge(score: score)
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel("Readiness")
                .accessibilityValue(score.label)
                .accessibilityHint("Shows how your measurements compare")

                metricLayout {
                    metricCube(
                        value: m.sleepHours.map { String(format: "%.1f", $0) } ?? "--",
                        label: "Sleep",
                        spokenUnit: "hours",
                        trend: extended.sleepTrend.trendDirection,
                        favorableIsUp: true,
                        tintColor: Theme.metricSleep
                    )
                    metricCube(
                        value: m.restingHeartRate.map { "\(Int($0))" } ?? "--",
                        label: "Resting heart rate",
                        spokenUnit: "beats per minute",
                        trend: extended.rhrTrend.trendDirection,
                        favorableIsUp: false,
                        tintColor: Theme.metricRHR
                    )
                    metricCube(
                        value: m.hrvMS.map { "\(Int($0))" } ?? "--",
                        label: "Heart rate variability",
                        spokenUnit: "milliseconds",
                        trend: extended.hrvTrend.trendDirection,
                        favorableIsUp: true,
                        tintColor: Theme.metricHRV
                    )
                }
            } else if !loadFailed {
                connectPrompt
            }
        }
        .sheet(isPresented: $showDashboard) {
            HealthDashboardSheet(metrics: metrics, extended: extended)
                .presentationBackground { AtlasRoom() }
        }
        .sheet(isPresented: $showReadinessDetail) {
            if let m = metrics {
                ReadinessDetailSheet(metrics: m, averages: averages)
                    .presentationBackground { AtlasRoom() }
            }
        }
    }

    // MARK: - Metric Cube

    private func metricCube(
        value: String,
        label: String,
        spokenUnit: String,
        trend: TrendDirection,
        favorableIsUp: Bool,
        tintColor: Color
    ) -> some View {
        Button { showDashboard = true } label: {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xxs) {
                    Text(value == "--" ? "N/A" : value)
                        .font(.title2.bold().monospacedDigit())
                        .foregroundStyle(value == "--" ? Theme.textSecondary : tintColor)
                    if value != "--", trend != .stable {
                        trendArrow(trend, favorableIsUp: favorableIsUp)
                    }
                }
                Text(label)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Theme.Spacing.sm)
            .frame(maxWidth: .infinity, minHeight: 94, alignment: .topLeading)
            .background(Theme.cardBackground, in: .rect(cornerRadius: Theme.Radius.md))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value == "--" ? "Unavailable" : "\(value) \(spokenUnit), \(trendDescription(trend))")
        .accessibilityHint("Shows all health metrics")
    }

    private var metricLayout: AnyLayout {
        dynamicTypeSize >= .xxLarge
            ? AnyLayout(VStackLayout(spacing: Theme.Spacing.sm))
            : AnyLayout(HStackLayout(alignment: .top, spacing: Theme.Spacing.xs))
    }

    private func trendDescription(_ trend: TrendDirection) -> String {
        switch trend {
        case .up: return "trending up"
        case .down: return "trending down"
        case .stable: return "stable"
        }
    }

    // MARK: - Trend Arrow

    private func trendArrow(_ trend: TrendDirection, favorableIsUp: Bool) -> some View {
        let metricColor = trend.color(favorableIsUp: favorableIsUp)
        let arrowColor: Color = {
            switch metricColor {
            case .good:    return Theme.readinessGreen
            case .bad:     return Theme.readinessRed
            case .neutral: return Theme.textSecondary
            }
        }()
        let symbol: String = {
            switch trend {
            case .up:     return "arrow.up"
            case .down:   return "arrow.down"
            case .stable: return "minus"
            }
        }()

        return Image(systemName: symbol)
            .font(.caption.bold())
            .foregroundStyle(arrowColor)
    }

    // MARK: - Loading

    private var loadingRow: some View {
        HStack(spacing: Theme.Spacing.sm) {
            ForEach(0..<3, id: \.self) { _ in
                RoundedRectangle(cornerRadius: Theme.Radius.md)
                    .fill(Theme.textSecondary.opacity(0.08))
                    .frame(maxWidth: .infinity)
                    .frame(height: 72)
                    .overlay(ProgressView().tint(Theme.accent).scaleEffect(0.7))
            }
        }
    }

    // MARK: - Connect prompt

    private var connectPrompt: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Text("No recovery data today")
                .font(.headline)
            Text("Atlas needs sleep, resting heart rate or heart rate variability from Apple Health to rate your recovery.")
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Connect Apple Health", action: onConnectHealth)
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .foregroundStyle(Theme.textPrimary)
                .controlSize(.large)
            Button("View health history") { showDashboard = true }
                .frame(minHeight: 44)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
