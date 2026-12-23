import SwiftUI
import HealthKit

// MARK: - Design tokens (mirrors Stats / HealthDashboardSheet palette)
private let detailCream     = Color(hex: "F5F0E8")
private let detailWarmGray  = Color(hex: "A39888")

// MARK: - MetricDetailSheet
// Full detail view for a single health metric. Opened from HealthDashboardSheet tiles.

struct MetricDetailSheet: View {

    enum Metric: Identifiable {
        case sleep
        case rhr
        case hrv
        case steps
        case activeCals
        case bodyWeight
        case vo2Max
        case respiratoryRate
        case workoutLoad(count: Int)

        var id: String {
            switch self {
            case .sleep:           return "sleep"
            case .rhr:             return "rhr"
            case .hrv:             return "hrv"
            case .steps:           return "steps"
            case .activeCals:      return "activeCals"
            case .bodyWeight:      return "bodyWeight"
            case .vo2Max:          return "vo2Max"
            case .respiratoryRate: return "respiratoryRate"
            case .workoutLoad:     return "workoutLoad"
            }
        }

        var title: String {
            switch self {
            case .sleep:            return "Sleep"
            case .rhr:              return "Resting Heart Rate"
            case .hrv:              return "Heart Rate Variability"
            case .steps:            return "Step Count"
            case .activeCals:       return "Active Calories"
            case .bodyWeight:       return "Body Weight"
            case .vo2Max:           return "VO2 Max"
            case .respiratoryRate:  return "Respiratory Rate"
            case .workoutLoad:      return "Workout Load"
            }
        }

        var color: Color {
            switch self {
            case .sleep:            return Theme.metricSleep
            case .rhr:              return Theme.metricRHR
            case .hrv:              return Theme.metricHRV
            case .steps:            return Theme.metricHRV
            case .activeCals:       return Theme.metricCalories
            case .bodyWeight:       return Theme.textPrimary
            case .vo2Max:           return Theme.accent
            case .respiratoryRate:  return Theme.metricSleep
            case .workoutLoad:      return Theme.metricActiveCals
            }
        }

        var explanation: String {
            switch self {
            case .sleep:
                return "Sleep reflects how much recovery your body actually got overnight and is one of the strongest signals for training quality, energy, mood, and performance the next day."
            case .rhr:
                return "Resting heart rate shows how recovered or stressed your body is relative to your normal baseline, and a higher-than-usual number often means fatigue, stress, illness, or incomplete recovery."
            case .hrv:
                return "HRV is most useful as a consistent morning or overnight trend against your own baseline. Daytime values often drop from standing, movement, food, caffeine, heat, screens, and stress, so do not treat random daytime dips as recovery failures."
            case .steps:
                return "Steps show your baseline daily movement outside formal workouts, and this helps track general activity, recovery circulation, and how active you really are across the day."
            case .activeCals:
                return "Active calories show how much output your body produced through movement and training, which gives useful context for recovery, fueling, and overall workload."
            case .bodyWeight:
                return "Body weight trend helps show whether your body composition is moving in the direction you want, and the trend matters much more than any single day because hydration, carbs, sodium, and training can shift body weight quickly."
            case .vo2Max:
                return "VO2 max reflects your longer-term aerobic fitness and endurance capacity, and over time it helps show whether your engine is improving even if daily performance varies."
            case .respiratoryRate:
                return "Respiratory rate during sleep can act as a subtle recovery and wellness signal, and unusual increases can sometimes reflect stress, fatigue, poor recovery, or the early signs of getting sick."
            case .workoutLoad:
                return "Workout load gives context to how much training stress you have accumulated recently, which helps explain when your body feels fresh, flat, or overloaded."
            }
        }

        var defaultPeriod: TimePeriod {
            switch self {
            case .steps, .activeCals: return .day
            default: return .week
            }
        }

        var isCumulative: Bool {
            switch self {
            case .steps, .activeCals: return true
            default: return false
            }
        }

        var unit: String {
            switch self {
            case .sleep:            return "hrs"
            case .rhr:              return "bpm"
            case .hrv:              return "ms"
            case .steps:            return "steps"
            case .activeCals:       return "kcal"
            case .bodyWeight:       return "kg"
            case .vo2Max:           return "ml/kg/min"
            case .respiratoryRate:  return "br/min"
            case .workoutLoad:      return "workouts"
            }
        }
    }

