import SwiftUI

struct BootStatusBanner: View {
    let state: BootState
    let onRetry: () -> Void

    var body: some View {
        switch state {
        case .syncing:
            GlassCard(cornerRadius: AppStyle.glassCardCornerRadiusLarge, shadowRadius: AppStyle.glassShadowRadiusPrimary) {
                HStack(spacing: 10) {
                    ProgressView()
                        .tint(.primary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Syncing your profile…")
                            .appFont(.body, weight: .semibold)
                            .foregroundStyle(.primary)
                        Text("This runs in the background. You can keep using Atlas.")
                            .appFont(.caption, weight: .semibold)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(AppStyle.glassContentPadding)
            }
        case .error(let message):
            GlassCard(cornerRadius: AppStyle.glassCardCornerRadiusLarge, shadowRadius: AppStyle.glassShadowRadiusPrimary) {
                HStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.yellow)
                        .font(.system(size: 16, weight: .bold))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Sync failed")
                            .appFont(.body, weight: .semibold)
                            .foregroundStyle(.primary)
                        Text(message)
                            .appFont(.caption, weight: .semibold)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        Haptics.playLightTap()
                        onRetry()
                    } label: {
                        Text("Retry")
                            .appFont(.caption, weight: .bold)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(Color.white.opacity(0.12)))
                    }
                    .buttonStyle(.plain)
                }
                .padding(AppStyle.glassContentPadding)
            }
        default:
            EmptyView()
        }
    }
}
