import SwiftUI

struct MealPermissionPrimingView: View {
    let kind: MealPermissionKind
    let status: MealPermissionStatus
    let onContinue: () -> Void
    let onNotNow: () -> Void

    private var needsSettings: Bool {
        status == .denied || status == .restricted
    }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(hex: "163B80"), Color.black],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: Theme.Spacing.lg) {
                Spacer()

                Image(systemName: kind.symbol)
                    .font(.system(size: 42, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 88, height: 88)
                    .glassEffect(.regular.tint(Theme.accent.opacity(0.28)), in: Circle())
                    .accessibilityHidden(true)

                VStack(spacing: Theme.Spacing.sm) {
                    Text(kind.title)
                        .font(Theme.Font.title2)
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)

                    Text(kind.benefit)
                        .font(Theme.Font.bodyText)
                        .foregroundStyle(.white.opacity(0.72))
                        .multilineTextAlignment(.center)
                }

                if needsSettings {
                    Text("Access is currently off. You can enable it in Settings and return to Atlas.")
                        .font(Theme.Font.caption)
                        .foregroundStyle(.white.opacity(0.65))
                        .multilineTextAlignment(.center)
                }

                Spacer()

                VStack(spacing: Theme.Spacing.sm) {
                    Button(action: onContinue) {
                        Text(needsSettings ? "Open Settings" : "Continue")
                            .font(Theme.Font.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, Theme.Spacing.sm)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Theme.accent)

                    Button("Not Now", action: onNotNow)
                        .font(Theme.Font.callout)
                        .foregroundStyle(.white.opacity(0.72))
                        .padding(.vertical, Theme.Spacing.xs)
                }
            }
            .padding(.horizontal, Theme.Spacing.lg)
            .padding(.vertical, Theme.Spacing.xl)
        }
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
        .presentationBackground(.clear)
    }
}
