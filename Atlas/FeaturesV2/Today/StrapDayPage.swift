import SwiftUI

/// One day as WHOOP tells it: its recovery, the night by stages, the body and the strain.
struct StrapDayPage: View {
    let stores: AthleteStores
    @State private var day: Date

    init(stores: AthleteStores, day: Date) {
        self.stores = stores
        _day = State(initialValue: day)
    }

    private var all: [StrapDay] { stores.recovery.strapDays }
    private var at: Int? { all.lastIndex { Calendar.current.isDate($0.day, inSameDayAs: day) } }
    private var workouts: [Tables.WearableWorkoutRow] { stores.history.strapWorkouts.filter { Calendar.current.isDate($0.startedAt, inSameDayAs: day) } }

    var body: some View {
        AtlasPage {
            if let at {
                let found = all[at]
                PageLead(picture: .stages(found.stages, palette: Look.shared.palette), meaning: meaning(found), figure: figure(found), note: note(found), sentence: sentence(found), tallest: 140, labels: DotPicture.stageLabels(found.stages))
                night(found)
                section("Body", signals(found.row))
                section(Calendar.current.isDateInToday(found.day) ? "Today so far" : "The day after it", load(found.row))
            } else {
                EmptyPicture(picture: .stages([(.deep, 90), (.rem, 100), (.light, 230), (.awake, 40)], palette: Look.shared.palette), sentence: "WHOOP has no finished night for this day.")
            }
            if !workouts.isEmpty {
                AtlasSection("Workouts") { VStack(spacing: 0) { ForEach(workouts, id: \.id) { StrapWorkoutRow(row: $0) } } }
            }
            Text("These numbers are WHOOP’s own. Atlas works out recovery, sleep and load by itself, so the two can differ. They are fitness insights and no medical advice.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
        }
        .navigationTitle("WHOOP").pageSubtitle(Words.day(day)).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Day before", systemImage: "chevron.backward") { move(-1) }.disabled(neighbor(-1) == nil)
                Button("Next day", systemImage: "chevron.forward") { move(1) }.disabled(neighbor(1) == nil)
            }
        }
    }

    private func neighbor(_ step: Int) -> Date? {
        let days = all.map(\.day)
        return step < 0 ? days.last { $0 < Calendar.current.startOfDay(for: day) } : days.first { $0 > day }
    }

    private func move(_ step: Int) {
        guard let next = neighbor(step) else { return }
        withAnimation(.smooth(duration: 0.24)) { day = next }
        HapticPlayer.shared.play(.tick)
    }

    // MARK: - The top

    private func figure(_ found: StrapDay) -> String { found.row.recoveryScore.map { Words.whole($0) + "%" } ?? found.row.sleepHours.map(Words.hours) ?? "No score" }
    private func note(_ found: StrapDay) -> String? { found.row.recoveryScore != nil ? "recovery" : found.row.sleepHours != nil ? "asleep" : nil }

    private func sentence(_ found: StrapDay) -> String {
        let row = found.row
        let slept = row.sleepHours.map { hours in row.sleepNeedHours.map { "You slept \(Words.hours(hours)) of the \(Words.hours($0)) that WHOOP asked for." } ?? "You slept \(Words.hours(hours))." }
        return [slept, row.isCalibrating ? "WHOOP is still learning what is usual for you." : nil].compactMap(\.self).joined(separator: " ")
    }

    private func meaning(_ found: StrapDay) -> String {
        found.stages.isEmpty ? "WHOOP shared no sleep stages" : found.stages.map { "\($0.stage.title) \(Words.minutes(Int($0.minutes.rounded())))" }.joined(separator: ", ")
    }

    // MARK: - The rows

    @ViewBuilder private func night(_ found: StrapDay) -> some View {
        let row = found.row
        AtlasSection("Night") {
            VStack(spacing: 0) {
                ForEach(found.stages, id: \.stage) { item in
                    AtlasRow(item.stage.title, value: Words.minutes(Int(item.minutes.rounded()))) { PartBadge(role: item.stage.role, symbol: item.stage.symbol, isOn: item.stage != .awake) }
                }
                rows([("Asleep and awake", found.span.map { "\(Words.time($0.start)) to \(Words.time($0.end))" }), ("Times awake", row.disturbances.map { $0.formatted() }),
                      ("Sleep performance", percent(row.sleepPerformance)), ("Consistency", percent(row.sleepConsistency)), ("Efficiency", percent(row.sleepEfficiency))])
            }
        }
    }

    private func signals(_ row: Tables.WearableDayRow) -> [(String, String?)] {
        [("Heart rate variability", row.hrvRmssdMs.map(Vital.hrvRMSSD.amount)), ("Resting pulse", row.restingHeartRate.map(Vital.restingHeartRate.amount)), ("Breathing", row.respiratoryRate.map(Vital.respiratoryRate.amount)),
         ("Blood oxygen", percent(row.bloodOxygen)), ("Skin temperature", row.skinTemperatureC.map { Measurement(value: $0, unit: UnitTemperature.celsius).formatted(.measurement(width: .abbreviated, usage: .person, numberFormatStyle: .number.precision(.fractionLength(1)))) })]
    }

    private func load(_ row: Tables.WearableDayRow) -> [(String, String?)] {
        [("Strain", row.strain.map { "\(StrapWords.strain($0)) of 21" }), ("Energy used", row.energyKcal.map { "\(Words.whole($0)) kcal" }), ("Steps", row.steps.map { $0.formatted() })]
    }

    @ViewBuilder private func section(_ title: String, _ values: [(String, String?)]) -> some View {
        if values.contains(where: { $0.1 != nil }) { AtlasSection(title) { VStack(spacing: 0) { rows(values) } } }
    }

    /// What WHOOP didn't share has no row, so nothing looks like a zero.
    private func rows(_ values: [(String, String?)]) -> some View {
        ForEach(values.compactMap { value in value.1.map { (title: value.0, text: $0) } }, id: \.title) { AtlasRow($0.title, value: $0.text) }
    }

    private func percent(_ value: Double?) -> String? { value.map { Words.whole($0) + "%" } }
}

