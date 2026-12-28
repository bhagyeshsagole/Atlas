import SwiftUI

extension Vital {
    var readingName: String {
        switch self {
        case .hrvSDNN: "HRV (SDNN)"
        case .hrvRMSSD: "HRV (RMSSD)"
        case .sleepHours: "Sleep"
        case .restingHeartRate: "Resting heart rate"
        case .respiratoryRate: "Breathing rate"
        }
    }
    var readingUnit: String {
        switch self {
        case .hrvSDNN, .hrvRMSSD: "ms"
        case .sleepHours: "h"
        case .restingHeartRate: "bpm"
        case .respiratoryRate: "breaths/min"
        }
    }
    func amount(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1))) + " " + readingUnit
    }
}

extension DataSource {
    var deviceName: String {
        switch self {
        case .appleWatch: "Apple Watch"
        case .phone: "iPhone"
        case .manual: "Manual entry"
        case .other(let name): name
        case .whoop: "WHOOP"
        }
    }
}

/// No readings yet: what connecting brings, and the way there.
struct ConnectReadings: View {
    let recovery: RecoveryStore
    @State private var asking = false
    @State private var failed = false
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            DotView(picture: .levels([], palette: Look.shared.palette)).frame(maxWidth: .infinity, maxHeight: 130).accessibilityHidden(true)
            Text(failed ? "Couldn’t open Apple Health. Try connecting again." : "No readings yet. Connect Apple Health to see your sleep and pulse here.").font(.title3)
            Button("Connect Apple Health") {
                asking = true
                Task {
                    defer { asking = false }
                    do {
                        try await HealthKitService.shared.requestAuthorization()
                        failed = false
                        await recovery.load()
                    } catch { failed = true }
                }
            }.disabled(asking).buttonStyle(AtlasActionStyle(emphasis: .primary, showsProgress: asking))
        }
    }
}

extension Baseline {
    /// How far a reading is from normal, in usual distances. Between -1 and 1 is a normal day.
    func distance(_ value: Double) -> Double {
        let away = isLogNormal ? log(max(value, 0.0001) / max(center, 0.0001)) : value - center
        return spread > 0 ? away / spread : 0
    }

    var usual: ClosedRange<Double> {
        let low = isLogNormal ? center * exp(-spread) : center - spread, high = isLogNormal ? center * exp(spread) : center + spread
        return min(low, high)...max(low, high)
    }
}

extension DotPicture {
    /// One block for each reading of the body. The middle rows are the usual range, the mark is today. Nil means no reading or no normal yet.
    static func levels(_ readings: [(role: DotRole, distance: Double?)], palette: DotPalette) -> DotPicture {
        let shown = readings.isEmpty ? [(DotRole.hrv, nil), (.pulse, nil), (.breathing, nil)] : readings, rows = 11, thick = 28 / max(shown.count, 1), step = thick + 1
        return grid(columns: shown.count * step - 1, rows: rows, palette: palette) { x, y in
            guard x % step < thick else { return nil }
            let reading = shown[x / step], at = reading.distance.map { min(max(5 - Int(($0 * 1.5).rounded()), 0), rows - 1) }
            return Cell(reading.role, lit: at == y ? 1 : 0, hint: reading.distance != nil && (4...6).contains(y) ? 1 : 0, part: x / step + 1)
        }
    }
}

extension Vital {
    var role: DotRole {
        switch self {
        case .hrvSDNN, .hrvRMSSD: .hrv
        case .sleepHours: .energy
        case .restingHeartRate: .pulse
        case .respiratoryRate: .breathing
        }
    }
}

extension RecoveryScore {
    var titleText: String {
        switch band {
        case .ready: "Ready to train"
        case .steady: "Steady"
        case .easy: "Take it easy"
        case .rest: "Rest day"
        }
    }
    var direction: String {
        switch band {
        case .ready: "Start with the session you planned."
        case .steady: "Warm up and see how the first few minutes feel."
        case .easy: "Consider a shorter or lighter session."
        case .rest: "Sick mode is on. Your score is paused."
        }
    }
}