    // Internal period enum mirrors HealthKitService.TimePeriod
    enum TimePeriod: String, CaseIterable {
        case day = "D", week = "W", month = "M", year = "Y"
        var label: String { rawValue }
    }

    let metric: Metric
    let currentValue: String
    let extended: ExtendedHealthMetrics

    @Environment(\.dismiss) private var dismiss
    @Environment(UserPreferences.self) private var prefs
    @Environment(\.atlasPreviewMode) private var previewMode
    @State private var selectedPeriod: TimePeriod
    @State private var periodData: [TimePeriod: [(date: Date, value: Double)]] = [:]
    @State private var isLoading = false

    init(metric: Metric, currentValue: String, extended: ExtendedHealthMetrics) {
        self.metric = metric
        self.currentValue = currentValue
        self.extended = extended
        _selectedPeriod = State(initialValue: metric.defaultPeriod)
    }

    private var displayData: [(date: Date, value: Double)] {
        let raw = periodData[selectedPeriod] ?? []
        if case .bodyWeight = metric, prefs.weightUnit == "lb" {
            return raw.map { ($0.date, $0.value * WeightConversion.lbPerKg) }
        }
        return raw
    }

    private var metricUnitText: String {
        if case .bodyWeight = metric {
            return prefs.weightUnit
        }
        return metric.unit
    }

    private var summaryLabel: String {
        switch metric {
        case .steps, .activeCals: return "TOTAL"
        default: return "AVERAGE"
        }
    }

    private var summaryValue: String {
        guard !displayData.isEmpty else { return currentValue }
        let vals = displayData.map(\.value)
        if metric.isCumulative {
            let total = vals.reduce(0, +)
            switch metric {
            case .steps: return "\(Int(total).formattedWithSeparator)"
            case .activeCals: return "\(Int(total))"
            default: return String(format: "%.0f", total)
            }
        } else {
            let avg = vals.reduce(0, +) / Double(vals.count)
            switch metric {
            case .sleep: return String(format: "%.1f", avg)
            case .bodyWeight: return String(format: "%.1f", avg)
            case .respiratoryRate: return String(format: "%.1f", avg)
            default: return "\(Int(avg))"
            }
        }
    }

    private var threshold: Double? {
        switch metric {
        case .sleep: return 7.0
        case .rhr:   return extended.rhrTrend.average
        case .hrv:   return extended.hrvTrend.average
        default:     return nil
        }
    }

