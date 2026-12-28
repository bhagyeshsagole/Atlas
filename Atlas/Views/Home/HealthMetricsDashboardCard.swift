import SwiftUI

// MARK: - HealthMetricsDashboardCard

struct HealthMetricsDashboardCard: View {

    let metrics: HealthMetrics?
    let isLoading: Bool
    let onConnectHealth: () -> Void

    var body: some View {
        if isLoading {
            loadingCard
        } else if let metrics {
            metricsCard(metrics)
        } else {
            emptyCard
        }
    }

    // MARK: - Metrics Card

    private func metricsCard(_ m: HealthMetrics) -> some View {
        return GlassEffectContainer {
            VStack(spacing: Theme.Spacing.md) {
                HStack {
                    if let score = m.readiness { ReadinessBadge(score: score) }
                    Spacer()
                    Text(Date(), style: .date)
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.textSecondary)
                }

                Divider()
                    .background(Theme.textSecondary.opacity(0.2))

                LazyVGrid(
                    columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())],
                    spacing: Theme.Spacing.md
                ) {
                    MetricTile(
                        value: m.restingHeartRate.map { String(Int($0)) } ?? "--",
                        unit: "BPM",
                        label: "Resting HR",
                        icon: "heart.fill",
                        color: Theme.metricRHR
                    )
                    MetricTile(
                        value: m.hrvMS.map { String(Int($0)) } ?? "--",
                        unit: "MS",
                        label: "HRV",
                        icon: "waveform.path.ecg",
                        color: Theme.metricHRV
                    )
                    MetricTile(
                        value: m.sleepHours.map { String(format: "%.1f", $0) } ?? "--",
                        unit: "HRS",
                        label: "Sleep",
                        icon: "moon.zzz.fill",
                        color: Theme.metricSleep
                    )
                }
            }
            .padding(Theme.Spacing.md)
            .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
        }
    }

    // MARK: - Empty Card

    private var emptyCard: some View {
        GlassEffectContainer {
            VStack(spacing: Theme.Spacing.sm) {
                Image(systemName: "heart.text.square")
                    .font(Theme.Font.rounded(36))
                    .foregroundStyle(Theme.textSecondary)

                Text("Connect Apple Health")
                    .font(Theme.Font.headline)
                    .foregroundStyle(Theme.textPrimary)

                Text("See your recovery metrics, sleep, and readiness score every morning.")
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)

                Button("Set Up Health") {
                    onConnectHealth()
                }
                .buttonStyle(.glass)
                .tint(Theme.accent)
                .padding(.top, Theme.Spacing.xs)
            }
            .padding(Theme.Spacing.lg)
            .frame(maxWidth: .infinity)
            .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
        }
    }

    // MARK: - Loading Card

    private var loadingCard: some View {
        GlassEffectContainer {
            VStack(spacing: Theme.Spacing.sm) {
                ProgressView()
                    .tint(Theme.accent)
                Text("Loading health data…")
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(Theme.Spacing.xl)
            .frame(maxWidth: .infinity)
            .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
        }
    }

}

// MARK: - ReadinessBadge

struct ReadinessBadge: View {
    let score: HealthMetrics.ReadinessScore

    var body: some View {
        Label(score.label, systemImage: "heart.text.square")
            .font(.headline)
            .foregroundStyle(score.uiColor)
            .frame(minHeight: 44)
    }
}

// MARK: - MetricTile

private struct MetricTile: View {
    let value: String
    let unit: String
    let label: String
    let icon: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(Theme.Font.rounded(11, weight: .semibold))
                    .foregroundStyle(color)
                Text(label)
                    .font(Theme.Font.micro)
                    .foregroundStyle(Theme.textSecondary)
            }

            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(Theme.Font.rounded(32, weight: .bold))
                    .foregroundStyle(Theme.textPrimary)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)

                Text(unit)
                    .font(Theme.Font.micro)
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.bottom, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.Spacing.sm)
        .background(Theme.textPrimary.opacity(0.04), in: RoundedRectangle(cornerRadius: Theme.Radius.sm))
    }
}

// MARK: - ReadinessScore UI helpers

extension HealthMetrics.ReadinessScore {
    var uiColor: Color {
        switch self {
        case .peak:     return Theme.accentRunning
        case .optimal:  return Theme.accentLifting
        case .adequate: return Theme.metricSleep
        case .fatigued: return Theme.metricCarbs
        case .recovery: return Theme.metricRHR
        }
    }
}
