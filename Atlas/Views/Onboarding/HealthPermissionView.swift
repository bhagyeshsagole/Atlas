import OSLog
import SwiftUI

struct HealthPermissionView: View {

    let onAllow: () -> Void
    let onSkip: () -> Void

    @State private var isRequesting = false

    private let dataPoints: [(icon: String, title: String, reason: String)] = [
        ("heart.fill",           "Heart Rate & HRV",   "Track recovery and readiness day to day."),
        ("moon.zzz.fill",        "Sleep",               "Sleep quality shapes your readiness score."),
        ("figure.run",           "Workouts",            "Auto-import runs and cardio from Apple Watch."),
        ("flame.fill",           "Active Energy",       "Estimate calories burned during training."),
        ("figure.walk",          "Steps",               "Round out your daily activity picture."),
    ]

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()

            ScrollView {
                VStack(spacing: Theme.Spacing.xl) {
                    Spacer().frame(height: Theme.Spacing.lg)

                    // ── Header ────────────────────────────────────
                    VStack(spacing: Theme.Spacing.xs) {
                        Image(systemName: "heart.text.square.fill")
                            .font(.system(size: 52))
                            .foregroundStyle(Theme.readinessGreen)

                        Text("Connect Apple Health")
                            .font(Theme.Font.title)
                            .foregroundStyle(Theme.textPrimary)

                        Text("Atlas reads your health data to build a clear picture of your recovery and training load.")
                            .font(Theme.Font.callout)
                            .foregroundStyle(Theme.textSecondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, Theme.Spacing.lg)
                    }

                    // ── Data Points Card ─────────────────────────
                    GlassEffectContainer {
                        VStack(spacing: 0) {
                            ForEach(dataPoints.indices, id: \.self) { index in
                                let item = dataPoints[index]
                                DataPointRow(icon: item.icon, title: item.title, reason: item.reason)
                                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 0))

                                if index < dataPoints.count - 1 {
                                    Divider()
                                        .background(Theme.textSecondary.opacity(0.2))
                                        .padding(.leading, 56)
                                }
                            }
                        }
                        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
                    }
                    .padding(.horizontal, Theme.Spacing.md)

                    // ── Privacy note ─────────────────────────────
                    Text("Atlas never sells your data. Health info stays on your device and in your private Supabase account.")
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, Theme.Spacing.xl)

                    // ── Buttons ───────────────────────────────────
                    VStack(spacing: Theme.Spacing.sm) {
                        Button {
                            isRequesting = true
                            Task {
                                AppLogger.health.debug("[HK] Requesting HealthKit authorization...")
                                try? await HealthKitService.shared.requestAuthorization()
                                AppLogger.health.info("[HK] Authorization complete")
                                isRequesting = false
                                onAllow()
                            }
                        } label: {
                            HStack {
                                if isRequesting {
                                    ProgressView().tint(Theme.background)
                                } else {
                                    Text("Connect Health")
                                        .font(Theme.Font.headline)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 52)
                        }
                        .buttonStyle(.glassProminent)
                        .tint(Theme.accent)
                        .disabled(isRequesting)

                        Button("Skip for now") {
                            onSkip()
                        }
                        .font(Theme.Font.callout)
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.vertical, Theme.Spacing.xs)
                    }
                    .padding(.horizontal, Theme.Spacing.xl)
                    .padding(.bottom, Theme.Spacing.xxl)
                }
            }
        }
    }
}

// MARK: - Data Point Row

private struct DataPointRow: View {
    let icon: String
    let title: String
    let reason: String

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.md) {
            Image(systemName: icon)
                .font(.system(size: 20))
                .foregroundStyle(Theme.accent)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Theme.Font.headline)
                    .foregroundStyle(Theme.textPrimary)
                Text(reason)
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.textSecondary)
            }

            Spacer()
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, Theme.Spacing.sm)
    }
}

#Preview {
    HealthPermissionView(onAllow: {}, onSkip: {})
}
