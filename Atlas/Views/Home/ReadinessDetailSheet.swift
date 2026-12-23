import SwiftUI

// MARK: - ReadinessDetailSheet
// Opens when the user taps the ReadinessBadge.
// Explains WHY the readiness score is what it is and WHAT to do.

struct ReadinessDetailSheet: View {

    let metrics: HealthMetrics
    let extended: ExtendedHealthMetrics

    @Environment(\.dismiss) private var dismiss
    @State private var shareImage: UIImage?
    @State private var showShareSheet = false

    private var score: HealthMetrics.ReadinessScore { metrics.readinessScore }
    private var scoreColor: Color { score.uiColor }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.Spacing.lg) {
                    Spacer().frame(height: Theme.Spacing.xs)

                    heroSection
                    whySection
                    whatToDoSection

                    Spacer().frame(height: Theme.Spacing.xxl)
                }
                .padding(.horizontal, Theme.Spacing.md)
            }
            .atlasBackground()
            .navigationTitle("Recovery Status")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(Theme.textSecondary)
                            .symbolRenderingMode(.hierarchical)
                    }
                    .buttonStyle(.plain)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { renderAndShare() } label: {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .sheet(isPresented: $showShareSheet) {
                if let image = shareImage {
                    ActivityShareSheet(items: [image])
                        .presentationBackground(Theme.background)
                }
            }
        }
    }

    // MARK: - Share

    private func renderAndShare() {
        let snapshot = RecoveryShareCard(
            score: score,
            scoreColor: scoreColor,
            scoreSubtitle: scoreSubtitle,
            whatToDoTitle: whatToDoTitle,
            whatToDoBody: whatToDoBody
        )
        let renderer = ImageRenderer(content: snapshot
            .frame(width: 360)
            .padding(24)
            .background(Theme.background)
        )
        renderer.scale = 3
        if let image = renderer.uiImage {
            shareImage = image
            showShareSheet = true
        }
    }

    // MARK: - Hero Section

    private var heroSection: some View {
        GlassEffectContainer {
            VStack(spacing: Theme.Spacing.sm) {
                ReadinessBadge(score: score)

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
            .glassEffect(.regular.tint(scoreColor.opacity(0.07)),
                         in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
        }
    }

    var scoreSubtitle: String {
        switch score {
        case .peak:
            return "Morning recovery signals are above your baseline trend."
        case .optimal:
            return "Morning HRV, resting HR, and sleep are in a strong range."
        case .adequate:
            return "Your metrics are within your normal baseline range."
        case .fatigued:
            return "One or more morning recovery signals are below baseline."
        case .recovery:
            return "Multiple recovery signals are significantly off baseline."
        }
    }

    // MARK: - Why Section

    private var whySection: some View {
        VStack(spacing: Theme.Spacing.sm) {
            sectionHeader("WHY")

            GlassEffectContainer {
                VStack(spacing: 0) {
                    sleepRow
                    rowDivider
                    rhrRow
                    rowDivider
                    hrvRow
                }
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
            }
        }
    }

    private var sleepRow: some View {
        let hours = metrics.sleepHours
        let isGood = hours.map { $0 >= 7.0 } ?? false
        let isBad  = hours.map { $0 < 5.5 } ?? false
        let valueStr = hours.map { String(format: "%.1f hrs", $0) } ?? "--"
        let explanation: String = {
            guard let h = hours else { return "No sleep data from Apple Health yet." }
            if h >= 8.5 { return "Excellent. Deep sleep cycles completed. Nervous system fully restored." }
            if h >= 7.5 { return "Very solid. You've hit the sweet spot for muscle repair and hormonal recovery." }
            if h >= 7.0 { return "Good sleep supports full recovery and consistent performance." }
            if h >= 6.0 { return "Adequate but not optimal. An extra hour would meaningfully help recovery." }
            if h >= 5.5 { return "Below the recovery threshold. Performance and focus will take a hit today." }
            return "Short sleep is the primary signal suppressing today's score."
        }()
        return metricRow(
            icon: "moon.zzz.fill",
            label: "Sleep",
            valueStr: valueStr,
            isGood: isGood,
            isBad: isBad,
            explanation: explanation,
            color: Theme.metricSleep
        )
    }

    private var rhrRow: some View {
        let rhr = metrics.restingHeartRate
        let avg = extended.rhrTrend.average
        let ratio: Double = {
            guard let r = rhr, let a = avg, a > 0 else { return 1.0 }
            return r / a
        }()
        let isGood = rhr != nil && ratio <= 1.0
        let isBad  = rhr != nil && ratio > 1.07
        let valueStr: String = {
            guard let r = rhr else { return "--" }
            return "\(Int(r)) bpm"
        }()
        let explanation: String = {
            guard let r = rhr else { return "No resting heart rate data available." }
            if let a = avg, a > 0 {
                let pct = Int((ratio - 1.0) * 100)
                if ratio <= 0.95 { return "Your RHR is \(abs(pct))% below your \(Int(a)) bpm average, a clear recovery win." }
                if ratio <= 1.0  { return "At your \(Int(a)) bpm baseline. Cardiovascular system is recovered." }
                if ratio <= 1.05 { return "Slightly elevated above your \(Int(a)) bpm average. Mild fatigue or life stress." }
                if ratio <= 1.10 { return "\(pct)% above your \(Int(a)) bpm average. Your body is still in recovery mode." }
                return "\(pct)% above baseline. Elevated RHR suggests cardiovascular stress or accumulated fatigue."
            }
            return r <= 55
                ? "Your resting heart rate is excellent. Strong cardiovascular fitness."
                : r <= 65
                    ? "Resting heart rate looks normal."
                    : "Elevated resting heart rate. Could be dehydration, stress, or accumulated fatigue."
        }()
        return metricRow(
            icon: "heart.fill",
            label: "Resting HR",
            valueStr: valueStr,
            isGood: isGood,
            isBad: isBad,
            explanation: explanation,
            color: Theme.metricRHR
        )
    }

    private var hrvRow: some View {
        let hrv = metrics.hrvMS
        let avg = extended.hrvTrend.average
        let ratio: Double = {
            guard let h = hrv, let a = avg, a > 0 else { return 1.0 }
            return h / a
        }()
        let isGood = hrv != nil && ratio >= 1.0
        let isBad  = hrv != nil && ratio < 0.85
        let valueStr: String = {
            guard let h = hrv else { return "--" }
            return "\(Int(h)) ms"
        }()
        let explanation: String = {
            guard let h = hrv else { return "No overnight or morning HRV data available from Apple Health yet." }
            if let a = avg, a > 0 {
                let pct = Int((ratio - 1.0) * 100)
                if ratio >= 1.12 { return "Morning HRV is \(abs(pct))% above your \(Int(a)) ms baseline. That's a strong recovery signal, not a number to chase all day." }
                if ratio >= 1.0  { return "At or above your \(Int(a)) ms morning baseline. Nervous system is recovered enough for normal training." }
                if ratio >= 0.90 { return "Slightly below your \(Int(a)) ms morning baseline. Watch the trend, not this one value." }
                if ratio >= 0.80 { return "\(abs(pct))% below morning baseline. Treat it as a caution signal if RHR, sleep, or fatigue agree." }
                return "Well below your \(Int(a)) ms morning baseline. Take it seriously if it repeats for 2-3 days or pairs with higher RHR, poor sleep, soreness, or fatigue."
            }
            return h >= 65
                ? "Strong morning HRV. Use it as a trend anchor, not an all-day target."
                : h >= 40
                    ? "Morning HRV is in a workable range. Daytime drops are normal and not automatically bad."
                    : "Lower morning HRV can suggest stress, especially if it repeats or pairs with higher RHR and poor sleep."
        }()
        return metricRow(
            icon: "waveform.path.ecg",
            label: "HRV",
            valueStr: valueStr,
            isGood: isGood,
            isBad: isBad,
            explanation: explanation,
            color: Theme.metricHRV
        )
    }

    @ViewBuilder
    private func metricRow(
        icon: String,
        label: String,
        valueStr: String,
        isGood: Bool,
        isBad: Bool,
        explanation: String,
        color: Color
    ) -> some View {
        let statusColor: Color = isBad ? Theme.readinessRed : (isGood ? Theme.readinessGreen : Theme.textSecondary)
        let checkmark = isBad ? "xmark" : (isGood ? "checkmark" : "minus")

        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            HStack {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(color)
                    .frame(width: 20)
                Text(label)
                    .font(Theme.Font.callout)
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                HStack(spacing: 6) {
                    Text(valueStr)
                        .font(Theme.Font.rounded(15, weight: .semibold))
                        .foregroundStyle(color)
                    Image(systemName: checkmark)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(statusColor)
                }
            }
            Text(explanation)
                .font(Theme.Font.caption)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Theme.Spacing.md)
    }

    // MARK: - What To Do Section

    private var whatToDoSection: some View {
        VStack(spacing: Theme.Spacing.sm) {
            sectionHeader("SIGNAL CONTEXT")

            GlassEffectContainer {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    HStack(spacing: Theme.Spacing.sm) {
                        Image(systemName: whatToDoIcon)
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(scoreColor)
                            .frame(width: 28)
                        Text(whatToDoTitle)
                            .font(Theme.Font.headline)
                            .foregroundStyle(Theme.textPrimary)
                    }
                    Text(whatToDoBody)
                        .font(Theme.Font.callout)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 36)
                }
                .padding(Theme.Spacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassEffect(.regular.tint(scoreColor.opacity(0.06)),
                             in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
            }
        }
    }

    private var whatToDoIcon: String {
        switch score {
        case .peak:     return "bolt.fill"
        case .optimal:  return "waveform.path.ecg.rectangle"
        case .adequate: return "checkmark.circle.fill"
        case .fatigued: return "gauge.medium"
        case .recovery: return "chart.line.downtrend.xyaxis"
        }
    }

    var whatToDoTitle: String {
        switch score {
        case .peak:     return "Morning signals are above baseline"
        case .optimal:  return "Strong recovery across all tracked markers"
        case .adequate: return "Metrics are sitting at your normal baseline"
        case .fatigued: return "One or more morning signals dipped below baseline"
        case .recovery: return "Multiple signals are significantly off baseline"
        }
    }

    var whatToDoBody: String {
        switch score {
        case .peak:
            return "Morning or overnight HRV is notably above baseline, pointing to strong parasympathetic activity. RHR and sleep confirm your system has processed recent training load."
        case .optimal:
            return "Your autonomic nervous system and cardiovascular markers show solid recovery. Sleep quality is supporting muscle repair and hormonal balance."
        case .adequate:
            return "Nothing is flagged in the consistent morning signals. Daytime HRV can still drop from movement, food, caffeine, heat, screens, and stress."
        case .fatigued:
            return "One or more of morning HRV, RHR, or sleep has shifted from baseline. Do not panic over one reading; watch the 7-14 day trend."
        case .recovery:
            return "Your morning HRV is significantly below baseline with elevated RHR or poor sleep. Take it easier if this repeats for 2-3 days or matches how you feel."
        }
    }

    // MARK: - Helpers

    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(Theme.Font.micro)
            .foregroundStyle(Theme.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.Spacing.xs)
    }

    private var rowDivider: some View {
        Divider()
            .background(Theme.textSecondary.opacity(0.12))
            .padding(.horizontal, Theme.Spacing.md)
    }
}

// MARK: - RecoveryShareCard (ImageRenderer target)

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
                Text("SIGNAL CONTEXT")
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