struct RecoverySummary: View {
    let value: RecoveryScore
    var animate = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let score = value.score { Figure(value: score.formatted(), note: "of 100") }
            Text(value.titleText).font(.title3.weight(.medium)).accessibilityLabel(value.titleText + (value.score.map { ", \($0) out of 100" } ?? ""))
            Text(value.direction).foregroundStyle(AtlasDesign.Ink.secondary)
        }
        .foregroundStyle(AtlasDesign.Ink.primary).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// How the body answered: heart rate variability, pulse and breathing against the usual.
struct RecoveryPage: View {
    let stores: AthleteStores
    var now = Date()
    @State private var picture: UIImage?
    @State private var share = false
    @State private var error = false
    private var model: RecoveryStore { stores.recovery }

    private func today(_ vital: Vital) -> DailyVital.Day? { model.vitals[vital]?.days.first { Calendar.current.isDate($0.day, inSameDayAs: now) } }

    /// Today's readings and their distance from normal. The strap and the watch measure HRV in two ways, and only one of them shows.
    private var levels: [(vital: Vital, distance: Double?)] {
        let hrv: Vital = today(.hrvRMSSD) != nil || model.vitals[.hrvSDNN]?.days.isEmpty != false && model.vitals[.hrvRMSSD]?.days.isEmpty == false ? .hrvRMSSD : .hrvSDNN
        return [hrv, .restingHeartRate, .respiratoryRate].map { vital in (vital, today(vital).flatMap { day in model.baseline(vital, window: 28).map { $0.distance(day.value) } }) }
    }

    private var dots: DotPicture { .levels(levels.map { ($0.vital.role, $0.distance) }, palette: Look.shared.palette) }

    private var meaning: String {
        levels.map { level in "\(level.vital.readingName) \(level.distance.map { abs($0) <= 1 ? "in your usual range" : $0 > 0 ? "above your usual range" : "below your usual range" } ?? "without a comparison yet")" }.joined(separator: ", ")
    }

    var body: some View {
        AtlasPage {
            AthleteState(state: model.score, name: "recovery", retry: { await model.load() }) { score in
                VStack(alignment: .leading, spacing: 16) {
                    DotView(picture: dots).frame(maxWidth: .infinity, maxHeight: 150).accessibilityElement().accessibilityLabel(meaning).accessibilityAddTraits(.isImage)
                    HStack { ForEach(levels, id: \.vital) { level in Text(level.vital.shortName).lineLimit(1).minimumScaleFactor(0.5).frame(maxWidth: .infinity, alignment: .leading) } }.font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary).accessibilityHidden(true)
                    RecoverySummary(value: score, animate: true)
                }
                AtlasSection("What moved it") {
                    VStack(spacing: 0) { ForEach(score.drivers.indices, id: \.self) { driver(score.drivers[$0]) } }
                    Text(score.isSingleSource ? "Only one kind of reading was there today." : "Atlas is \(score.confidence.words) of this score.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
                }
            } empty: {
                ConnectReadings(recovery: model)
            }
            if case .insufficientData = model.score { DotView(picture: dots).frame(maxWidth: .infinity, maxHeight: 150).accessibilityHidden(true) }
            AtlasSection("Today’s readings") { VStack(spacing: 0) { VitalLinks(model: model, now: now, editable: stores.sharing.scope.canEdit) } }
            AtlasSection("What they are") {
                VStack(alignment: .leading, spacing: 14) { ForEach(levels.compactMap(\.vital.meaning), id: \.self) { Text($0) } }.foregroundStyle(AtlasDesign.Ink.secondary)
            }
            VStack(spacing: 0) {
                StrapDayLink(stores: stores, now: now)
                NavigationLink { SleepPage(stores: stores, now: now) } label: { AtlasRow("Sleep and bedtime", opens: true) }
                if stores.sharing.scope.canEdit {
                    NavigationLink { DayJournal(stores: stores) } label: { AtlasRow("Journal", detail: "What the day before was like", opens: true) }
                    NavigationLink { TrainingModes(recovery: model) } label: { AtlasRow("Training modes", detail: "Sick, travel, vacation, injury", opens: true) }
                }
            }
            .buttonStyle(PressStyle())
            Text("Recovery is an insight for training. It says nothing about illness.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
        }
        .navigationTitle("Recovery").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let value = model.score.value, stores.sharing.scope.canEdit {
                Button("Share recovery", systemImage: "square.and.arrow.up") {
                    let snapshot = VStack(alignment: .leading, spacing: 20) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("Atlas").font(.system(.title, design: .serif, weight: .bold))
                            Spacer()
                            Text(now.formatted(date: .long, time: .omitted)).foregroundStyle(AtlasDesign.Ink.secondary)
                        }
                        DotPicture.still(dots)
                        RecoverySummary(value: value)
                    }
                    .padding(28).frame(width: 380).foregroundStyle(AtlasDesign.Ink.primary).background { AtlasRoom() }
                    let renderer = ImageRenderer(content: snapshot.asPicture())
                    renderer.scale = 3
                    picture = renderer.uiImage
                    error = picture == nil
                    share = !error
                }
            }
        }
        .sheet(isPresented: $share) { if let picture { ActivityShareSheet(items: [picture]) } }
        .alert("Couldn’t prepare the image. Try sharing again.", isPresented: $error) { Button("OK") {} }
    }

    @ViewBuilder private func driver(_ item: RecoveryScore.Driver) -> some View {
        let kind: Vital? = switch item.kind {
        case .sleep: .sleepHours
        case .hrv: [Vital.hrvRMSSD, .hrvSDNN].first { vital in
            model.vitals[vital]?.days.contains { Calendar.current.isDate($0.day, inSameDayAs: now)
                && $0.source == item.source && $0.value == item.value } == true
        }
        case .restingHeartRate: .restingHeartRate
        default: nil
        }
        if let kind {
            NavigationLink { VitalPage(recovery: model, vital: kind, editable: stores.sharing.scope.canEdit) } label: {
                AtlasRow(kind.readingName, detail: item.usual.map { "\(kind.amount($0)) \(kind == .sleepHours ? "needed" : "usual")" + (item.source.map { ", \($0.deviceName)" } ?? "") }, value: item.value.map(kind.amount), opens: true)
            }
            .buttonStyle(PressStyle())
        } else {
            AtlasRow(item.kind == .illness ? "Sick mode is on" : item.kind == .load ? "Training load of the last days" : "Heart rate variability")
        }
    }
}

