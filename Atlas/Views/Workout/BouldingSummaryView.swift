import SwiftUI

// MARK: - BouldingSummaryView
// End screen shown after a bouldering session is saved.

struct BouldingSummaryView: View {

    let logger: ClimbingLoggerService
    let onDone: () -> Void

    @State private var showCopiedToast = false

    private let accent = Theme.accentClimbing

    var body: some View {
        NavigationStack {
            ZStack {
                ScrollView {
                    VStack(spacing: 16) {
                        Spacer().frame(height: 4)

                        heroCard

                        if !logger.climbs.isEmpty {
                            climbsCard
                        }

                        doneButton

                        if !logger.climbs.isEmpty {
                            copyButton
                        }

                        Spacer().frame(height: 40)
                    }
                    .padding(.horizontal, 16)
                }

                if showCopiedToast {
                    VStack {
                        Spacer()
                        Text("Copied to clipboard!")
                            .font(Theme.Font.callout)
                            .foregroundStyle(.white)
                            .padding(.horizontal, Theme.Spacing.md)
                            .padding(.vertical, Theme.Spacing.sm)
                            .background(Color(hex: "2C2C2E"), in: Capsule())
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                            .padding(.bottom, 100)
                    }
                    .allowsHitTesting(false)
                }
            }
            .atlasBackground()
            .navigationTitle("Session Done")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    // MARK: - Hero Card

    private var heroCard: some View {
        VStack(spacing: 10) {
            Text(logger.sessionName)
                .font(Theme.Font.title2)
                .foregroundStyle(Theme.textPrimary)
                .multilineTextAlignment(.center)

            Text(logger.elapsedFormatted)
                .font(Theme.Font.rounded(44, weight: .bold))
                .foregroundStyle(accent)
                .monospacedDigit()

            HStack(spacing: 0) {
                statPill(value: "\(logger.totalSends)", label: "sends")
                statDivider
                statPill(value: "\(logger.totalAttempts)", label: "attempts")
                if let top = logger.topGrade {
                    statDivider
                    statPill(value: top, label: "top send")
                }
            }
            .padding(.top, 2)
        }
        .padding(.vertical, 20)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
    }

    @ViewBuilder
    private func statPill(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(Theme.Font.rounded(17, weight: .bold))
                .foregroundStyle(Theme.textPrimary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(Theme.Font.micro)
                .foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity)
    }

    private var statDivider: some View {
        Rectangle()
            .fill(Theme.textSecondary.opacity(0.2))
            .frame(width: 1, height: 28)
    }

    // MARK: - Climbs Card

    private var climbsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("CLIMBS (\(logger.climbs.count))")
                .font(Theme.Font.micro)
                .foregroundStyle(Theme.textSecondary)
                .padding(Theme.Spacing.md)

            Divider().opacity(0.2).padding(.horizontal, Theme.Spacing.md)

            ForEach(logger.climbs) { climb in
                HStack(spacing: 10) {
                    Image(systemName: climb.result.icon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(resultColor(climb.result))
                        .frame(width: 20)

                    Text(climb.grade)
                        .font(Theme.Font.callout)
                        .foregroundStyle(climb.routeColor.map(routeColor) ?? Theme.textPrimary)

                    Spacer()

                    Text("\(climb.attempts) att · \(climb.result.displayName)")
                        .font(Theme.Font.micro)
                        .foregroundStyle(Theme.textSecondary)
                }
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.vertical, 10)

                if climb.id != logger.climbs.last?.id {
                    Divider().opacity(0.1).padding(.horizontal, Theme.Spacing.md)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
    }

    // MARK: - Done Button

    private var doneButton: some View {
        Button(action: onDone) {
            Text("Done")
                .font(Theme.Font.headline)
                .foregroundStyle(Theme.textPrimary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, Theme.Spacing.md)
        }
        .buttonStyle(.glassProminent)
        .tint(accent)
    }

    // MARK: - Copy Notes

    private var copyButton: some View {
        Button { copyNotes() } label: {
            Label("Copy Notes", systemImage: "doc.on.doc")
                .font(Theme.Font.rounded(15, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                        .fill(Color(hex: "2C2C2E"))
                )
        }
        .buttonStyle(.plain)
    }

    private func copyNotes() {
        let dateStr = DateFormatter.cached("MMM dd, yyyy").string(from: logger.startedAt)

        var lines: [String] = [logger.sessionName]
        lines.append("")
        if let top = logger.topGrade {
            lines.append("Top: \(top)")
        }
        lines.append("\(logger.totalSends) sends · \(logger.totalAttempts) attempts")
        lines.append("Date: \(dateStr)")
        lines.append("")

        for climb in logger.climbs {
            let resultIcon = climb.result == .flash ? "⚡" : (climb.result == .send ? "✓" : "✗")
            lines.append("\(resultIcon) \(climb.grade) · \(climb.result.displayName) · \(climb.attempts) att")
        }

        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        UIPasteboard.general.string = lines.joined(separator: "\n")
        withAnimation(.easeInOut(duration: 0.2)) { showCopiedToast = true }
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            withAnimation(.easeInOut(duration: 0.3)) { showCopiedToast = false }
        }
    }

    private func resultColor(_ result: ClimbResult) -> Color {
        switch result {
        case .project: return Theme.readinessRed
        case .send:    return Theme.readinessGreen
        case .flash:   return Theme.accentClimbing
        }
    }

    private func routeColor(_ name: String) -> Color {
        switch name {
        case "White":  return Color.white
        case "Yellow": return Color.yellow
        case "Orange": return Color.orange
        case "Green":  return Color.green
        case "Blue":   return Color(red: 0.2, green: 0.5, blue: 1.0)
        case "Red":    return Color.red
        case "Purple": return Color.purple
        case "Brown":  return Color(red: 0.6, green: 0.35, blue: 0.15)
        case "Black":  return Color(white: 0.45)
        case "Pink":   return Color.pink
        default:       return accent
        }
    }
}
