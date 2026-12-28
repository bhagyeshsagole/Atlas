import SwiftUI

extension RaceDistance {
    var raceName: String {
        switch self {
        case .run5k: "5 km"
        case .run10k: "10 km"
        case .runHalf: "Half marathon"
        case .half: "Half triathlon"
        case .full: "Full triathlon"
        default: rawValue.athleteTitle
        }
    }
}

extension SeasonPhase {
    var focus: String {
        switch self {
        case .base: "Build a regular training week."
        case .build: "Spend more of each week at race effort."
        case .peak: "Practice your pace and race routine."
        case .taper: "Cut back on volume before the race."
        case .race: "Check your plan before the start."
        case .recovery: "Leave time after the race before training hard again."
        }
    }
}

extension DotPicture {
    /// Weeks up to and past a race. Behind today they are full, ahead they are light, and a race week stands out.
    static func season(_ weeks: [(phase: SeasonPhase?, isPast: Bool)], palette: DotPalette) -> DotPicture {
        columns(weeks.enumerated().map { index, week in
            let height: Double = switch week.phase {
            case .base: 0.45
            case .build: 0.7
            case .peak: 0.9
            case .taper: 0.5
            case .race: 1
            case .recovery: 0.25
            case nil: 0
            }
            guard height > 0 else { return Column(nil, .training, part: index + 1) }
            if week.phase == .race { return Column(1, .goalStep, part: index + 1) }
            return week.isPast ? Column(height, .training, part: index + 1) : Column(nil, .training, usual: 0...height, part: index + 1)
        }, rows: 10, thick: 1, gap: 0, palette: palette)
    }
}

struct SeasonPage: View {
    let stores: AthleteStores
    var now = Date.now
    @State private var week = 0.0
    @State private var year = 0
    private var store: EnduranceStore { stores.endurance }
    private var day: Date { date(week: Int(week)) }
    private var selected: Date { Calendar.current.date(byAdding: .year, value: year, to: now) ?? now }

    var body: some View {
        AtlasPage {
            RecordsStatus(stores: stores)
            if store.races.isEmpty {
                EmptyPicture(picture: .season(Self.sample, palette: Look.shared.palette), sentence: "Add a race, and Atlas lays out the weeks that lead to it.")
            } else {
                ahead
            }
            AtlasSection("Races") {
                VStack(spacing: 0) {
                    ForEach(store.races) { race in
                        NavigationLink { RacePage(stores: stores, id: race.id) } label: {
                            AtlasRow(race.name, detail: "\(race.distance.raceName), priority \(race.priority.rawValue.uppercased()), \(race.day.formatted(.dateTime.month(.abbreviated).day().year()))", value: race.resultSeconds.map(Units.clock), opens: true)
                        }
                    }
                    if stores.sharing.scope.canEdit {
                        NavigationLink { RaceEditor(store: store, race: RaceEvent(name: "", day: now, distance: .run5k, priority: .a)) } label: { AtlasRow("Add a race", opens: true) { Image(systemName: "plus").accessibilityHidden(true) } }
                    }
                }
                .buttonStyle(PressStyle())
            }
            if !store.logbook.isEmpty { results }
            hours
            VStack(spacing: 0) {
                NavigationLink { BrickPage(stores: stores) } label: { AtlasRow("Brick sessions", detail: "Two sports back to back", opens: true) }
                NavigationLink { GearPage(stores: stores) } label: { AtlasRow("Gear care", detail: "Distance and service", opens: true) }
            }
            .buttonStyle(PressStyle())
        }
        .navigationTitle("Race season").navigationBarTitleDisplayMode(.inline)
    }

    /// Weeks shown before and after today.
    private static let span = -10...25
    private static let sample: [(phase: SeasonPhase?, isPast: Bool)] = Self.span.map { ($0 < 6 ? .base : $0 < 16 ? .build : $0 < 20 ? .peak : $0 < 22 ? .taper : .race, false) }
    private func date(week: Int) -> Date { Calendar.current.date(byAdding: .weekOfYear, value: week, to: now) ?? now }

    /// A race on any day of the week marks the whole column.
    private func phase(week: Int) -> SeasonPhase? {
        let start = date(week: week)
        let hasRace = store.races.contains { race in (0..<7).contains(Season.days(to: race, from: start)) }
        return hasRace ? .race : store.season.phase(on: start)
    }