/// A workout that the strap recorded, with the time in each heart rate zone.
struct StrapWorkoutPage: View {
    let row: Tables.WearableWorkoutRow
    private var minutes: Int { Int((row.endedAt.timeIntervalSince(row.startedAt) / 60).rounded()) }

    var body: some View {
        AtlasPage {
            PageLead(picture: picture, meaning: meaning, figure: row.strain.map(StrapWords.strain) ?? Words.minutes(minutes), note: row.strain == nil ? nil : "strain of 21", sentence: sentence, tallest: 140,
                     labels: row.zones.map { DotPicture.zoneLabels($0.count) } ?? [])
            VStack(spacing: 0) {
                AtlasRow("When", value: WorkoutLook.when(row.startedAt))
                if row.strain != nil { AtlasRow("Length", value: Words.minutes(minutes)) }
                if let rate = row.averageHeartRate { AtlasRow("Average pulse", value: "\(Words.whole(rate)) bpm") }
                if let rate = row.maxHeartRate { AtlasRow("Highest pulse", value: "\(Words.whole(rate)) bpm") }
                if let kcal = row.energyKcal { AtlasRow("Energy used", value: "\(Words.whole(kcal)) kcal") }
                if let meters = row.distanceM, meters > 0 { AtlasRow("Distance", value: GoalWords.distance(meters)) }
                if let climbed = row.climbedM, climbed > 0 { AtlasRow("Climbed", value: GoalWords.climb(climbed)) }
            }
            if let zones = row.zones {
                AtlasSection("Time in each zone") {
                    VStack(spacing: 0) { ForEach(Array(zones.enumerated().reversed()), id: \.offset) { zone, minutes in AtlasRow("Zone \(zone)", value: Words.minutes(Int(minutes.rounded()))) } }
                    Text("WHOOP sets its zones by your highest pulse. Zone 5 is the hardest.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
                }
            }
            Text("Recorded by WHOOP, with WHOOP’s own numbers.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
        }
        .navigationTitle(StrapWords.sport(row)).pageSubtitle("WHOOP").navigationBarTitleDisplayMode(.inline)
    }

    private var picture: DotPicture { row.zones.map { .zones($0, palette: Look.shared.palette) } ?? .minutes(minutes, palette: Look.shared.palette) }
    private var meaning: String {
        row.zones.map { "Minutes in heart rate zones 0 to 5: " + $0.map { Words.whole($0) }.joined(separator: ", ") } ?? "\(minutes) minutes"
    }
    private var sentence: String? {
        guard let zones = row.zones, let most = zones.indices.max(by: { zones[$0] < zones[$1] }) else { return nil }
        return "Most of it was in zone \(most), for \(Words.minutes(Int(zones[most].rounded())))."
    }
}

struct StrapWorkoutRow: View {
    let row: Tables.WearableWorkoutRow

    var body: some View {
        NavigationLink { StrapWorkoutPage(row: row) } label: {
            AtlasRow(StrapWords.sport(row), detail: "\(Words.time(row.startedAt)) to \(Words.time(row.endedAt))", value: row.strain.map { "Strain \(StrapWords.strain($0))" }, opens: true)
        }
        .buttonStyle(PressStyle())
    }
}

/// The way from a workout in the log to the strap's record of it. Empty when there is none.
struct StrapRecordLink: View {
    let stores: AthleteStores
    let start: Date
    let seconds: Double

    var body: some View {
        if stores.sharing.scope.canEdit, let row = stores.history.strapWorkout(from: start, seconds: seconds) {
            NavigationLink { StrapWorkoutPage(row: row) } label: { AtlasRow("On WHOOP", detail: "Strain, pulse and heart rate zones", value: row.strain.map(StrapWords.strain), opens: true) }
                .buttonStyle(PressStyle()).accessibilityIdentifier("workout.whoop")
        }
    }
}

/// The way to WHOOP's day from recovery and sleep.
struct StrapDayLink: View {
    let stores: AthleteStores
    let now: Date

    var body: some View {
        if stores.sharing.scope.canEdit, let last = stores.recovery.strapDays.last(where: { $0.day <= now }) {
            NavigationLink { StrapDayPage(stores: stores, day: last.day) } label: {
                AtlasRow("What WHOOP says", detail: Calendar.current.isDate(last.day, inSameDayAs: now) ? StrapWords.short(last) : "\(Words.day(last.day)): \(StrapWords.short(last))", opens: true)
            }
            .buttonStyle(PressStyle()).accessibilityIdentifier("recovery.whoop")
        }
    }
}

/// One permission for what comes from WHOOP. Off until the person turns it on.
struct StrapUseToggle: View {
    let stores: AthleteStores
    let use: WearableStore.Use
    @State private var failed = false
    private var strap: WearableStore { stores.wearable }
    /// Ask can't use them before it may use sleep and body data at all.
    private var waitsForAsk: Bool { use == .ask && stores.ask.healthAllowed == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: AtlasDesign.Space.tight) {
            SettingToggle(use == .ask ? "Use WHOOP in Ask" : "Let assistants read WHOOP", detail: detail, isOn: Binding { strap.uses.contains(use) && !waitsForAsk } set: { isOn in
                Task { failed = await !stores.allow(use, isOn) && isOn }
            })
            .disabled(strap.isWorking || waitsForAsk).accessibilityIdentifier("whoop.use.\(use.rawValue)")
            if strap.unsent.contains(use) {
                Text(use == .ask ? "Off on this phone. Your other phones hear about it when you’re online." : "Not sent yet. Assistants can still read WHOOP until you’re online.").font(.footnote)
            } else if failed { Label("Couldn’t save this. Try again.", systemImage: "exclamationmark.triangle").font(.footnote) }
        }
    }

    private var detail: String {
        switch use {
        case .ask: waitsForAsk ? "Turn on sleep and body data for Ask first." : "Your question and the WHOOP numbers it needs go to Claude, an AI service made by Anthropic, to answer you."
        case .assistants: "Assistants that may read your body data also get your WHOOP days. The company behind each one handles them by its own rules."
        }
    }
}

@MainActor
enum StrapWords {
    static func strain(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(1))) }

    static func short(_ found: StrapDay) -> String {
        let parts = [found.row.recoveryScore.map { "recovery \(Words.whole($0))%" }, found.row.strain.map { "strain \(strain($0))" }, found.row.sleepHours.map { "\(Words.hours($0)) asleep" }].compactMap(\.self)
        return parts.isEmpty ? "no scores yet" : parts.joined(separator: ", ").capitalizedFirst
    }

    /// WHOOP writes names such as "functional_fitness".
    static func sport(_ row: Tables.WearableWorkoutRow) -> String { (row.sport?.replacingOccurrences(of: "_", with: " ").trimmed).flatMap { $0.isEmpty ? nil : $0.capitalizedFirst } ?? "Workout" }
}