extension Confidence {
    var words: String { switch self { case .high: "sure"; case .medium: "fairly sure"; case .low: "not very sure" } }
}

extension Vital {
    /// What the reading is, for someone who sees it for the first time.
    var meaning: String? {
        switch self {
        case .hrvSDNN, .hrvRMSSD: BodyResponse.Sign.hrv.meaning
        case .sleepHours: nil
        case .restingHeartRate: BodyResponse.Sign.restingPulse.meaning
        case .respiratoryRate: BodyResponse.Sign.breathing.meaning
        }
    }

    /// For small places under a picture.
    var shortName: String {
        switch self {
        case .hrvSDNN, .hrvRMSSD: "HRV"
        case .sleepHours: "Sleep"
        case .restingHeartRate: "Pulse"
        case .respiratoryRate: "Breathing"
        }
    }
}

/// Every kind of reading with today's value. It fits in a page and in a form.
struct VitalLinks: View {
    let model: RecoveryStore
    let now: Date
    let editable: Bool

    var body: some View {
        ForEach(Vital.allCases, id: \.self) { vital in
            let today = model.vitals[vital]?.days.first { Calendar.current.isDate($0.day, inSameDayAs: now) }
            NavigationLink { VitalPage(recovery: model, vital: vital, editable: editable) } label: {
                AtlasRow(vital.readingName, detail: today?.source.deviceName, value: today.map { vital.amount($0.value) } ?? (model.sources(of: vital).isEmpty ? "No readings" : "Not today"), opens: true)
            }
            .buttonStyle(PressStyle())
        }
    }
}

struct VitalPage: View {
    let recovery: RecoveryStore
    let vital: Vital
    let editable: Bool
    @State private var span = ChartRange.month
    @State private var window = 28
    @State private var chosen: Int?
    private var baseline: Baseline? { recovery.baseline(vital, window: window) }