    private var ahead: some View {
        let next = store.nextRace, phase = store.season.phase(on: day)
        return VStack(alignment: .leading, spacing: AtlasDesign.Space.inset) {
            DotView(picture: .season(Self.span.map { (self.phase(week: $0), $0 < 0) }, palette: Look.shared.palette), focus: week == 0 ? nil : Int(week) - Self.span.lowerBound + 1)
                .frame(maxWidth: .infinity, maxHeight: 130).accessibilityElement().accessibilityLabel("Weeks around today with their training phase")
            if let next {
                VStack(alignment: .leading, spacing: AtlasDesign.Space.hair) {
                    Figure(value: next.days == 0 ? "Today" : next.days.formatted(), note: next.days == 0 ? nil : next.days == 1 ? "day to go" : "days to go")
                    Text("\(next.race.name), \(next.race.day.formatted(.dateTime.month(.wide).day()))").font(.title3)
                }
            }
            Slider(value: $week, in: Double(Self.span.lowerBound)...Double(Self.span.upperBound), step: 1).accessibilityLabel("Week").accessibilityValue(day.formatted(date: .long, time: .omitted))
                .onChange(of: week) { HapticPlayer.shared.play(.tick) }
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text((week == 0 ? "Now" : "Week of \(day.formatted(.dateTime.month(.abbreviated).day()))") + (phase.map { ": \($0.rawValue)" } ?? "")).font(.headline)
                    Text(phase?.focus ?? "No phase planned for this week.").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
                }
                Spacer()
                if week != 0 { Button("Today") { week = 0 }.buttonStyle(ChipStyle()) }
            }
        }
    }

    /// A sport with half a percent still shows that it counted.
    private static func part(_ share: Double) -> String { share.formatted(.percent.precision(.fractionLength(share > 0 && share < 0.01 ? 0...1 : 0...0))) }

    private var hours: some View {
        AtlasSection("Training hours in \(selected.formatted(.dateTime.year()))") {
            AthleteState(state: store.volume(of: selected), name: "training hours", retry: { await stores.history.load(force: true) }) { data in
                Figure(value: Words.tenth(data.hours), note: "hours", isSmall: true)
                VolumeChart(data: data)
                VStack(spacing: 0) {
                    ForEach(Discipline.allCases) { sport in
                        if let share = data.share[sport] {
                            AtlasRow(sport.rawValue.athleteTitle, detail: data.loadShare[sport].map { "\(Self.part($0)) of the load" }, value: Self.part(share)) {
                                DotPicture.Still(picture: .bar(share, .training, dots: 10, rows: 2, palette: Look.shared.palette), use: DisplayUse.now(false)).frame(width: 74).accessibilityHidden(true)
                            }
                        }
                    }
                }
                if data.isLoadEstimate { Text("Load is estimated because some sessions have no effort rating.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary) }
            } empty: { Text("No sessions recorded this year.").foregroundStyle(AtlasDesign.Ink.secondary) }
        } more: {
            HStack(spacing: 0) {
                Button("Year before", systemImage: "chevron.backward") { year -= 1 }.disabled(year <= -50)
                Button("Year after", systemImage: "chevron.forward") { year += 1 }.disabled(year >= 0).opacity(year >= 0 ? 0.3 : 1)
            }
            .labelStyle(TapIcon()).buttonStyle(PressStyle()).padding(.vertical, -10)
        }
    }

    private var results: some View {
        AtlasSection("Finishes") {
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 16) {
                    ForEach(store.logbook) { card in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(card.name).font(.headline)
                            Figure(value: Units.clock(card.result), note: card.day.formatted(.dateTime.month(.abbreviated).day().year()), isSmall: true)
                            if card.isBest { Label("Best at this distance", systemImage: "medal") }
                            if let goal = card.goal { Text("Goal \(Units.clock(goal))") }
                            if let change = card.changeFromBest { Text("\(Units.clock(abs(change))) \(change < 0 ? "faster" : "slower") than your previous best") }
                            if !card.parts.isEmpty {
                                Text("Planned leg times").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
                                ForEach(TriathlonBudget.Part.allCases) { part in
                                    if let time = card.parts[part] { LabeledContent(part.legName, value: Units.clock(time)) }
                                }
                            }
                        }.containerRelativeFrame(.horizontal)
                    }
                }.scrollTargetLayout()
            }.scrollTargetBehavior(.viewAligned).scrollIndicators(.hidden)
        }
    }
}

