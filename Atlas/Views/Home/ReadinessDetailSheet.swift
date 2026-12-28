import SwiftUI

struct ReadinessDetailSheet: View {
    let metrics: HealthMetrics
    var averages: (hrv: Double?, rhr: Double?) = (nil, nil)

    @Environment(\.dismiss) private var dismiss
    @State private var shareImage: UIImage?
    @State private var showShareSheet = false
    @State private var shareFailed = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
                    if let score = metrics.readiness {
                        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                            Text(score.label)
                                .font(.largeTitle.bold())
                                .foregroundStyle(score.uiColor)
                                .accessibilityAddTraits(.isHeader)
                            Text(summary(score))
                                .font(.body)
                        }
                        VStack(spacing: Theme.Spacing.md) {
                            ForEach(metrics.signals(averages: averages), id: \.kind) { reading in
                                ReadingRow(reading: reading)
                                Divider()
                            }
                        }
                        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                            Text("Training today").font(.headline)
                            Text(guidance(score))
                        }
                        if shareFailed {
                            Button("Couldn’t prepare the image. Try again") { share(score) }
                        }
                    } else {
                        Text("No sleep, resting heart rate or heart rate variability readings are available for today.")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Theme.Spacing.md)
            }
            .atlasBackground()
            .navigationTitle("Recovery status")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
                if let score = metrics.readiness {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Share recovery", systemImage: "square.and.arrow.up") { share(score) }
                    }
                }
            }
            .sheet(isPresented: $showShareSheet) {
                if let image = shareImage {
                    ActivityShareSheet(items: [image]).presentationBackground { AtlasRoom() }
                }
            }
        }
    }

    private func share(_ score: HealthMetrics.ReadinessScore) {
        let snapshot = RecoveryShareCard(score: score, scoreColor: score.uiColor, scoreSubtitle: summary(score),
                                         whatToDoTitle: "Today’s plan", whatToDoBody: guidance(score))
        let renderer = ImageRenderer(content: snapshot.frame(width: 360).padding(24).background(Theme.background).asPicture())
        renderer.scale = 3
        shareImage = renderer.uiImage
        shareFailed = shareImage == nil
        showShareSheet = !shareFailed
    }

    private func summary(_ score: HealthMetrics.ReadinessScore) -> String {
        switch score {
        case .peak: "Your morning readings are above your usual range."
        case .optimal: "Your morning readings are in a strong range."
        case .adequate: "Today’s readings fit your usual training plan."
        case .fatigued: "One or more readings suggest an easier day."
        case .recovery: "Today’s readings suggest a rest day."
        }
    }

    private func guidance(_ score: HealthMetrics.ReadinessScore) -> String {
        switch score {
        case .peak, .optimal: "If your warmup feels good, try the harder session you planned."
        case .adequate: "Start with your usual warmup and adjust the session to how you feel."
        case .fatigued: "Try fewer sets or a shorter run if your warmup feels harder than usual."
        case .recovery: "Consider a walk or a rest day before your next hard session."
        }
    }
}

private struct ReadingRow: View {
    let reading: RecoverySignal

    private var labels: (title: String, unit: String, color: Color) {
        switch reading.kind {
        case .sleep: ("Sleep", "h", Theme.metricSleep)
        case .hrv: ("Heart rate variability", "ms", Theme.metricHRV)
        case .restingHeartRate: ("Resting heart rate", "bpm", Theme.metricRHR)
        }
    }

    private func amount(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1))) + " " + labels.unit
    }

    private var explanation: String {
        if reading.standing == .missing { return "No reading today. Atlas left it out of your rating." }
        if reading.standing == .noAverage { return "There aren’t enough readings for an average yet." }
        if let delta = reading.change, let average = reading.average {
            let change = abs(delta).formatted(.percent.precision(.fractionLength(0...1)))
            let comparison = delta == 0 ? "Matches" : change + (delta > 0 ? " above" : " below")
            return "\(comparison) your 14-day average of \(amount(average))."
        }
        switch reading.standing {
        case .good: return "You logged at least seven hours of sleep."
        case .fair: return "You logged less than seven hours of sleep."
        case .poor: return "You logged less than five and a half hours of sleep."
        case .missing, .noAverage: return "No comparison available."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text(labels.title).font(.headline)
            if let value = reading.value {
                Text(amount(value))
                    .font(.title2.monospacedDigit().bold())
                    .foregroundStyle(labels.color)
            }
            Text(explanation).font(.subheadline).foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct RecoveryShareCard: View {
    let score: HealthMetrics.ReadinessScore
    let scoreColor: Color
    let scoreSubtitle: String
    let whatToDoTitle: String
    let whatToDoBody: String

    var body: some View {
        VStack(spacing: 20) {
            VStack(spacing: 10) {
                Text(score.label)
                    .font(Theme.Font.rounded(36, weight: .bold))
                    .foregroundStyle(scoreColor)
                Text(scoreSubtitle)
                    .font(Theme.Font.callout)
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(Theme.Spacing.lg)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                    .fill(scoreColor.opacity(0.08))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                            .stroke(scoreColor.opacity(0.2), lineWidth: 0.5)
                    )
            )

            VStack(alignment: .leading, spacing: 8) {
                Text("Training today")
                    .font(Theme.Font.micro)
                    .foregroundStyle(Theme.textSecondary)
                VStack(alignment: .leading, spacing: 6) {
                    Text(whatToDoTitle)
                        .font(Theme.Font.headline)
                        .foregroundStyle(Theme.textPrimary)
                    Text(whatToDoBody)
                        .font(Theme.Font.callout)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(Theme.Spacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                        .fill(scoreColor.opacity(0.06))
                )
            }

            HStack {
                Spacer()
                Text("Atlas")
                    .font(Theme.Font.rounded(11, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary.opacity(0.5))
            }
        }
    }
}
