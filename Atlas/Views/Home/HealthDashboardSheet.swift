import SwiftUI

// MARK: - Design tokens (mirrors Stats page palette)
private let dashCream     = Color(hex: "F5F0E8")
private let dashWarmGray  = Color(hex: "A39888")
private let dashSleepCyan = Color(hex: "64D2FF")
private let dashRHRPink   = Color(hex: "FF375F")
private let dashHRVPurple = Color(hex: "BF5AF2")

// MARK: - HealthDashboardSheet
// Full health & recovery detail view, opened by tapping any recovery cube.

struct HealthDashboardSheet: View {

    let metrics: HealthMetrics?
    let extended: ExtendedHealthMetrics

    @Environment(\.dismiss) private var dismiss
    @Environment(UserPreferences.self) private var prefs
    @State private var detailMetric: MetricDetailSheet.Metric? = nil

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.Spacing.lg) {
                    Spacer().frame(height: Theme.Spacing.xs)
                    primarySection
                    secondaryGrid
                    Spacer().frame(height: Theme.Spacing.xxl)
                }
                .padding(.horizontal, Theme.Spacing.md)
            }
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("Health & Recovery")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(dashWarmGray)
                            .symbolRenderingMode(.hierarchical)
                    }
                    .buttonStyle(.plain)
                }
            }
            .sheet(item: $detailMetric) { metric in
                MetricDetailSheet(
                    metric: metric,
                    currentValue: currentValueString(metric),
                    extended: extended
                )
                .presentationBackground(Color.black)
            }
        }
    }

    // MARK: - Primary Section

    private var primarySection: some View {
        VStack(spacing: Theme.Spacing.sm) {
            sectionLabel("PRIMARY METRICS")
            primaryCard(.sleep)
            primaryCard(.rhr)
            primaryCard(.hrv)
        }
    }

    private enum PrimaryMetric: String, CaseIterable {
        case sleep, rhr, hrv
        var title: String {
            switch self {
            case .sleep: return "Sleep"
            case .rhr:   return "Resting Heart Rate"
            case .hrv:   return "HRV"
            }
        }
    }

    @ViewBuilder
    private func primaryCard(_ metric: PrimaryMetric) -> some View {
        let tint  = primaryTint(metric)
        let trend = primaryTrend(metric)

        Button {
            detailMetric = primaryDetailMetric(metric)
        } label: {
            TintedMetricCard(tint: tint) {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    // Header row
                    HStack(alignment: .firstTextBaseline) {
                        Text(metric.title.uppercased())
                            .font(Theme.Font.micro)
                            .foregroundStyle(dashWarmGray)
                        Spacer()
                        Text(primaryValue(metric))
                            .font(Theme.Font.rounded(22, weight: .bold))
                            .foregroundStyle(tint)
                        Text(primaryUnit(metric))
                            .font(Theme.Font.micro)
                            .foregroundStyle(tint.opacity(0.6))
                            .padding(.leading, 2)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(dashWarmGray.opacity(0.4))
                            .padding(.leading, 4)
                    }

                    // Chart
                    if trend.count >= 2 {
                        BarLineChartView(
                            data: trend,
                            color: tint,
                            threshold: primaryThreshold(metric, trend: trend),
                            thresholdLabel: primaryThresholdLabel(metric, trend: trend)
                        )
                        .frame(height: 72)
                    } else {
                        Text("Not enough data")
                            .font(Theme.Font.micro)
                            .foregroundStyle(dashWarmGray.opacity(0.5))
                            .frame(height: 40)
                    }

                    // 7-day average
                    if let avg = trend.average {
                        Text("7-day avg: \(formattedAvg(metric, avg: avg))")
                            .font(Theme.Font.micro)
                            .foregroundStyle(dashWarmGray)
                    }
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func primaryTint(_ m: PrimaryMetric) -> Color {
        switch m {
        case .sleep: return dashSleepCyan
        case .rhr:   return dashRHRPink
        case .hrv:   return dashHRVPurple
        }
    }

    private func primaryValue(_ m: PrimaryMetric) -> String {
        switch m {
        case .sleep: return metrics?.sleepHours.map { String(format: "%.1f", $0) } ?? "--"
        case .rhr:   return metrics?.restingHeartRate.map { "\(Int($0))" } ?? "--"
        case .hrv:   return metrics?.hrvMS.map { "\(Int($0))" } ?? "--"
        }
    }

    private func primaryUnit(_ m: PrimaryMetric) -> String {
        switch m {
        case .sleep: return "hrs"
        case .rhr:   return "bpm"
        case .hrv:   return "ms"
        }
    }

    private func primaryTrend(_ m: PrimaryMetric) -> [(date: Date, value: Double)] {
        switch m {
        case .sleep: return extended.sleepTrend
        case .rhr:   return extended.rhrTrend
        case .hrv:   return extended.hrvTrend
        }
    }

    private func primaryThreshold(_ m: PrimaryMetric, trend: [(date: Date, value: Double)]) -> Double? {
        switch m {
        case .sleep: return 7.0
        case .rhr, .hrv: return trend.average
        }
    }

    private func primaryThresholdLabel(_ m: PrimaryMetric, trend: [(date: Date, value: Double)]) -> String {
        guard let t = primaryThreshold(m, trend: trend) else { return "" }
        switch m {
        case .sleep: return "7h"
        case .rhr:   return "\(Int(t))"
        case .hrv:   return "\(Int(t))"
        }
    }

    private func formattedAvg(_ m: PrimaryMetric, avg: Double) -> String {
        switch m {
        case .sleep: return String(format: "%.1f hrs", avg)
        case .rhr:   return "\(Int(avg)) bpm"
        case .hrv:   return "\(Int(avg)) ms"
        }
    }

    private func primaryDetailMetric(_ m: PrimaryMetric) -> MetricDetailSheet.Metric {
        switch m {
        case .sleep: return .sleep
        case .rhr:   return .rhr
        case .hrv:   return .hrv
        }
    }

    // MARK: - Secondary Grid

    private var secondaryGrid: some View {
        VStack(spacing: Theme.Spacing.sm) {
            sectionLabel("MORE METRICS")
            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: Theme.Spacing.sm),
                          GridItem(.flexible(), spacing: Theme.Spacing.sm)],
                spacing: Theme.Spacing.sm
            ) {
                secondaryTile(
                    title: "Steps",
                    value: extended.stepsTrend.last.map { "\(Int($0.value).formattedWithSeparator)" } ?? "--",
                    unit: "today",
                    tint: dashHRVPurple,
                    trend: extended.stepsTrend,
                    metric: .steps
                )
                secondaryTile(
                    title: "Active Cal.",
                    value: extended.activeCalsTrend.last.map { "\(Int($0.value))" } ?? "--",
                    unit: "kcal today",
                    tint: Color(hex: "FF9F0A"),
                    trend: extended.activeCalsTrend,
                    metric: .activeCals
                )
                secondaryTile(
                    title: "Body Weight",
                    value: bodyWeightTileValue,
                    unit: prefs.weightUnit,
                    tint: dashCream,
                    trend: extended.bodyMassTrend,
                    metric: .bodyWeight
                )
                secondaryTile(
                    title: "VO2 Max",
                    value: extended.vo2Max.map { String(format: "%.0f", $0) } ?? "--",
                    unit: "ml/kg/min",
                    tint: Color(hex: "30D158"),
                    trend: [],
                    metric: .vo2Max
                )
                secondaryTile(
                    title: "Resp. Rate",
                    value: extended.respiratoryRate.map { String(format: "%.1f", $0) } ?? "--",
                    unit: "br/min",
                    tint: dashSleepCyan,
                    trend: extended.respiratoryTrend,
                    metric: .respiratoryRate
                )
                secondaryTile(
                    title: "Workout Load",
                    value: extended.recentWorkoutCount > 0 ? "\(extended.recentWorkoutCount)" : "--",
                    unit: "workouts / 7d",
                    tint: Color(hex: "FF453A"),
                    trend: extended.activeCalsTrend,
                    metric: .workoutLoad(count: extended.recentWorkoutCount)
                )
            }
        }
    }

    @ViewBuilder
    private func secondaryTile(
        title: String,
        value: String,
        unit: String,
        tint: Color,
        trend: [(date: Date, value: Double)],
        metric: MetricDetailSheet.Metric
    ) -> some View {
        Button {
            detailMetric = metric
        } label: {
            TintedMetricCard(tint: tint, cornerRadius: Theme.Radius.md) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(title.uppercased())
                            .font(Theme.Font.micro)
                            .foregroundStyle(dashWarmGray)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(dashWarmGray.opacity(0.35))
                    }

                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(value)
                            .font(Theme.Font.rounded(24, weight: .bold))
                            .foregroundStyle(tint)
                            .minimumScaleFactor(0.7)
                            .lineLimit(1)
                        Text(unit)
                            .font(.system(size: 9))
                            .foregroundStyle(tint.opacity(0.6))
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    // Mini sparkline
                    if !trend.isEmpty {
                        MiniBarChart(data: trend, color: tint)
                            .frame(height: 28)
                    }
                }
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Helpers

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(Theme.Font.micro)
            .foregroundStyle(dashWarmGray)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.Spacing.xs)
    }

    private var bodyWeightTileValue: String {
        guard let kg = extended.bodyMassKg else { return "--" }
        return prefs.weightUnit == "kg"
            ? String(format: "%.1f", kg)
            : String(format: "%.1f", kg * WeightConversion.lbPerKg)
    }

    private func currentValueString(_ metric: MetricDetailSheet.Metric) -> String {
        switch metric {
        case .sleep:           return metrics?.sleepHours.map { String(format: "%.1f", $0) } ?? "--"
        case .rhr:             return metrics?.restingHeartRate.map { "\(Int($0))" } ?? "--"
        case .hrv:             return metrics?.hrvMS.map { "\(Int($0))" } ?? "--"
        case .steps:           return extended.stepsTrend.last.map { "\(Int($0.value))" } ?? "--"
        case .activeCals:      return extended.activeCalsTrend.last.map { "\(Int($0.value))" } ?? "--"
        case .bodyWeight:      return bodyWeightTileValue
        case .vo2Max:          return extended.vo2Max.map { String(format: "%.0f", $0) } ?? "--"
        case .respiratoryRate: return extended.respiratoryRate.map { String(format: "%.1f", $0) } ?? "--"
        case .workoutLoad:     return "\(extended.recentWorkoutCount)"
        }
    }
}