    private var thresholdLabel: String {
        guard let t = threshold else { return "" }
        switch metric {
        case .sleep: return String(format: "%.0fh", t)
        case .rhr:   return "\(Int(t))"
        case .hrv:   return "\(Int(t))"
        default:     return ""
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
                    Spacer().frame(height: Theme.Spacing.xs)

                    // ── Time period selector ───────────────────────────
                    periodSelector

                    // ── Summary value ──────────────────────────────────
                    summarySection

                    // ── Chart ──────────────────────────────────────────
                    chartSection

                    // ── Open in Health ─────────────────────────────────
                    openHealthButton

                    // ── Explanation ────────────────────────────────────
                    Text(metric.explanation)
                        .font(Theme.Font.callout)
                        .foregroundStyle(detailWarmGray)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, Theme.Spacing.xs)

                    Spacer().frame(height: Theme.Spacing.xxl)
                }
                .padding(.horizontal, Theme.Spacing.md)
            }
            .background(Color.black.ignoresSafeArea())
            .navigationTitle(metric.title)
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(detailWarmGray)
                            .symbolRenderingMode(.hierarchical)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .task {
            guard !previewMode else { return }
            await loadAllPeriods()
        }
    }

    // MARK: - Period Selector

    private var periodSelector: some View {
        HStack(spacing: 6) {
            ForEach(TimePeriod.allCases, id: \.self) { p in
                let selected = selectedPeriod == p
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) { selectedPeriod = p }
                } label: {
                    Text(p.label)
                        .font(.system(size: 13, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? metric.color : detailWarmGray)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(selected ? metric.color.opacity(0.15) : Color.white.opacity(0.04))
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color.white.opacity(0.06))
        )
    }

    // MARK: - Summary Section

    private var summarySection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(summaryLabel)
                .font(Theme.Font.micro)
                .foregroundStyle(detailWarmGray)
                .tracking(0.8)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(summaryValue)
                    .font(Theme.Font.rounded(48, weight: .bold))
                    .foregroundStyle(detailCream)
                    .contentTransition(.numericText())
                Text(metricUnitText)
                    .font(Theme.Font.callout)
                    .foregroundStyle(detailWarmGray)
            }
            Text(periodSubtitle)
                .font(Theme.Font.caption)
                .foregroundStyle(detailWarmGray)
        }
        .padding(.horizontal, Theme.Spacing.xs)
    }

    private var periodSubtitle: String {
        switch selectedPeriod {
        case .day:   return "Today"
        case .week:  return "Last 7 days"
        case .month: return "Last 30 days"
        case .year:  return "Last 12 months"
        }
    }

    // MARK: - Chart Section

    private var chartSection: some View {
        TintedMetricCard(tint: metric.color) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                if isLoading {
                    HStack { Spacer(); ProgressView().tint(metric.color); Spacer() }
                        .frame(height: 200)
                } else if displayData.isEmpty {
                    HStack {
                        Spacer()
                        Text("No data available")
                            .font(Theme.Font.caption)
                            .foregroundStyle(detailWarmGray)
                        Spacer()
                    }
                    .frame(height: 200)
                } else {
                    BarChartView(
                        data: displayData,
                        color: metric.color,
                        threshold: threshold,
                        thresholdLabel: thresholdLabel,
                        period: selectedPeriod,
                        metricUnit: metricUnitText
                    )
                    .frame(height: 200)
                }
            }
            .padding(Theme.Spacing.md)
        }
    }

    // MARK: - Open in Health button

    private var openHealthButton: some View {
        Button {
            UIApplication.shared.open(URL(string: "x-apple-health://")!)
        } label: {
            HStack {
                Image(systemName: "heart.fill")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(metric.color)
                Text("View All \(metric.title) Metrics")
                    .font(Theme.Font.callout)
                    .foregroundStyle(detailCream)
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(detailWarmGray)
            }
            .padding(Theme.Spacing.md)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                    .fill(Color.white.opacity(0.06))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                            .stroke(metric.color.opacity(0.15), lineWidth: 0.5)
                    )
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Data Loading

    private func loadAllPeriods() async {
        isLoading = true
        await withTaskGroup(of: (TimePeriod, [(date: Date, value: Double)]).self) { group in
            for period in TimePeriod.allCases {
                group.addTask {
                    let data = await self.fetchData(for: period)
                    return (period, data)
                }
            }
            for await (p, data) in group {
                periodData[p] = data
            }
        }
        isLoading = false
    }

    private func fetchData(for period: TimePeriod) async -> [(date: Date, value: Double)] {
        let hk = HealthKitService.shared
        let hkPeriod = hkTimePeriod(period)
        switch metric {
        case .sleep:
            return await hk.fetchSleepPeriodData(period: hkPeriod)
        case .rhr:
            return await hk.fetchPeriodData(identifier: .restingHeartRate, unit: .count().unitDivided(by: .minute()), period: hkPeriod, isCumulative: false)
        case .hrv:
            return await hk.fetchPeriodData(identifier: .heartRateVariabilitySDNN, unit: .secondUnit(with: .milli), period: hkPeriod, isCumulative: false)
        case .steps:
            return await hk.fetchPeriodData(identifier: .stepCount, unit: .count(), period: hkPeriod, isCumulative: true)
        case .activeCals:
            return await hk.fetchPeriodData(identifier: .activeEnergyBurned, unit: .kilocalorie(), period: hkPeriod, isCumulative: true)
        case .bodyWeight:
            return await hk.fetchPeriodData(identifier: .bodyMass, unit: .gramUnit(with: .kilo), period: hkPeriod, isCumulative: false)
        case .vo2Max:
            let vo2Unit = HKUnit.literUnit(with: .milli).unitDivided(by: HKUnit.gramUnit(with: .kilo).unitMultiplied(by: HKUnit.minute()))
            return await hk.fetchPeriodData(identifier: .vo2Max, unit: vo2Unit, period: hkPeriod, isCumulative: false)
        case .respiratoryRate:
            return await hk.fetchPeriodData(identifier: .respiratoryRate, unit: .count().unitDivided(by: .minute()), period: hkPeriod, isCumulative: false)
        case .workoutLoad:
            // Use active cals as proxy for workload trend
            return await hk.fetchPeriodData(identifier: .activeEnergyBurned, unit: .kilocalorie(), period: hkPeriod, isCumulative: true)
        }
    }

    private func hkTimePeriod(_ p: TimePeriod) -> HealthKitService.TimePeriod {
        switch p {
        case .day:   return .day
        case .week:  return .week
        case .month: return .month
        case .year:  return .year
        }
    }
}

