import SwiftUI
import HealthKit

/// One reading from Apple Health over a day, a week, a month or a year, as a sheet of its own.
struct MetricDetailSheet: View {
    enum Metric: Identifiable {
        case sleep, rhr, hrv, steps, activeCals, bodyWeight, vo2Max, respiratoryRate
        case workoutLoad(count: Int)

        /// The names that links and widgets use.
        init?(link: String) {
            switch link.lowercased() {
            case "sleep": self = .sleep
            case "rhr", "pulse": self = .rhr
            case "hrv": self = .hrv
            case "steps": self = .steps
            default: return nil
            }
        }

        var id: String {
            switch self {
            case .sleep: "sleep"
            case .rhr: "rhr"
            case .hrv: "hrv"
            case .steps: "steps"
            case .activeCals: "activeCals"
            case .bodyWeight: "bodyWeight"
            case .vo2Max: "vo2Max"
            case .respiratoryRate: "respiratoryRate"
            case .workoutLoad: "workoutLoad"
            }
        }

        var title: String {
            switch self {
            case .sleep: "Sleep"
            case .rhr: "Resting pulse"
            case .hrv: "Heart rate variability"
            case .steps: "Steps"
            case .activeCals: "Active energy"
            case .bodyWeight: "Body weight"
            case .vo2Max: "VO2 max"
            case .respiratoryRate: "Breathing rate"
            case .workoutLoad: "Workouts"
            }
        }

        var role: DotRole {
            switch self {
            case .sleep: .sleep
            case .rhr: .pulse
            case .hrv: .hrv
            case .respiratoryRate: .breathing
            case .activeCals: .energy
            case .steps, .vo2Max, .workoutLoad: .training
            case .bodyWeight: .goalStep
            }
        }

        var explanation: String {
            switch self {
            case .sleep: "How long you slept each night. Nights below seven hours in a row usually show in training and mood before anywhere else."
            case .rhr: "Your pulse at rest. A few beats above your usual range for several days often goes with fatigue, stress or an illness on its way."
            case .hrv: "The variation between heartbeats. Compare it only with your own range, and read it as a trend. Movement, food, caffeine, heat and stress lower it during the day."
            case .steps: "Your movement outside of training."
            case .activeCals: "Energy spent on movement and training. Watches estimate it, so the direction says more than the number."
            case .bodyWeight: "Water, salt, carbohydrate and training move it from one day to the next. The direction over weeks is what counts."
            case .vo2Max: "An estimate of how much oxygen your body can use, from outdoor walks and runs with a watch. It changes over months."
            case .respiratoryRate: "Breaths per minute while you sleep. It barely changes from night to night, so a jump of several breaths stands out."
            case .workoutLoad: "How many workouts you finished in the last seven days. The dots show the energy spent on movement."
            }
        }

        var defaultPeriod: TimePeriod { isCumulative ? .day : .week }

        /// Amounts that add up over a day. The others are readings with an average.
        var isCumulative: Bool {
            switch self {
            case .steps, .activeCals: true
            default: false
            }
        }

        /// A value with its unit. Body weight arrives in kilograms.
        @MainActor func amount(_ value: Double, isPounds: Bool = false) -> String {
            switch self {
            case .sleep: Words.hours(value)
            case .rhr: "\(Words.whole(value)) bpm"
            case .hrv: "\(Words.whole(value)) ms"
            case .steps: "\(Words.whole(value)) steps"
            case .activeCals: "\(Words.whole(value)) kcal"
            case .bodyWeight: isPounds ? "\(Words.tenth(WeightConversion.lb(fromKg: value))) lb" : "\(Words.tenth(value)) kg"
            case .vo2Max: "\(Words.tenth(value)) ml/kg/min"
            case .respiratoryRate: "\(Words.tenth(value)) a minute"
            case .workoutLoad: TrendWords.count(Int(value), "workout", "workouts")
            }
        }
    }

    enum TimePeriod: String, CaseIterable {
        case day = "Day", week = "Week", month = "Month", year = "Year"
    }

    let metric: Metric
    let currentValue: String
    let extended: ExtendedHealthMetrics
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            MetricPage(metric: metric, currentValue: currentValue, extended: extended)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .tint(AtlasDesign.Ink.primary)
        .presentationBackground { AtlasRoom(isCalm: true) }
    }
}

struct MetricPage: View {
    typealias Metric = MetricDetailSheet.Metric
    typealias TimePeriod = MetricDetailSheet.TimePeriod
    let metric: Metric
    /// What the page before this one showed, until the readings arrive.
    let currentValue: String
    let extended: ExtendedHealthMetrics
    @Environment(UserPreferences.self) private var prefs
    @Environment(\.atlasPreviewMode) private var previewMode
    @Environment(\.openURL) private var openURL
    @State private var period: TimePeriod
    @State private var read: [TimePeriod: [(date: Date, value: Double)]] = [:]
    @State private var chosen: Int?

    init(metric: Metric, currentValue: String, extended: ExtendedHealthMetrics) {
        (self.metric, self.currentValue, self.extended) = (metric, currentValue, extended)
        _period = State(initialValue: metric.defaultPeriod)
    }