    /// One place for each day, so a missing day stays an open place.
    private var bars: [DotChart.Bar] {
        let calendar = Calendar.current, series = recovery.chart(vital, span)
        guard let last = series.points.last?.date else { return [] }
        let days = span == .week ? 7 : span == .month ? 30 : 90, byDay = Dictionary(series.points.map { (calendar.startOfDay(for: $0.date), $0.value) }, uniquingKeysWith: { $1 })
        let end = calendar.startOfDay(for: last)
        return (0..<days).compactMap { calendar.date(byAdding: .day, value: $0 + 1 - days, to: end) }.map { day in
            .init(byDay[day], name: day.formatted(.dateTime.weekday().day().month()), text: byDay[day].map(vital.amount) ?? "")
        }
    }

    var body: some View {
        let bars = bars, at = chosen ?? bars.lastIndex { $0.value != nil }, reading = at.flatMap { bars.indices.contains($0) ? bars[$0] : nil }
        AtlasPage {
            if bars.isEmpty {
                EmptyPicture(picture: .chart(Array(repeating: .init(nil, name: "", text: ""), count: 30), role: vital.role, form: .level, palette: Look.shared.palette), sentence: "No readings in this period.")
                if recovery.sources(of: vital).isEmpty && editable { ConnectReadings(recovery: recovery) }
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    DotChart(bars: bars, role: vital.role, form: vital == .sleepHours ? .amount : .level, usual: baseline?.usual, name: vital.readingName, chosen: $chosen)
                    VStack(alignment: .leading, spacing: 4) {
                        Figure(value: reading?.value.map(vital.amount) ?? "Nothing", note: reading?.name)
                        Text(sentence(reading?.value)).font(.title3)
                    }
                    if let meaning = vital.meaning { Text(meaning).foregroundStyle(AtlasDesign.Ink.secondary) }
                }
            }
            Picker("Period", selection: $span) {
                Text("Week").tag(ChartRange.week)
                Text("Month").tag(ChartRange.month)
                Text("Quarter").tag(ChartRange.quarter)
            }.pickerStyle(.segmented)
            AtlasPanel {
                VStack(alignment: .leading, spacing: 8) {
                    choice("Compare with") { Picker("Compare with", selection: $window) { ForEach(Baseline.windows, id: \.self) { Text("The last \($0) days").tag($0) } } }
                    if editable {
                        choice("Device") {
                            Picker("Device", selection: Binding(get: { recovery.choices[vital] }, set: {
                                recovery.choose($0, for: vital)
                                HapticPlayer.shared.play(.tick)
                            })) {
                                Text("Automatic").tag(nil as DataSource?)
                                ForEach(recovery.sources(of: vital), id: \.source) { source, count in Text("\(source.deviceName), \(count) days").tag(Optional(source)) }
                            }
                        }
                    }
                    if let baseline { Text("Your usual comes from \(baseline.count) readings, so Atlas is \(baseline.confidence.words) of it.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary) }
                }
            }
            let entries = recovery.readings.filter { $0.vital == vital }.sorted { $0.day > $1.day }
            if !entries.isEmpty {
                AtlasSection("All readings") {
                    LazyVStack(spacing: 0) { ForEach(entries.indices, id: \.self) { AtlasRow(entries[$0].day.formatted(date: .abbreviated, time: .omitted), detail: entries[$0].source.deviceName, value: vital.amount(entries[$0].value)) } }
                }
            }
        }
        .navigationTitle(vital.readingName).navigationBarTitleDisplayMode(.inline)
        .onChange(of: span) { _, _ in chosen = nil }
    }

    private func choice(_ title: String, @ViewBuilder picker: () -> some View) -> some View {
        HStack { Text(title); Spacer(minLength: 8); picker().labelsHidden() }.frame(minHeight: 44)
    }

    private func sentence(_ value: Double?) -> String {
        guard let value else { return "No reading on this day." }
        guard let baseline else { return "Atlas needs seven days of readings before it can say what is usual for you." }
        let delta = baseline.change(value), usual = vital.amount(baseline.center)
        if abs(baseline.distance(value)) <= 1 { return "In your usual range. \(usual) is typical for you." }
        return "\(abs(delta).formatted(.percent.precision(.fractionLength(0)))) \(delta > 0 ? "above" : "below") your usual \(usual)."
    }
}