/// Hours of each month. Touching one shows its sports.
private struct VolumeChart: View {
    let data: SeasonVolume
    @State private var chosen: Int?
    var body: some View {
        DotChart(bars: data.months.map { month in
            DotChart.Bar(month.total > 0 ? month.total : nil, name: month.start.formatted(.dateTime.month(.wide)), text: "\(Words.tenth(month.total)) h")
        }, role: .training, name: "Hours by month", tallest: 120, chosen: $chosen)
        if let chosen, data.months.indices.contains(chosen) {
            let hours = data.months[chosen].hours
            Facts(Discipline.allCases.map { sport in hours[sport].map { .init(sport.rawValue.athleteTitle, "\(Words.tenth($0)) h") } })
        }
    }
}

extension TriathlonBudget.Part {
    var legName: String {
        switch self {
        case .swim: "Swim"
        case .bike: "Bike"
        case .run: "Run"
        default: rawValue.uppercased()
        }
    }
}

struct RaceEditor: View {
    let store: EnduranceStore
    @State var race: RaceEvent
    @Environment(\.dismiss) private var dismiss
    @State private var goal = ""
    @State private var result = ""
    var body: some View {
        AtlasForm {
            TextField("Race name", text: $race.name)
            DatePicker("Race day", selection: $race.day, displayedComponents: .date)
            Picker("Distance", selection: $race.distance) {
                ForEach(RaceDistance.allCases) { Text($0.raceName).tag($0) }
            }.disabled(store.budget(for: race) != nil || store.fuel(for: race) != nil)
            Picker("Priority", selection: $race.priority) {
                ForEach(RacePriority.allCases, id: \.self) { Text($0.rawValue.uppercased()) }
            }
            Text("A is your main race. Atlas plans a 14 day taper for A and six days for B.").font(.footnote)
            TrainingField("Goal time", $goal, time: true)
            if race.day <= Date.now { TrainingField("Finish time", $result, time: true) }
            Text("For times over an hour, enter hours:minutes:seconds.").font(.footnote)
            FormAction("Save race", isReady: !race.name.trimmed.isEmpty && (goal.isEmpty || goal.trainingSeconds != nil) && (result.isEmpty || result.trainingSeconds != nil)) {
                race.goalSeconds = goal.trainingSeconds
                race.resultSeconds = result.trainingSeconds
                store.save(race)
                HapticPlayer.shared.play(.confirm)
                dismiss()
            }
        }
        .onAppear {
            goal = race.goalSeconds.map(Units.clock) ?? ""
            result = race.resultSeconds.map(Units.clock) ?? ""
        }
        .navigationTitle("Race details").navigationBarTitleDisplayMode(.inline)
    }
}

struct RacePage: View {
    let stores: AthleteStores
    let id: UUID
    var checklist = false
    @Environment(\.dismiss) private var dismiss
    @State private var removing = false
    private var store: EnduranceStore { stores.endurance }
    var body: some View {
        AtlasPage {
            RecordsStatus(stores: stores)
            if let race = store.races.first(where: { $0.id == id }) {
                if checklist { PackingList(store: store, race: race) } else { plan(race) }
            } else if case .ready = stores.records.status { Text("This race isn’t in your season.") }
        }
        .navigationTitle(checklist ? "Packing list" : "Race day").navigationBarTitleDisplayMode(.inline)
        .disabled(!stores.sharing.scope.canEdit)
        .onAppear { if checklist { ScreenAwake.shared.begin(.checklist) } }
        .onDisappear { if checklist { ScreenAwake.shared.end(.checklist) } }
    }

