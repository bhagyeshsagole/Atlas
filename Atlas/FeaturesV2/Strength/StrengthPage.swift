import SwiftUI

extension StrengthStore {
    func displayMass(_ kg: Double) -> String {
        // Loads that plates can make keep their fraction. An estimate is a whole number, because more digits would claim too much.
        let value = unit.from(kg: kg), quarter = (value * 4).rounded() / 4, isLoad = abs(value - quarter) < 0.02
        return (isLoad ? quarter : value.rounded()).formatted(.number.precision(.fractionLength(0...2))) + " " + unit.rawValue
    }
}

extension Progression {
    var guidance: String {
        switch reason {
        case .reachedTop: "You reached the top of your rep range."
        case .easierThanPlanned: "You had more reps in reserve than planned."
        case .stillInRange: "Stay within your rep range at this weight."
        case .missedTwice: "Your last two sessions fell short of the rep goal."
        case .missedOnce: "Try the same weight again before changing it."
        case .lowRecovery: "Keep the weight steady based on today’s recovery."
        case .plateau: "Consider a lighter week before you add weight."
        }
    }

    @MainActor func target(_ store: StrengthStore) -> String {
        store.displayMass(kg) + (reps.count == 1 ? " for \(reps.lowerBound) reps" : " for \(reps.lowerBound) to \(reps.upperBound) reps")
    }
}

struct StrengthPage: View {
    let stores: AthleteStores
    @State private var query = ""
    @State private var sex: Bool?
    private var strength: StrengthStore { stores.strength }
    private var total: StrengthStore.Total { strength.total }
    private var exercises: [Tables.ExerciseRow] {
        stores.history.current.exercises.values.filter { $0.name.localizedCaseInsensitiveContains(query) || query.isEmpty }.sorted { $0.name < $1.name }
    }

    var body: some View {
        AtlasPage {
            if query.isEmpty {
                lead
                tools
            }
            AtlasSection("Exercises") {
                AthleteState(state: stores.history.state, name: "exercise history", retry: { await stores.history.load(force: true) }) { _ in
                    if exercises.isEmpty { Text(query.isEmpty ? "No exercises in your log yet." : "No matching exercises.").foregroundStyle(AtlasDesign.Ink.secondary) }
                } empty: {
                    Text("Log a lift to see your sets and records here.").foregroundStyle(AtlasDesign.Ink.secondary)
                }
                LazyVStack(spacing: 0) {
                    ForEach(exercises, id: \.id) { row in
                        NavigationLink { LiftProgress(stores: stores, id: row.id) } label: { AtlasRow(row.name, value: (stores.history.current.log.points[row.id] ?? []).compactMap(\.oneRepMax).max().map(strength.displayMass), opens: true) }.buttonStyle(PressStyle())
                    }
                }
            }
        }
        .navigationTitle("Strength").navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Find an exercise")
    }

    @ViewBuilder private var lead: some View {
        let lifts: [(BigLift, Double?)] = [(.squat, total.squat), (.bench, total.bench), (.deadlift, total.deadlift)], known = lifts.filter { $0.1 != nil }
        VStack(alignment: .leading, spacing: AtlasDesign.Space.section) {
            PageLead(picture: .three(lifts.map(\.1), palette: Look.shared.palette), meaning: lifts.map { "\($0.0.title) \($0.1.map(strength.displayMass) ?? "not known")" }.joined(separator: ", "),
                     figure: total.kg.map(strength.displayMass), note: total.kg == nil ? nil : "in three lifts",
                     sentence: total.kg != nil ? "The sum of your best estimates from the last 12 weeks." : known.isEmpty ? "Log a squat, bench press or deadlift to fill these columns." : "Log the open lifts for a total.", tallest: 130)
            VStack(spacing: 0) { ForEach(lifts, id: \.0) { best($0.0, $0.1) } }
            if total.kg != nil { points }
        }
    }

