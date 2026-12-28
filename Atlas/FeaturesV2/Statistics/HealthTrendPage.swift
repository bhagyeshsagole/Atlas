import SwiftUI

/// Sleep, HRV and resting pulse from Apple Health over a longer time.
struct RecoveryDetailScreen: View {
    let vm: ProgressViewModel
    var userId: UUID?
    @State private var period = StatsPeriod.month
    @State private var anchor = Date.now
    @State private var trend = RecoveryTrend()
    @State private var loaded: TrainingPeriod?
    @State private var chosen: Int?
    @State private var isConnecting = false
    @State private var failed = false

    private var wanted: TrainingPeriod { period.trainingPeriod(anchor: anchor) }

    var body: some View {
        let whole = wanted.interval(), isRead = loaded == wanted
        let sleep = inside(trend.sleep, whole), hrv = inside(trend.hrv, whole), pulse = inside(trend.restingHeartRate, whole)
        AtlasPage {
            TrendLead(period: $period, anchor: $anchor, chosen: $chosen, figure: average(sleep).map(Words.hours), note: "a night", sentence: sentence(isRead, sleep, hrv, pulse),
                      bars: bars(sleep, whole) { Words.hours($0) }, role: .sleep, usual: 7...9, name: "Sleep over time")
            if isRead, sleep.isEmpty, hrv.isEmpty, pulse.isEmpty {
                if failed { Label("Couldn’t open Apple Health. Try again.", systemImage: "exclamationmark.triangle").font(.subheadline) }
                Button("Connect Apple Health") { connect() }.buttonStyle(AtlasActionStyle(emphasis: .primary, showsProgress: isConnecting)).disabled(isConnecting)
            }
            if !sleep.isEmpty { Text("The light band is seven to nine hours.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary) }
            reading("Heart rate variability", hrv, whole, unit: "ms", role: .hrv)
            reading("Resting pulse", pulse, whole, unit: "beats a minute", role: .pulse)
            if !hrv.isEmpty || !pulse.isEmpty { Text("The light band is the middle half of this period.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary) }
            AskRow(vm: vm, account: userId, topic: .recovery)
        }
        .navigationTitle("Health trends").navigationBarTitleDisplayMode(.inline)
        .task(id: wanted) { await load() }
    }

    @ViewBuilder private func reading(_ title: String, _ values: [(date: Date, value: Double)], _ whole: DateInterval, unit: String, role: DotRole) -> some View {
        if let average = average(values) {
            AtlasSection(title) {
                Figure(value: Words.whole(average), note: "\(unit) on average", isSmall: true)
                DotChart(bars: bars(values, whole) { "\(Words.whole($0)) \(unit)" }, role: role, form: .level, usual: middle(values.map(\.value)), name: title, tallest: 140, chosen: $chosen)
            }
        }
    }

    private func load() async {
        let request = wanted, value = await RecoveryTrend.load(in: request.interval())
        guard !Task.isCancelled, request == wanted else { return }
        (trend, loaded) = (value, request)
    }

    private func connect() {
        isConnecting = true
        Task {
            defer { isConnecting = false }
            do {
                try await HealthKitService.shared.requestAuthorization()
                failed = false
                await load()
            } catch { failed = true }
        }
    }

    private func inside(_ values: [(date: Date, value: Double)], _ whole: DateInterval) -> [(date: Date, value: Double)] { values.filter { whole.covers($0.date) && $0.value > 0 } }
    private func average(_ values: [(date: Date, value: Double)]) -> Double? { values.isEmpty ? nil : values.map(\.value).reduce(0, +) / Double(values.count) }

    /// From the first to the third quarter of the readings. Too few of them have no usual range.
    private func middle(_ values: [Double]) -> ClosedRange<Double>? {
        guard values.count >= 7 else { return nil }
        let sorted = values.sorted()
        return sorted[sorted.count / 4]...sorted[sorted.count * 3 / 4]
    }

    /// One place for each day of a week or a month, or for each month of a year.
    private func bars(_ values: [(date: Date, value: Double)], _ whole: DateInterval, text: (Double) -> String) -> [DotChart.Bar] {
        let calendar = Calendar.current, byMonth = period == .year || period == .overall
        let places = byMonth ? period.bars(anchor) : (0..<max(calendar.dateComponents([.day], from: whole.start, to: whole.end).day ?? 0, 0)).compactMap { day in
            calendar.date(byAdding: .day, value: day, to: whole.start).flatMap { start in calendar.date(byAdding: .day, value: 1, to: start).map { DateInterval(start: start, end: $0) } }
        }
        return places.map { place in
            let mean = average(values.filter { place.covers($0.date) }), name = byMonth ? place.start.formatted(.dateTime.month(.wide).year()) : place.start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
            return DotChart.Bar(mean, name: name, text: mean.map { text($0) + (byMonth ? " on average" : "") } ?? "")
        }
    }

    private func sentence(_ isRead: Bool, _ sleep: [(date: Date, value: Double)], _ hrv: [(date: Date, value: Double)], _ pulse: [(date: Date, value: Double)]) -> String {
        guard isRead else { return "Reading Apple Health" }
        guard !sleep.isEmpty || !hrv.isEmpty || !pulse.isEmpty else { return "No readings from Apple Health for this period." }
        guard !sleep.isEmpty else { return "No nights with sleep in this period." }
        return "\(sleep.filter { $0.value >= 7 }.count) of \(TrendWords.count(sleep.count, "night", "nights")) had seven hours or more."
    }
}
