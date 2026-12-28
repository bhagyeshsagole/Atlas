import SwiftUI

// MARK: - HomeHeaderView
// Compact header: settings button top-right, recovery cubes below.
// Greeting and date removed per design spec.

struct HomeHeaderView: View {

    let metrics: HealthMetrics?
    let extended: ExtendedHealthMetrics
    var averages: (hrv: Double?, rhr: Double?) = (nil, nil)
    var loadFailed = false
    let isLoadingMetrics: Bool
    let onConnectHealth: () -> Void
    let onSettingsTap: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {

            // ── Settings button ───────────────────────────────────────────
            HStack {
                Spacer()
                Button(action: onSettingsTap) {
                    Image(systemName: "gearshape")
                        .font(Theme.Font.rounded(16, weight: .medium))
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .tint(Theme.textSecondary)
                .accessibilityLabel("Settings")
            }

            // ── Recovery cubes ────────────────────────────────────────────
            RecoveryMetricsCubes(
                metrics: metrics,
                extended: extended,
                averages: averages, loadFailed: loadFailed,
                isLoading: isLoadingMetrics,
                onConnectHealth: onConnectHealth
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Theme.Spacing.md)
    }
}