extension StrapDay.Stage {
    var title: String { switch self { case .deep: "Deep sleep"; case .rem: "REM sleep"; case .light: "Light sleep"; case .awake: "Awake" } }
    var shortTitle: String { switch self { case .deep: "Deep"; case .rem: "REM"; case .light: "Light"; case .awake: "Awake" } }
    var symbol: String { switch self { case .deep: "moon.zzz"; case .rem: "eye"; case .light: "moon"; case .awake: "sun.min" } }
    var role: DotRole { switch self { case .deep: .sleep; case .rem: .training; case .light: .energy; case .awake: .protein } }
}

extension DotPicture {
    /// A night in blocks, five minutes for each dot: deep, REM and light sleep, then the time awake as open dots.
    static func stages(_ stages: [(stage: StrapDay.Stage, minutes: Double)], palette: DotPalette) -> DotPicture {
        let places = stagePlaces(stages)
        return grid(columns: max(places.count, leastStageColumns), rows: stageRows, palette: palette) { x, y in
            guard places.indices.contains(x) else { return stages.isEmpty ? Cell(.sleep) : nil }
            guard let place = places[x], y < place.dots else { return nil }
            return Cell(place.stage.role, lit: place.stage == .awake ? 0 : 1, part: x)
        }
    }

    private static let stageRows = 6, leastStageColumns = 20

