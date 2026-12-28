import SwiftUI

extension Double {
    var trainingNumber: String { formatted(.number.precision(.fractionLength(0...2))) }
}

extension String {
    var trainingValue: Double? {
        guard let value = TypedNumber.value(self), (0.0001...1_000_000).contains(value) else { return nil }
        return value
    }

    var trainingSeconds: Double? {
        let fields = split(separator: ":", omittingEmptySubsequences: false)
        guard (1...3).contains(fields.count), let first = fields.first, var result = TypedNumber.value(String(first)),
              (0...100_000).contains(result) else { return nil }
        for field in fields.dropFirst() {
            guard result.rounded() == result, let part = TypedNumber.value(String(field)), (0..<60).contains(part) else { return nil }
            result = result * 60 + part
        }
        return (0.01...604_800).contains(result) ? result : nil
    }
}

struct TrainingField: View {
    let title: String
    @Binding var text: String
    var time = false
    var signed = false
    init(_ title: String, _ text: Binding<String>, time: Bool = false, signed: Bool = false) {
        self.title = title
        self._text = text
        self.time = time
        self.signed = signed
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
            TextField(time ? "0:00" : "0", text: $text)
                .accessibilityLabel(title)
                .keyboardType(time || signed ? .numbersAndPunctuation : .decimalPad)
                .monospacedDigit()
            if !text.isEmpty && (time ? text.trainingSeconds : TypedNumber.value(text)) == nil {
                Label(time ? "Check the minutes and seconds." : "Enter a number.", systemImage: "exclamationmark.triangle").font(.footnote)
            }
        }
    }
}

/// One reading for each time it was measured, oldest first.
struct EndurancePlot: View {
    let question: String
    let readings: [(Date, Double)]
    var estimate = false
    let value: (Double) -> String
    @State private var chosen: Int?

    var body: some View {
        let points = readings.sorted { $0.0 < $1.0 }.suffix(52)
        if points.count > 1 {
            VStack(alignment: .leading, spacing: AtlasDesign.Space.tight) {
                Text(question).font(AtlasDesign.TypeStyle.heading)
                DotChart(bars: points.map { DotChart.Bar($0.1, name: $0.0.formatted(.dateTime.month(.abbreviated).day().year()), text: (estimate ? "About " : "") + value($0.1)) }, role: .training, form: .level, name: question, tallest: 130, chosen: $chosen)
            }
        }
    }
}

struct RunPage: View {
    let stores: AthleteStores
    var now = Date.now
    @State private var selected: RaceDistance = .run5k
    @State private var maximum = ""
    private var store: EnduranceStore { stores.endurance }
    private let choices: [RaceDistance] = [.run5k, .run10k, .runHalf, .marathon]
    private var miles: Bool { UserPreferences.shared.distanceUnit == "mi" }
    private func pace(_ seconds: Double) -> String { Units.clock(miles ? Units.pacePerMile(perKm: seconds) : seconds) }

    var body: some View {
        AtlasPage {
            RecordsStatus(stores: stores)
            VStack(alignment: .leading, spacing: AtlasDesign.Space.inset) {
                Picker("Distance", selection: $selected) { ForEach(choices) { Text($0 == .runHalf ? "Half" : $0.raceName).tag($0) } }.pickerStyle(.segmented)
                if let meters = selected.legs?.run { today(meters) }
            }
            .onChange(of: selected) { HapticPlayer.shared.play(.tick) }
            VStack(spacing: 0) {
                NavigationLink { RunTools(distance: selected) } label: { AtlasRow("Splits, fuel and pace", detail: "Treadmill, heat and track laps too", opens: true) }
                NavigationLink { ShoePage(stores: stores) } label: { AtlasRow("Running shoes", value: store.shoes.isEmpty ? nil : store.shoes.count { $0.retiredOn == nil }.formatted(), opens: true) }
                NavigationLink { SeasonPage(stores: stores) } label: { AtlasRow("Race season", detail: store.nextRace.map { "\($0.race.name) \($0.days == 0 ? "is today" : "in \(TrendWords.count($0.days, "day", "days"))")" }, opens: true) }
            }
            .buttonStyle(PressStyle())
            if let vdot = store.paces {
                AtlasSection(miles ? "Training paces per mile" : "Training paces per kilometer") {
                    VStack(spacing: 0) {
                        ForEach(VDOT.Effort.allCases, id: \.self) { effort in
                            let range = vdot.pace(effort)
                            AtlasRow(effort.rawValue.athleteTitle, value: "\(pace(range.lowerBound)) to \(pace(range.upperBound))")
                        }
                    }
                }
            }
            pulse
            if !store.runs.isEmpty {
                AtlasSection("Recorded runs") {
                    LazyVStack(spacing: 0) {
                        ForEach(store.runs.sorted { $0.date > $1.date }) { run in
                            NavigationLink { RunReadings(stores: stores, run: run) } label: { RunLine(run: run, opens: true) }.buttonStyle(PressStyle())
                        }
                    }
                }
            }
        }
        .navigationTitle("Running").navigationBarTitleDisplayMode(.inline)
        .onAppear { maximum = store.maximumHeartRate.map(String.init) ?? "" }
    }

