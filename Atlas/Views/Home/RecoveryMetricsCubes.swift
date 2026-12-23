import SwiftUI

// MARK: - RecoveryMetricsCubes
// Readiness badge + 3 tappable glass cubes (Sleep · RHR · HRV).
// Supports 5 readiness states: peak / optimal / adequate / fatigued / recovery.

struct RecoveryMetricsCubes: View {

    let metrics: HealthMetrics?
    let extended: ExtendedHealthMetrics
    let isLoading: Bool
    let onConnectHealth: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var showDashboard = false
    @State private var showReadinessDetail = false

    var body: some View {
        VStack(spacing: Theme.Spacing.sm) {
            if isLoading {
                loadingRow
            } else if let m = metrics {
                Button { showReadinessDetail = true } label: {
                    ReadinessBadge(score: m.readinessScore)
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel("Readiness")
                .accessibilityValue(m.readinessScore.label)
                .accessibilityHint("Shows why your readiness is rated this way")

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
            } else {
                connectPrompt
            }
        }
        .sheet(isPresented: $showDashboard) {
            HealthDashboardSheet(metrics: metrics, extended: extended)
                .presentationBackground(Theme.background)
        }
        .sheet(isPresented: $showReadinessDetail) {
            if let m = metrics {
                ReadinessDetailSheet(metrics: m, extended: extended)
                    .presentationBackground(Theme.background)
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
            GlassEffectContainer {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text(value)
                            .font(Theme.Font.rounded(28, weight: .bold))
                            .foregroundStyle(tintColor)
                            .lineLimit(1)
                        Spacer()
                        trendArrow(trend, favorableIsUp: favorableIsUp)
                    }
                    Text(label.uppercased())
                        .font(Theme.Font.micro)
                        .fontWeight(.bold)
                        .foregroundStyle(Theme.textSecondary)
                }
                .padding(.horizontal, Theme.Spacing.sm)
                .padding(.vertical, Theme.Spacing.sm)
                .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
                .glassEffect(
                    .regular.tint(tintColor.opacity(0.07)),
                    in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                )
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue("\(value == "--" ? "Unavailable" : "\(value) \(spokenUnit)"), \(trendDescription(trend))")
        .accessibilityHint("Shows all health metrics")
    }

    private var metricLayout: AnyLayout {
        dynamicTypeSize >= .accessibility1
            ? AnyLayout(VStackLayout(spacing: Theme.Spacing.sm))
            : AnyLayout(HStackLayout(spacing: Theme.Spacing.sm))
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
            case .stable: return "arrow.right"
            }
        }()

        return Image(systemName: symbol)
            .font(.system(size: 10, weight: .bold))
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
        Button(action: onConnectHealth) {
            HStack(spacing: Theme.Spacing.sm) {
                Image(systemName: "heart.text.square")
                    .font(.system(size: 18))
                    .foregroundStyle(Theme.textSecondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Connect Apple Health")
                        .font(Theme.Font.headline)
                        .foregroundStyle(Theme.textPrimary)
                    Text("See recovery metrics and readiness score")
                        .font(Theme.Font.micro)
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(Theme.Spacing.md)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
