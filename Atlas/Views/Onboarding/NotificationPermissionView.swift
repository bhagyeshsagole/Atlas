import SwiftUI

struct NotificationPermissionView: View {

    let onAllow: () -> Void
    let onSkip: () -> Void

    private let features: [(icon: String, color: Color, title: String, reason: String)] = [
        ("sun.horizon.fill",    .orange,         "Morning Check-in",       "Daily 7 AM reminder to review your recovery score before training."),
        ("fork.knife",          Theme.accent,    "Nutrition Reminder",     "10 PM nudge only if you haven't logged any meals that day."),
        ("figure.strengthtraining.traditional", Theme.accentLifting, "Post-workout Prompt", "Notified 30 s after a workout ends to add exercises and sets."),
    ]

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()

            ScrollView {
                VStack(spacing: Theme.Spacing.xl) {
                    Spacer().frame(height: Theme.Spacing.lg)

                    // ── Header ────────────────────────────────────
                    VStack(spacing: Theme.Spacing.xs) {
                        Image(systemName: "bell.badge.fill")
                            .font(.system(size: 52))
                            .foregroundStyle(Theme.accent)

                        Text("Stay on Track")
                            .font(Theme.Font.title)
                            .foregroundStyle(Theme.textPrimary)

                        Text("Atlas sends three smart notifications that help you train and eat consistently. No noise, no spam.")
                            .font(Theme.Font.callout)
                            .foregroundStyle(Theme.textSecondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, Theme.Spacing.lg)
                    }

                    // ── Feature rows ─────────────────────────────
                    GlassEffectContainer {
                        VStack(spacing: 0) {
                            ForEach(features.indices, id: \.self) { index in
                                let item = features[index]
                                HStack(spacing: Theme.Spacing.sm) {
                                    ZStack {
                                        Circle()
                                            .fill(item.color.opacity(0.16))
                                            .frame(width: 40, height: 40)
                                        Image(systemName: item.icon)
                                            .font(.system(size: 18, weight: .semibold))
                                            .foregroundStyle(item.color)
                                    }
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.title)
                                            .font(Theme.Font.headline)
                                            .foregroundStyle(Theme.textPrimary)
                                        Text(item.reason)
                                            .font(Theme.Font.caption)
                                            .foregroundStyle(Theme.textSecondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                                .padding(.vertical, Theme.Spacing.sm)
                                .padding(.horizontal, Theme.Spacing.md)

                                if index < features.count - 1 {
                                    Divider()
                                        .background(Theme.textSecondary.opacity(0.2))
                                        .padding(.leading, 72)
                                }
                            }
                        }
                        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
                    }
                    .padding(.horizontal, Theme.Spacing.md)

                    // ── CTA ──────────────────────────────────────
                    VStack(spacing: Theme.Spacing.sm) {
                        Button(action: onAllow) {
                            Text("Allow Notifications")
                                .font(Theme.Font.headline)
                                .foregroundStyle(.black)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, Theme.Spacing.md)
                                .background(Theme.accent, in: RoundedRectangle(cornerRadius: Theme.Radius.pill, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        Button(action: onSkip) {
                            Text("Not now")
                                .font(Theme.Font.callout)
                                .foregroundStyle(Theme.textSecondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, Theme.Spacing.xl)
                    .padding(.bottom, Theme.Spacing.xxl)
                }
            }
        }
    }
}