    @ViewBuilder private func best(_ lift: BigLift, _ kg: Double?) -> some View {
        let exercise = kg.flatMap { kg in stores.history.current.exercises.values.first { BigLift(name: $0.name) == lift && stores.history.current.log.points[$0.id]?.contains { $0.oneRepMax == kg } == true } }
        if let exercise {
            NavigationLink { LiftProgress(stores: stores, id: exercise.id) } label: { AtlasRow(lift.title, value: kg.map(strength.displayMass), opens: true) }.buttonStyle(PressStyle())
        } else { AtlasRow(lift.title, value: kg.map(strength.displayMass) ?? "No estimate yet") }
    }

    @ViewBuilder private var points: some View {
        if strength.bodyweightKg == nil && stores.sharing.scope.canEdit {
            NavigationLink { GymSettings(store: strength) } label: { AtlasRow("Points for your body weight", detail: "Add your weight for DOTS and Wilks", opens: true) }.buttonStyle(PressStyle())
        } else {
            AtlasSection("Points for your body weight") {
                HStack(spacing: 8) {
                    Button("Women’s table") { sex = true }.buttonStyle(ChipStyle(isOn: sex == true))
                    Button("Men’s table") { sex = false }.buttonStyle(ChipStyle(isOn: sex == false))
                }
                if let sex, let dots = strength.dots(female: sex), let wilks = strength.wilks(female: sex) {
                    VStack(spacing: 0) {
                        AtlasRow("DOTS", value: dots.formatted(.number.precision(.fractionLength(1))))
                        AtlasRow("Wilks", value: wilks.formatted(.number.precision(.fractionLength(1))))
                    }
                }
            }
        }
    }

    private var tools: some View {
        VStack(spacing: 0) {
            NavigationLink { MuscleWeekPage(stores: stores) } label: { AtlasRow("Muscle week", detail: "Hard sets of the last seven days", opens: true) }
            if stores.sharing.scope.canEdit {
                NavigationLink { GymSettings(store: strength) } label: { AtlasRow("Gyms and plates", detail: strength.gym.name.isEmpty ? nil : strength.gym.name, opens: true) }
                NavigationLink { RackCalculator(store: strength) } label: { AtlasRow("Plate calculator", detail: "What goes on the bar", opens: true) }
            }
        }
        .buttonStyle(PressStyle())
    }
}

struct LiftProgress: View {
    let stores: AthleteStores
    let id: UUID
    @State private var range = ChartRange.quarter
    @State private var chosen: Int?
    private var strength: StrengthStore { stores.strength }
    private var plan: StrengthStore.Plan { strength.plan(for: id) }
    private var history: History { stores.history.current }

    var body: some View {
        AtlasPage {
            if history.exercises[id] != nil {
                lead
                next
                trend
                records
                links
            } else if case .loading = stores.history.state {
                EmptyPicture(picture: .trend([], palette: Look.shared.palette), sentence: "Loading this exercise")
            } else if case .failed = stores.history.state {
                LoadRetry("Couldn’t load this exercise.") { await stores.history.load(force: true) }
            } else { EmptyPicture(picture: .trend([], palette: Look.shared.palette), sentence: "This exercise isn’t in your library.") }
        }
        .navigationTitle(history.exercises[id]?.name ?? "Exercise").navigationBarTitleDisplayMode(.inline)
        .onChange(of: range) { _, _ in chosen = nil }
    }

    /// The best estimate of every session, oldest first.
    private var estimates: [(date: Date, kg: Double)] { (history.log.points[id] ?? []).compactMap { point in point.oneRepMax.map { (point.date, $0) } }.sorted { $0.0 < $1.0 } }