    var body: some View {
        let values = read[period] ?? [], isLoading = read[period] == nil && !previewMode, bars = bars(values)
        AtlasPage {
            VStack(alignment: .leading, spacing: AtlasDesign.Space.inset) {
                Picker("Period", selection: $period) { ForEach(TimePeriod.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                VStack(alignment: .leading, spacing: AtlasDesign.Space.hair) {
                    if let figure = figure(values) { Figure(value: figure, note: note(values)) }
                    if isLoading { Text("Reading Apple Health").font(.title3) } else if values.isEmpty { Text(currentValue.isEmpty || previewMode ? "No readings in this period." : "No readings in this period. The last one is \(currentValue).").font(.title3) }
                }
                DotChart(bars: bars, role: metric.role, form: isAmount ? .amount : .level, usual: usual, name: "\(metric.title), \(period.rawValue.lowercased())", tallest: 190, chosen: $chosen)
                if usual != nil { Text(metric.id == "sleep" ? "The light band is seven to nine hours." : "The light band is the middle half of the last week.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary) }
            }
            Text(metric.explanation).fixedSize(horizontal: false, vertical: true)
            Button { openURL(URL(string: "x-apple-health://")!) } label: { AtlasRow("Open Apple Health", detail: "All readings and where they come from", opens: true) }.buttonStyle(PressStyle())
        }
        .navigationTitle(metric.title).navigationBarTitleDisplayMode(.inline)
        .onChange(of: period) { chosen = nil }
        .task {
            guard !previewMode else { return }
            await withTaskGroup(of: (TimePeriod, [(date: Date, value: Double)]).self) { group in
                for period in TimePeriod.allCases { group.addTask { (period, await fetchData(for: period)) } }
                for await (period, values) in group { read[period] = values }
            }
        }
    }

    private var isAmount: Bool {
        if case .workoutLoad = metric { return true }
        return metric.isCumulative || metric.id == "sleep"
    }

    private func amount(_ value: Double) -> String {
        if case .workoutLoad = metric { return Metric.activeCals.amount(value) }
        return metric.amount(value, isPounds: prefs.weightUnit == "lb")
    }

    private func figure(_ values: [(date: Date, value: Double)]) -> String? {
        if case .workoutLoad(let count) = metric { return metric.amount(Double(count)) }
        guard !values.isEmpty else { return nil }
        let total = values.map(\.value).reduce(0, +)
        return amount(metric.isCumulative ? total : total / Double(values.count))
    }

    private func note(_ values: [(date: Date, value: Double)]) -> String {
        if case .workoutLoad = metric { return "in the last seven days" }
        return switch period {
        case .day: metric.isCumulative ? "today" : metric.id == "sleep" ? "last night" : "on average today"
        case .week: metric.isCumulative ? "in seven days" : "on average in seven days"
        case .month: metric.isCumulative ? "in thirty days" : "on average in thirty days"
        case .year: metric.isCumulative ? "in twelve months" : "on average in twelve months"
        }
    }

    private var usual: ClosedRange<Double>? {
        switch metric {
        case .sleep: return period == .day ? nil : 7...9
        case .rhr: return middle(extended.rhrTrend.map(\.value))
        case .hrv: return middle(extended.hrvTrend.map(\.value))
        default: return nil
        }
    }

    /// From the first to the third quarter. Fewer than five readings have no usual range.
    private func middle(_ values: [Double]) -> ClosedRange<Double>? {
        guard values.count >= 5 else { return nil }
        let sorted = values.sorted()
        return sorted[sorted.count / 4]...sorted[sorted.count * 3 / 4]
    }

    /// Every hour, day or month of the period has a place, also those without a reading.
    private func bars(_ values: [(date: Date, value: Double)]) -> [DotChart.Bar] {
        let calendar = Calendar.current, now = Date.now, today = calendar.startOfDay(for: now)
        let unit: Calendar.Component = period == .day ? .hour : period == .year ? .month : .day
        let count = switch period { case .day: metric.id == "sleep" ? 1 : 24; case .week: 7; case .month: 30; case .year: 12 }
        let first: Date? = switch period {
        case .day: today
        case .week: calendar.date(byAdding: .day, value: -6, to: today)
        case .month: calendar.date(byAdding: .day, value: -29, to: today)
        case .year: calendar.dateInterval(of: .month, for: now).flatMap { calendar.date(byAdding: .month, value: -11, to: $0.start) }
        }
        guard let first else { return [] }
        return (0..<count).compactMap { calendar.date(byAdding: unit, value: $0, to: first) }.map { start in
            let value = values.first { calendar.isDate($0.date, equalTo: start, toGranularity: unit) }?.value
            let name = switch period {
            case .day: metric.id == "sleep" ? "Last night" : start.formatted(date: .omitted, time: .shortened)
            case .week, .month: start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
            case .year: start.formatted(.dateTime.month(.wide).year())
            }
            return .init(value, name: name, text: value.map(amount) ?? "")
        }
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