// MARK: - BarLineChartView
// Primary card chart: semi-transparent vertical bars + line + dashed threshold line.

struct BarLineChartView: View {
    let data: [(date: Date, value: Double)]
    let color: Color
    let threshold: Double?
    let thresholdLabel: String

    private var values: [Double] { data.map(\.value) }

    private var maxVal: Double {
        var top = values.max() ?? 1
        if let t = threshold { top = max(top, t) }
        return top * 1.15
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let count = values.count
            guard count > 0, maxVal > 0 else { return AnyView(EmptyView()) }

            let barW  = (w / CGFloat(count)) * 0.55
            let slotW = w / CGFloat(count)

            return AnyView(
                ZStack(alignment: .topLeading) {
                    // Bars
                    ForEach(0..<count, id: \.self) { i in
                        let x    = CGFloat(i) * slotW + (slotW - barW) / 2
                        let barH = CGFloat(values[i] / maxVal) * h
                        Rectangle()
                            .fill(color.opacity(0.28))
                            .frame(width: barW, height: max(2, barH))
                            .position(x: x + barW / 2, y: h - barH / 2)
                    }

                    // Line connecting bar tops
                    if count >= 2 {
                        Path { path in
                            for (i, v) in values.enumerated() {
                                let x = CGFloat(i) * slotW + slotW / 2
                                let y = h - CGFloat(v / maxVal) * h
                                if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
                                else       { path.addLine(to: CGPoint(x: x, y: y)) }
                            }
                        }
                        .stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    }

                    // Threshold dashed line
                    if let t = threshold {
                        let ty = h - CGFloat(t / maxVal) * h
                        Path { path in
                            path.move(to: CGPoint(x: 0, y: ty))
                            path.addLine(to: CGPoint(x: w - 28, y: ty))
                        }
                        .stroke(Color.white.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))

                        if !thresholdLabel.isEmpty {
                            Text(thresholdLabel)
                                .font(.system(size: 8, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.45))
                                .position(x: w - 12, y: max(ty, 8))
                        }
                    }
                }
            )
        }
    }
}