    @ViewBuilder private var lead: some View {
        let all = estimates, best = all.max { $0.kg < $1.kg }
        if let best {
            PageLead(picture: .trend(all.map(\.kg), palette: Look.shared.palette), meaning: "Estimates of the last \(min(all.count, DotPicture.trendLength)) sessions",
                     figure: strength.displayMass(best.kg), note: "for one rep", sentence: "Your best estimate, from \(best.date.formatted(.dateTime.day().month(.wide))).")
        } else {
            EmptyPicture(picture: .trend([], palette: Look.shared.palette), sentence: "Log a set of up to ten reps, and Atlas estimates what you could lift once.")
        }
    }

    @ViewBuilder private var next: some View {
        if plan.next != nil || plan.setup != nil {
            AtlasPanel {
                VStack(alignment: .leading, spacing: 8) {
                    if let target = plan.next {
                        Text("Next set").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
                        Text(target.target(strength)).font(.title2.weight(.light).monospacedDigit())
                        Text(target.guidance)
                        if let plateau = plan.plateau { Text("Your best estimate hasn’t gone up since \(plateau.since.formatted(.dateTime.day().month(.wide)))." + (plateau.suggestsDeload ? " Try a lighter week." : "")).foregroundStyle(AtlasDesign.Ink.secondary) }
                    }
                    if let setup = plan.setup { Text(setup).foregroundStyle(AtlasDesign.Ink.secondary) }
                }
            }
        }
    }

    /// The same numbers with dates, for people who want to read them.
    @ViewBuilder private var trend: some View {
        let series = strength.chart(id, range), unit = strength.unit
        AtlasSection("Over time") {
            Picker("Period", selection: $range) {
                Text("Month").tag(ChartRange.month)
                Text("Quarter").tag(ChartRange.quarter)
                Text("Year").tag(ChartRange.year)
            }.pickerStyle(.segmented)
            let points = Array(series.points.suffix(60))
            if !points.isEmpty {
                DotChart(bars: points.map { point in .init(unit.from(kg: point.value), name: point.date.formatted(date: .abbreviated, time: .omitted) + (plan.records.contains { $0.date == point.date } ? ", a record" : ""), text: strength.displayMass(point.value)) },
                         role: .training, form: .level, name: "Estimated maximum", tallest: 140, chosen: $chosen)
                DisclosureGroup("How Atlas estimates this") {
                    Text("\(strength.formula.method) Estimates from more than ten reps are uncertain.").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }
                .multilineTextAlignment(.leading)
                if let best = estimates.map(\.kg).max() {
                    DisclosureGroup("Weights by rep count") {
                        VStack(spacing: 0) { ForEach(OneRepMax.usable, id: \.self) { count in if let weight = strength.formula.weight(max: best, reps: count) { AtlasRow(count == 1 ? "1 rep" : "\(count) reps", value: strength.displayMass(weight)) } } }
                    }
                }
            } else {
                Text("No sets in this period support an estimate.").foregroundStyle(AtlasDesign.Ink.secondary)
            }
        }
    }

    @ViewBuilder private var records: some View {
        let groups = Dictionary(grouping: history.sets(of: id), by: \.workout)
        let sessions = groups.compactMap { key, sets in sets.first.map { (id: key, date: $0.date, sets: sets) } }.sorted { $0.date > $1.date }
        if !plan.records.isEmpty {
            AtlasSection("Records") {
                VStack(spacing: 0) {
                    ForEach(plan.records.indices.reversed().prefix(5), id: \.self) { index in
                        let record = plan.records[index]
                        AtlasRow(record.kind == .oneRepMax ? "Estimated maximum" : record.kind.rawValue.athleteTitle, detail: record.date.formatted(date: .long, time: .omitted),
                                 value: record.kind == .reps ? "\(record.value.formatted()) reps" : strength.displayMass(record.value))
                    }
                }
            }
        }
        if !sessions.isEmpty {
            AtlasSection("Sessions") {
                LazyVStack(spacing: 0) {
                    ForEach(sessions, id: \.id) { session in
                        AtlasRow(session.date.formatted(date: .long, time: .omitted), detail: session.sets.map(line).joined(separator: "\n"))
                    }
                }
            }
        }
    }