    /// The columns of the picture, with an empty one between two stages.
    private static func stagePlaces(_ stages: [(stage: StrapDay.Stage, minutes: Double)]) -> [(stage: StrapDay.Stage, dots: Int)?] {
        var places: [(stage: StrapDay.Stage, dots: Int)?] = []
        for item in stages where item.minutes >= 2.5 {
            if !places.isEmpty { places.append(nil) }
            var left = Int((item.minutes / 5).rounded())
            while left > 0 { places.append((item.stage, min(left, stageRows))); left -= stageRows }
        }
        return places
    }

    /// The name of each stage, where its block begins. Without color the blocks look the same.
    static func stageLabels(_ stages: [(stage: StrapDay.Stage, minutes: Double)]) -> [PictureLabel] {
        let places = stagePlaces(stages), columns = Double(max(places.count, leastStageColumns))
        return places.indices.compactMap { at in
            guard let stage = places[at]?.stage, at == 0 || places[at - 1] == nil else { return nil }
            return PictureLabel(text: stage.shortTitle, start: Double(at) / columns)
        }
    }

    /// One column for each heart rate zone, from the easiest to the hardest.
    static func zones(_ minutes: [Double], palette: DotPalette) -> DotPicture {
        let most = max(minutes.max() ?? 0, 1)
        return columns(minutes.enumerated().map { Column($1 / most, $0 < 3 ? .energy : .training, part: $0) }, rows: 8, thick: zoneWidth, gap: 1, palette: palette)
    }

    private static let zoneWidth = 4

    static func zoneLabels(_ count: Int) -> [PictureLabel] {
        let step = zoneWidth + 1
        return (0..<count).map { PictureLabel(text: "Zone \($0)", start: Double($0 * step) / Double(count * step - 1)) }
    }
}