// MARK: - MiniBarChart
// Compact bar chart for secondary tiles.

struct MiniBarChart: View {
    let data: [(date: Date, value: Double)]
    let color: Color

    private var values: [Double] {
        let raw = data.map(\.value)
        if raw.count >= 7 { return Array(raw.suffix(7)) }
        return Array(repeating: 0.0, count: 7 - raw.count) + raw
    }

    private var maxVal: Double { values.max() ?? 1 }

    var body: some View {
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(0..<7, id: \.self) { i in
                let h = maxVal > 0 ? max(3, CGFloat(values[i] / maxVal) * 24) : 3
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(color.opacity(i == 6 ? 0.9 : 0.4))
                    .frame(maxWidth: .infinity)
                    .frame(height: h)
            }
        }
        .frame(height: 28, alignment: .bottom)
    }
}

// MARK: - SparklineView

struct SparklineView: View {
    let data: [(date: Date, value: Double)]
    let color: Color

    var body: some View {
        GeometryReader { geo in
            if data.count >= 2 {
                let values = data.map(\.value)
                let minV = values.min() ?? 0
                let maxV = values.max() ?? 1
                let range = maxV - minV == 0 ? 1 : maxV - minV
                let w = geo.size.width
                let h = geo.size.height
                let step = w / CGFloat(values.count - 1)

                Path { path in
                    for (i, v) in values.enumerated() {
                        let x = CGFloat(i) * step
                        let y = h - CGFloat((v - minV) / range) * h
                        if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
                        else       { path.addLine(to: CGPoint(x: x, y: y)) }
                    }
                }
                .stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))

                Path { path in
                    for (i, v) in values.enumerated() {
                        let x = CGFloat(i) * step
                        let y = h - CGFloat((v - minV) / range) * h
                        if i == 0 { path.move(to: CGPoint(x: x, y: h)); path.addLine(to: CGPoint(x: x, y: y)) }
                        else { path.addLine(to: CGPoint(x: x, y: y)) }
                    }
                    path.addLine(to: CGPoint(x: w, y: h))
                    path.closeSubpath()
                }
                .fill(color.opacity(0.12))
            }
        }
    }
}