    private func line(_ set: StrengthSet) -> String {
        let load = set.load == .bodyweight ? "Bodyweight" : strength.displayMass(set.kg), amount = set.seconds.map { "\($0) s" } ?? "\(set.reps)"
        var parts = ["\(load) × \(amount)"]
        if !set.kind.isWorking { parts.append(set.kind.rawValue.athleteTitle.lowercased()) }
        if let rir = set.rir { parts.append("\(rir.formatted()) reps left") }
        if set.side != .both { parts.append(set.side.rawValue.athleteTitle.lowercased()) }
        return parts.joined(separator: ", ")
    }

    @ViewBuilder private var links: some View {
        let swaps = strength.swaps(for: id)
        VStack(spacing: 0) {
            if stores.sharing.scope.canEdit {
                NavigationLink { LiftTarget(store: strength, plan: plan) } label: { AtlasRow("Targets and machine setup", detail: "Rep range, rest, tempo", opens: true) }
                NavigationLink { RackCalculator(store: strength, kg: plan.next?.kg) } label: { AtlasRow("Plates and warm-up", opens: true) }
            }
        }
        .buttonStyle(PressStyle())
        if !swaps.isEmpty {
            AtlasSection("Alternatives at \(strength.gym.name)") {
                VStack(spacing: 0) { ForEach(swaps) { swap in NavigationLink { LiftProgress(stores: stores, id: swap.id) } label: { AtlasRow(swap.name, opens: true) }.buttonStyle(PressStyle()) } }
            }
        }
    }
}

struct LiftTarget: View {
    let store: StrengthStore
    @State private var goal: ExerciseGoal
    @State private var low: Int
    @State private var high: Int
    @State private var note: String
    @State private var tempo: String
    @Environment(\.dismiss) private var dismiss

    init(store: StrengthStore, plan: StrengthStore.Plan) {
        self.store = store
        let target = plan.goal ?? ExerciseGoal(id: plan.exercise, goal: .init())
        _goal = State(initialValue: target)
        _low = State(initialValue: target.goal.reps.lowerBound)
        _high = State(initialValue: target.goal.reps.upperBound)
        _note = State(initialValue: plan.setup ?? "")
        _tempo = State(initialValue: target.tempo.map { "\($0.lower)-\($0.bottom)-\($0.lift)-\($0.top)" } ?? "")
    }

    var body: some View {
        AtlasForm {
            Section("Progression") {
                Stepper("Minimum \(low) reps", value: $low, in: 1...high)
                Stepper("Maximum \(high) reps", value: $high, in: low...100)
                Stepper("Reps in reserve \(goal.goal.rir.formatted())", value: $goal.goal.rir, in: 0...10, step: 0.5)
                Stepper("Increase by \(store.displayMass(goal.goal.step))", value: $goal.goal.step, in: 0.25...50, step: 0.25)
                Toggle("One side at a time", isOn: $goal.isSingleSide)
            }
            Section("Rest and tempo") {
                Picker("Rest after a set", selection: $goal.restSeconds) {
                    Text("Manual").tag(nil as Int?)
                    ForEach([60, 90, 120, 180], id: \.self) { Text("\($0) seconds").tag(Optional($0)) }
                }
                TextField("Lower, pause, lift, pause", text: $tempo)
                Text("Separate the four times in seconds with spaces. Use X for a fast lift.").font(.footnote)
            }
            TextField("Setup at \(store.gym.name)", text: $note, axis: .vertical)
            FormAction("Save targets", isReady: tempo.trimmed.isEmpty || Tempo(tempo) != nil) {
                goal.goal.reps = low...high
                goal.tempo = Tempo(tempo)
                store.save(goal)
                store.setup(note.trimmed, for: goal.id)
                HapticPlayer.shared.play(.confirm)
                dismiss()
            }
        }
        .navigationTitle("Targets")
    }
}
