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
        let tint = readinessTint(m.readinessScore)

        return GlassEffectContainer {
            VStack(spacing: Theme.Spacing.md) {
                HStack {
                    ReadinessBadge(score: m.readinessScore)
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
            .glassEffect(
                .regular.tint(tint.opacity(0.08)),
                in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
            )
        }
    }

    // MARK: - Empty Card

    private var emptyCard: some View {
        GlassEffectContainer {
            VStack(spacing: Theme.Spacing.sm) {
                Image(systemName: "heart.text.square")
                    .font(.system(size: 36))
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
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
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
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
        }
    }

    // MARK: - Helpers

    private func readinessTint(_ score: HealthMetrics.ReadinessScore) -> Color {
        score.uiColor
    }
}

// MARK: - ReadinessBadge

struct ReadinessBadge: View {
    let score: HealthMetrics.ReadinessScore

    @State private var glowRadius: CGFloat = 3
    @State private var glowOpacity: Double = 0.6

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: Theme.Spacing.xs) {
            Circle()
                .fill(score.uiColor)
                .frame(width: 10, height: 10)
                .shadow(color: score.uiColor.opacity(glowOpacity), radius: glowRadius, x: 0, y: 0)
                .onAppear {
                    guard !reduceMotion else { return }
                    withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true)) {
                        glowRadius = 8
                        glowOpacity = 0.2
                    }
                }

            Text(score.label)
                .font(Theme.Font.rounded(14, weight: .semibold))
                .foregroundStyle(score.uiColor)
        }
        .padding(.horizontal, Theme.Spacing.sm)
        .padding(.vertical, 6)
        .background(score.uiColor.opacity(0.12), in: Capsule())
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
                    .font(.system(size: 11, weight: .semibold))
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
        case .peak:     return Color(hex: "0A84FF")
        case .optimal:  return Color(hex: "30D158")
        case .adequate: return Color(hex: "64D2FF")
        case .fatigued: return Color(hex: "FF9F0A")
        case .recovery: return Color(hex: "FF375F")
        }
    }
}
