import SwiftUI

struct WhatsNewView: View {
    let release: WhatsNewRelease
    let onDone: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page = 0

    private var isLastPage: Bool {
        page == release.features.count - 1
    }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(hex: "102C5D"), Theme.background],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                VStack(spacing: Theme.Spacing.xxs) {
                    Text("What’s New")
                        .font(Theme.Font.title)
                        .foregroundStyle(Theme.textPrimary)
                    Text("Atlas \(release.version)")
                        .font(Theme.Font.callout)
                        .foregroundStyle(Theme.textSecondary)
                }
                .padding(.top, Theme.Spacing.xl)

                TabView(selection: $page) {
                    ForEach(Array(release.features.enumerated()), id: \.element.id) { index, feature in
                        featurePage(feature)
                            .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .always))

                Button {
                    if isLastPage {
                        onDone()
                    } else {
                        withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) {
                            page += 1
                        }
                    }
                } label: {
                    Text(isLastPage ? "Start Exploring" : "Next")
                        .font(Theme.Font.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Theme.Spacing.sm)
                }
                .buttonStyle(.glassProminent)
                .tint(Theme.accent)
                .padding(.horizontal, Theme.Spacing.lg)
                .padding(.bottom, Theme.Spacing.xl)
            }
        }
        .interactiveDismissDisabled(false)
    }

    private func featurePage(_ feature: WhatsNewFeature) -> some View {
        VStack(spacing: Theme.Spacing.lg) {
            Spacer()

            Image(systemName: feature.systemImage)
                .font(.system(size: 52, weight: .semibold))
                .foregroundStyle(feature.tint)
                .frame(width: 112, height: 112)
                .glassEffect(.regular.tint(feature.tint.opacity(0.18)), in: RoundedRectangle(cornerRadius: 32, style: .continuous))
                .accessibilityHidden(true)

            VStack(spacing: Theme.Spacing.sm) {
                Text(feature.title)
                    .font(Theme.Font.title2)
                    .foregroundStyle(Theme.textPrimary)
                    .multilineTextAlignment(.center)

                Text(feature.detail)
                    .font(Theme.Font.bodyText)
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .padding(Theme.Spacing.lg)
            .frame(maxWidth: .infinity)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
            .padding(.horizontal, Theme.Spacing.lg)
            .accessibilityElement(children: .combine)

            Spacer()
        }
    }
}