    @ViewBuilder private func plan(_ race: RaceEvent) -> some View {
        let budget = store.budget(for: race) ?? race.goalSeconds.flatMap { TriathlonBudget(goal: $0, distance: race.distance) }, days = Season.days(to: race, from: .now), all = RaceChecklist.Stage.allCases.map { store.checklist(for: race).progress($0) }
        let packed = all.map(\.done).reduce(0, +), items = all.map(\.all).reduce(0, +)
        VStack(alignment: .leading, spacing: AtlasDesign.Space.hair) {
            Figure(value: race.resultSeconds.map(Units.clock) ?? (days == 0 ? "Today" : days > 0 ? days.formatted() : race.day.formatted(.dateTime.month(.abbreviated).day())), note: race.resultSeconds != nil ? "finish" : days == 1 ? "day to go" : days > 1 ? "days to go" : nil)
            Text(race.name).font(.title2)
            Text("\(race.distance.raceName), priority \(race.priority.rawValue.uppercased()), \(race.day.formatted(date: .long, time: .omitted))").foregroundStyle(AtlasDesign.Ink.secondary)
        }
        if let goal = race.goalSeconds { Facts([.init("Goal time", Units.clock(goal))]) }
        VStack(spacing: 0) {
            NavigationLink { RacePage(stores: stores, id: id, checklist: true) } label: {
                AtlasRow("Packing list", value: "\(packed) of \(items)", opens: true) { DotPicture.Still(picture: .bar(items == 0 ? 0 : Double(packed) / Double(items), .goalStep, dots: 10, rows: 2, palette: Look.shared.palette), use: DisplayUse.now(false)).frame(width: 74).accessibilityHidden(true) }
            }
            NavigationLink { RunTools(distance: race.distance) } label: { AtlasRow("Splits, fuel and pace", opens: true) }
            if race.distance.isTriathlon {
                if let budget {
                    NavigationLink { LegPlanner(store: store, race: race, plan: budget) } label: { AtlasRow("Leg times", value: Units.clock(budget.total), opens: true) }
                    NavigationLink { FuelPlanner(store: store, race: race, plan: store.fuel(for: race) ?? .start(for: budget)) } label: { AtlasRow("Race fuel", opens: true) }
                } else {
                    AtlasRow("Leg times", detail: "Set a goal time to plan swim, T1, bike, T2 and run")
                }
                NavigationLink { BrickPage(stores: stores) } label: { AtlasRow("Brick sessions", opens: true) }
            }
            NavigationLink { RaceEditor(store: store, race: race) } label: { AtlasRow("Edit race", opens: true) }
        }
        .buttonStyle(PressStyle())
        Button("Delete race", role: .destructive) { removing = true }.buttonStyle(ChipStyle())
            .confirmationDialog("Delete this race, its plans and both lists?", isPresented: $removing, titleVisibility: .visible) {
                Button("Delete race and plans", role: .destructive) { store.remove(race); dismiss() }
            }
    }
}

/// What to pack, one dot for each item.
private struct PackingList: View {
    let store: EnduranceStore
    let race: RaceEvent
    @State private var text = ""
    @State private var stage = RaceChecklist.Stage.nightBefore
    var body: some View {
        let list = store.checklist(for: race), all = RaceChecklist.Stage.allCases.flatMap { list.list($0) }, done = all.count { $0.doneAt != nil }, wide = max((all.count + 1) / 2, 14)
        PageLead(picture: .grid(columns: wide, rows: 2, palette: Look.shared.palette) { x, y in x * 2 + y < all.count ? .init(.goalStep, lit: x * 2 + y < done ? 1 : 0) : nil }, meaning: "\(done) of \(all.count) packed", figure: "\(done) of \(all.count)", note: "packed", tallest: 100)
        ForEach(RaceChecklist.Stage.allCases, id: \.self) { section in
            let progress = list.progress(section)
            AtlasSection("\(section.rawValue.athleteTitle), \(progress.done) of \(progress.all)") {
                VStack(spacing: 0) {
                    ForEach(list.list(section)) { item in
                        Button {
                            var next = list
                            next.mark(item.id, done: item.doneAt == nil, at: .now)
                            store.save(next)
                            HapticPlayer.shared.play(.tick)
                        } label: { AtlasRow(item.title) { Image(systemName: item.doneAt == nil ? "circle" : "checkmark.circle.fill").font(.title3).accessibilityHidden(true) } }
                            .buttonStyle(PressStyle()).accessibilityValue(item.doneAt == nil ? "Still to pack" : "Done")
                            .contextMenu {
                                Button("Remove", systemImage: "trash", role: .destructive) {
                                    var next = list
                                    next.remove(item.id)
                                    store.save(next)
                                }
                            }
                    }
                }
            }
        }
        AtlasSection("Add an item") {
            Picker("When", selection: $stage) { ForEach(RaceChecklist.Stage.allCases, id: \.self) { Text($0.rawValue.athleteTitle) } }.pickerStyle(.segmented)
            HStack {
                TextField("Item", text: $text).onSubmit { add(to: list) }
                Button("Add") { add(to: list) }.buttonStyle(ChipStyle(isOn: true)).disabled(text.trimmed.isEmpty)
            }
            Text("Touch and hold an item to remove it.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
        }
        NavigationLink { PrintPreview(sheet: store.printSheet(for: race)) } label: { AtlasRow("Print packing list", opens: true) }.buttonStyle(PressStyle())
    }

    private func add(to list: RaceChecklist) {
        guard !text.trimmed.isEmpty else { return }
        var next = list
        next.add(text.trimmed, to: stage)
        store.save(next)
        text = ""
    }
}