    // MARK: - What a race would take today

    @ViewBuilder private func today(_ meters: Double) -> some View {
        let state = store.predict(meters: meters)
        let known: ViewState<RacePrediction> = if case .estimated(let value, _) = state { .ready(value) } else { state }
        AthleteState(state: known, name: "your estimated finish", retry: { await stores.history.load(force: true) }) { result in
            VStack(alignment: .leading, spacing: AtlasDesign.Space.hair) {
                Figure(value: Units.clock(result.seconds), note: "if you raced today")
                Text("Between \(Units.clock(result.low)) and \(Units.clock(result.high)), from your \(TrendWords.distance(result.basis.meters / 1_000)) on \(result.basis.date.formatted(.dateTime.month(.wide).day())).").font(.title3)
                if !result.basis.isMeasured { Text("That distance was typed in, so take this loosely.").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary) }
            }
            .gesture(DragGesture(minimumDistance: 30).onEnded { drag in
                guard abs(drag.translation.width) > abs(drag.translation.height), let i = choices.firstIndex(of: selected) else { return }
                selected = choices[(i + (drag.translation.width < 0 ? 1 : choices.count - 1)) % choices.count]
            })
            RunTrend(runs: store.runs, meters: meters, now: now)
            if let next = store.nextRace, let raceDay = store.predict(next.race, meters: meters) {
                AtlasRow("On race day, \(next.race.day.formatted(.dateTime.month(.abbreviated).day()))", detail: "If your recent training goes on", value: "\(Units.clock(raceDay.low)) to \(Units.clock(raceDay.high))")
            }
            if case .estimated(_, let estimate) = state {
                DisclosureGroup("How Atlas estimates this") {
                    Text("\(estimate.method) Confidence: \(estimate.confidence.rawValue.athleteTitle.lowercased()).").frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary).multilineTextAlignment(.leading)
            }
        } empty: {
            EmptyPicture(picture: .distance(3, palette: Look.shared.palette), sentence: "Record a measured run of 1.5 to 50 km, and Atlas estimates your race times from it.")
            Text("Runs count for 60 days and races for 120. A typed distance can’t set a pace.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
        }
    }

    // MARK: - Heart rate

    @ViewBuilder private var pulse: some View {
        if store.zones != nil || stores.sharing.scope.canEdit {
            AtlasSection("Heart rate zones") {
                if let zones = store.zones {
                    if zones.isEstimate { Text("Based on a maximum estimated from your age.").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary) }
                    VStack(spacing: 0) {
                        ForEach(1..<zones.limits.count, id: \.self) { index in
                            AtlasRow("Zone \(index)", value: "\(zones.limits[index - 1]) to \(zones.limits[index])") {
                                DotPicture.still(.bar(Double(index) / Double(zones.limits.count - 1), .pulse, dots: 10, rows: 2, palette: Look.shared.palette)).frame(width: 74).accessibilityHidden(true)
                            }
                        }
                    }
                }
                if stores.sharing.scope.canEdit {
                    HStack(alignment: .bottom) {
                        TrainingField("Your highest heart rate", $maximum)
                        Button("Save") { store.maximumHeartRate = Int(maximum) }.buttonStyle(ChipStyle(isOn: true)).disabled(!(120...230).contains(Int(maximum) ?? 0))
                    }
                    if store.maximumHeartRate != nil { Button("Use Apple Health or age") { store.maximumHeartRate = nil; maximum = "" }.font(.subheadline).foregroundStyle(AtlasDesign.Ink.link).buttonStyle(WordsStyle()) }
                }
            }
        }
    }
}

private struct RunTrend: View {
    let runs: [RunRecord]
    let meters: Double
    let now: Date
    var body: some View {
        let dates = Set(runs.filter { $0.date <= now && $0.isMeasured }.map(\.date)).sorted().suffix(30)
        EndurancePlot(question: "How the estimate changed", readings: dates.compactMap { date in
            RacePrediction.today(meters: meters, runs: runs, now: date).value.map { (date, $0.seconds) }
        }, estimate: true, value: Units.clock)
    }
}

