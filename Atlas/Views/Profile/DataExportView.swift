import SwiftUI

struct DataExportView: View {

    let userId: UUID

    private enum Phase {
        case idle
        case preparing
        case ready(DataExportService.ExportResult)
        case failed(String)
    }

    @State private var phase: Phase = .idle

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.Spacing.lg) {
                infoCard
                includedCard
                actionCard
                privacyCard
            }
            .padding(Theme.Spacing.md)
            .padding(.bottom, Theme.Spacing.xxl)
        }
        .atlasBackground()
        .navigationTitle("Export My Data")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Cards

    private var infoCard: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            HStack(spacing: Theme.Spacing.sm) {
                Image(systemName: "square.and.arrow.down.on.square.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                Text("A copy of your data")
                    .font(Theme.Font.headline)
                    .foregroundStyle(Theme.textPrimary)
            }
            Text("Atlas builds a downloadable archive of everything on your account — workouts, meals, health snapshots, goals, and your profile — as JSON plus spreadsheet-friendly CSV files.")
                .font(Theme.Font.caption)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.Spacing.md)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
    }

    private var includedCard: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Text("WHAT'S INCLUDED")
                .font(Theme.Font.micro)
                .foregroundStyle(Theme.textSecondary)
            includedRow(icon: "figure.strengthtraining.traditional", label: "Workouts, sets, and runs")
            includedRow(icon: "fork.knife", label: "Logged meals and nutrition goals")
            includedRow(icon: "heart.fill", label: "Daily health metrics")
            includedRow(icon: "person.crop.circle", label: "Profile and preferences")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.Spacing.md)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
    }

    private func includedRow(icon: String, label: String) -> some View {
        HStack(spacing: Theme.Spacing.sm) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 22)
            Text(label)
                .font(Theme.Font.callout)
                .foregroundStyle(Theme.textPrimary)
            Spacer()
        }
    }

    @ViewBuilder
    private var actionCard: some View {
        switch phase {
        case .idle:
            prepareButton(title: "Prepare Export")

        case .preparing:
            HStack(spacing: Theme.Spacing.sm) {
                ProgressView().tint(Theme.accent)
                Text("Gathering your data…")
                    .font(Theme.Font.callout)
                    .foregroundStyle(Theme.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Theme.Spacing.md)

        case .ready(let result):
            VStack(spacing: Theme.Spacing.md) {
                Label("Export ready — \(result.totalRows) record\(result.totalRows == 1 ? "" : "s")", systemImage: "checkmark.seal.fill")
                    .font(Theme.Font.callout)
                    .foregroundStyle(Theme.readinessGreen)

                ShareLink(item: result.fileURL) {
                    Text("Share Export")
                        .font(Theme.Font.headline)
                        .foregroundStyle(Theme.background)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Theme.Spacing.sm)
                        .background(Theme.accent, in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
                }

                Button("Prepare Again") { start() }
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity)

        case .failed(let message):
            VStack(spacing: Theme.Spacing.sm) {
                Text(message)
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.readinessRed)
                    .multilineTextAlignment(.center)
                prepareButton(title: "Try Again")
            }
        }
    }

    private func prepareButton(title: String) -> some View {
        Button { start() } label: {
            Text(title)
                .font(Theme.Font.headline)
                .foregroundStyle(Theme.background)
                .frame(maxWidth: .infinity)
                .padding(.vertical, Theme.Spacing.sm)
                .background(Theme.accent, in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var privacyCard: some View {
        Label {
            Text("Your export is built on your device and shared only where you choose. It is not uploaded anywhere by Atlas.")
                .font(Theme.Font.caption)
        } icon: {
            Image(systemName: "hand.raised.fill")
                .foregroundStyle(Theme.accent)
        }
        .foregroundStyle(Theme.textSecondary)
        .padding(Theme.Spacing.md)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
    }

    // MARK: - Actions

    private func start() {
        phase = .preparing
        Task {
            do {
                let result = try await DataExportService.shared.exportAllUserData(userId: userId)
                Haptics.success()
                phase = .ready(result)
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }
}