// MARK: - BarChartView
// Vertical bars + optional threshold line + x-axis labels.

struct BarChartView: View {

    let data: [(date: Date, value: Double)]
    let color: Color
    let threshold: Double?
    let thresholdLabel: String
    let period: MetricDetailSheet.TimePeriod
    let metricUnit: String

    private var values: [Double] { data.map(\.value) }
    private var maxVal: Double { (values.max() ?? 1) * 1.15 }  // 15% headroom

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height - 20  // reserve bottom for labels
            let count = data.count
            guard count > 0 else { return AnyView(EmptyView()) }

            let barWidth = (w / CGFloat(count)) * 0.6
            let gap      = (w / CGFloat(count)) * 0.4

            return AnyView(
                ZStack(alignment: .topLeading) {
                    // Grid lines (3 lines at 25%, 50%, 75%)
                    ForEach([0.25, 0.5, 0.75], id: \.self) { frac in
                        Path { path in
                            let y = h * (1 - frac)
                            path.move(to: CGPoint(x: 0, y: y))
                            path.addLine(to: CGPoint(x: w, y: y))
                        }
                        .stroke(Color.white.opacity(0.06), lineWidth: 1)
                    }

                    // Bars
                    ForEach(0..<count, id: \.self) { i in
                        let x = CGFloat(i) * (w / CGFloat(count)) + gap / 2
                        let barH = maxVal > 0 ? CGFloat(values[i] / maxVal) * h : 0
                        let y = h - barH

                        Rectangle()
                            .fill(color.opacity(0.35))
                            .frame(width: barWidth, height: max(2, barH))
                            .position(x: x + barWidth / 2, y: y + barH / 2)
                    }

                    // Line overlay (only if ≥2 points)
                    if count >= 2 {
                        Path { path in
                            for (i, v) in values.enumerated() {
                                let x = CGFloat(i) * (w / CGFloat(count)) + gap / 2 + barWidth / 2
                                let y = maxVal > 0 ? h - CGFloat(v / maxVal) * h : h
                                if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
                                else       { path.addLine(to: CGPoint(x: x, y: y)) }
                            }
                        }
                        .stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    }

                    // Threshold dashed line
                    if let t = threshold, maxVal > 0 {
                        let ty = h - CGFloat(t / maxVal) * h
                        Path { path in
                            path.move(to: CGPoint(x: 0, y: ty))
                            path.addLine(to: CGPoint(x: w - 32, y: ty))
                        }
                        .stroke(Color.white.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))

                        Text(thresholdLabel)
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.5))
                            .position(x: w - 12, y: ty)
                    }

                    // X-axis date labels (show every nth label to avoid crowding)
                    ForEach(xLabelIndices(count: count), id: \.self) { i in
                        let x = CGFloat(i) * (w / CGFloat(count)) + gap / 2 + barWidth / 2
                        Text(xLabel(for: data[i].date))
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(Theme.textSecondary)
                            .position(x: x, y: h + 10)
                    }
                }
            )
        }
    }

    private func xLabelIndices(count: Int) -> [Int] {
        guard count > 0 else { return [] }
        if count <= 7 { return Array(0..<count) }
        let step = max(1, count / 6)
        var indices: [Int] = []
        var i = 0
        while i < count {
            indices.append(i)
            i += step
        }
        if indices.last != count - 1 { indices.append(count - 1) }
        return indices
    }

    private func xLabel(for date: Date) -> String {
        switch period {
        case .day:   return DateFormatter.cached("ha").string(from: date).lowercased()
        case .week:  return DateFormatter.cached("EEE").string(from: date)
        case .month: return DateFormatter.cached("d").string(from: date)
        case .year:  return DateFormatter.cached("MMM").string(from: date)
        }
    }
}

// MARK: - Int formatted helper (reuse)

extension Int {
    var formattedWithSeparator: String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        return f.string(from: NSNumber(value: self)) ?? "\(self)"
    }
}