struct RunLine: View {
    let run: RunRecord
    var opens = false
    var body: some View {
        AtlasRow(TrendWords.distance(run.meters / 1_000), detail: WorkoutLook.when(run.date) + (run.isMeasured ? "" : ". Typed distance, low confidence"), value: Units.clock(run.seconds), opens: opens)
    }
}

private struct RunReadings: View {
    let stores: AthleteStores
    let run: RunRecord
    @State private var finished = false
    private var store: EnduranceStore { stores.endurance }
    var body: some View {
        let form = store.form[run.id] ?? nil, drift = store.drift[run.id] ?? nil, times = store.zoneTime[run.id] ?? [:], isReading = !finished && store.form[run.id] == nil
        AtlasPage {
            PageLead(picture: .distance(TrendWords.units(run.meters / 1_000), palette: Look.shared.palette), meaning: "Ten dots for each \(TrendWords.unit)", figure: TrendWords.distance(run.meters / 1_000), note: Units.clock(run.seconds), sentence: WorkoutLook.when(run.date))
            if stores.highlights.on.contains(.ghost) { PreviousRun(stores: stores, current: run) }
            if isReading {
                HStack(spacing: 10) { ProgressView(); Text("Reading Apple Health") }
            } else {
                if form != nil || drift != nil {
                    Facts([.init("Cadence", form.map { "\(Words.whole($0.cadence)) a minute" }), .init("Stride", form.map { "\($0.stride.trainingNumber) m" }), .init("Heart rate drift", drift.map { "\(Words.tenth($0))%" })])
                }
                if form == nil { Text("Stride and cadence need step data for the whole run.").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary) }
                if drift == nil { Text("Drift needs at least 40 minutes of steady effort with heart rate readings.").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary) }
                if !times.isEmpty { zones(times) }
            }
            AtlasSection("Shoes") {
                VStack(spacing: 0) {
                    if store.shoes.isEmpty { NavigationLink { ShoePage(stores: stores) } label: { AtlasRow("Add a pair", opens: true) } }
                    ForEach(store.shoes) { shoe in
                        let isOn = stores.history.current.extras[run.id]?.shoeId == shoe.id
                        Button {
                            store.wear(shoe, for: run.id)
                            HapticPlayer.shared.play(.confirm)
                        } label: { AtlasRow(shoe.name) { Image(systemName: isOn ? "checkmark.circle.fill" : "circle").accessibilityHidden(true) } }
                            .disabled(!stores.sharing.scope.canEdit).accessibilityAddTraits(isOn ? .isSelected : [])
                    }
                }
                .buttonStyle(PressStyle())
            }
        }
        .navigationTitle("Run details").navigationBarTitleDisplayMode(.inline)
        .task { await store.loadDetail(run.id); finished = true }
    }

    private func zones(_ times: [Int: Double]) -> some View {
        let most = max(times.values.max() ?? 1, 1)
        return AtlasSection("Time in each zone") {
            VStack(spacing: 0) {
                ForEach(times.keys.sorted(), id: \.self) { key in
                    if let seconds = times[key] {
                        AtlasRow("Zone \(key)", value: Units.clock(seconds)) {
                            DotPicture.still(.bar(seconds / most, .pulse, dots: 10, rows: 2, palette: Look.shared.palette)).frame(width: 74).accessibilityHidden(true)
                        }
                    }
                }
            }
            Text("Atlas counts up to ten seconds of each gap in readings.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
        }
    }
}

/// Rows into the sports a person does, for the Progress tab.
struct EnduranceLinks: View {
    let stores: AthleteStores
    var body: some View {
        if stores.sharing.scope.canEdit {
            let sports = stores.today.disciplines
            if sports.shows(.running) || sports.shows(.triathlon) {
                NavigationLink { RunPage(stores: stores) } label: { AtlasRow("Race times and shoes", detail: "What you could run today, paces and zones", opens: true) { PartBadge(role: .training, symbol: "stopwatch", size: 34) } }
            }
            if sports.shows(.swimming) || sports.shows(.triathlon) {
                NavigationLink { SwimPage(stores: stores) } label: { AtlasRow("Swimming", detail: "Test, zones and open water", opens: true) { PartBadge(role: .training, symbol: "figure.pool.swim", size: 34) } }
            }
            if !stores.endurance.races.isEmpty {
                NavigationLink { SeasonPage(stores: stores) } label: { AtlasRow("Race season", opens: true) { PartBadge(role: .training, symbol: "flag.checkered", size: 34) } }
            }
            if sports.shows(.triathlon) || sports.shows(.cycling) {
                NavigationLink { BrickPage(stores: stores) } label: { AtlasRow("Brick sessions", detail: "Two sports back to back", opens: true) { PartBadge(role: .training, symbol: "figure.mixed.cardio", size: 34) } }
            }
        }
    }
}
