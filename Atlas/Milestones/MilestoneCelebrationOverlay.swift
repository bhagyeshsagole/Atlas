import SwiftUI

// MARK: - MilestoneBadge

struct MilestoneBadge: View {
    let milestone: Milestone
    var dimension: CGFloat = 120

    var body: some View {
        ZStack {
            Circle()
                .fill(milestone.tint.opacity(0.18))
                .frame(width: dimension, height: dimension)
            Circle()
                .stroke(milestone.tint.opacity(0.55), lineWidth: 3)
                .frame(width: dimension, height: dimension)
            Image(systemName: milestone.iconName)
                .font(.system(size: dimension * 0.42, weight: .semibold))
                .foregroundStyle(milestone.tint)
                .symbolEffect(.bounce, value: milestone.id)
        }
        .shadow(color: milestone.tint.opacity(0.5), radius: 16)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(milestone.title) achievement unlocked")
    }
}

// MARK: - MilestoneCelebrationOverlay
//
// Full-screen celebration: confetti + badge + message. On Reduce Motion it
// skips confetti and springs, showing a plain fade-in badge reveal instead so
// the reward still lands. Auto-dismisses; tap to dismiss early.

struct MilestoneCelebrationOverlay: View {
    let milestone: Milestone
    let onDismiss: () -> Void

    var duration: TimeInterval = 4.0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var showConfetti = false
    @State private var badgeScale: CGFloat = 0.4
    @State private var contentOpacity: Double = 0

    var body: some View {
        ZStack {
            Color.black.opacity(0.55)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { dismiss() }

            ConfettiView(isEmitting: $showConfetti)
                .ignoresSafeArea()
                .allowsHitTesting(false)

            VStack(spacing: Theme.Spacing.lg) {
                MilestoneBadge(milestone: milestone)
                    .scaleEffect(badgeScale)

                VStack(spacing: Theme.Spacing.xs) {
                    Text("Achievement Unlocked")
                        .font(Theme.Font.micro)
                        .tracking(1.5)
                        .foregroundStyle(milestone.tint)
                    Text(milestone.title)
                        .font(Theme.Font.title2)
                        .foregroundStyle(Theme.textPrimary)
                        .multilineTextAlignment(.center)
                    Text(milestone.subtitle)
                        .font(Theme.Font.callout)
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, Theme.Spacing.xl)
                }
                .opacity(contentOpacity)
            }
            .padding(Theme.Spacing.xl)
        }
        .onAppear(perform: trigger)
    }

    private func trigger() {
        Haptics.success()
        if reduceMotion {
            withAnimation(.easeIn(duration: 0.3)) {
                badgeScale = 1.0
                contentOpacity = 1.0
            }
        } else {
            showConfetti = true
            withAnimation(.spring(response: 0.6, dampingFraction: 0.6)) {
                badgeScale = 1.0
            }
            withAnimation(.easeIn(duration: 0.4).delay(0.3)) {
                contentOpacity = 1.0
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
            dismiss()
        }
    }

    private func dismiss() {
        withAnimation(.easeOut(duration: 0.25)) {
            badgeScale = 0.85
            contentOpacity = 0
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            onDismiss()
        }
    }
}

// MARK: - View modifier

extension View {
    /// Presents a milestone celebration overlay while `milestone` is non-nil,
    /// clearing the binding when it dismisses.
    func milestoneCelebration(_ milestone: Binding<Milestone?>) -> some View {
        overlay {
            if let value = milestone.wrappedValue {
                MilestoneCelebrationOverlay(milestone: value) {
                    milestone.wrappedValue = nil
                }
                .transition(.opacity)
            }
        }
    }
}

#if DEBUG
#Preview("Celebration") {
    ZStack {
        Theme.background.ignoresSafeArea()
        MilestoneCelebrationOverlay(milestone: Milestone.streakMilestones[0]) {}
    }
    .preferredColorScheme(.dark)
}
#endif
