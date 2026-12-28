import SwiftUI

struct LegPlanner: View {
    let store: EnduranceStore
    let race: RaceEvent
    @State var plan: TriathlonBudget
    @State private var fixed = true
    @State private var scale: [TriathlonBudget.Part: Double] = [:]
    @State private var locked = Set<TriathlonBudget.Part>()
    @State private var issue = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        AtlasForm {
            VStack(alignment: .leading, spacing: AtlasDesign.Space.related) {
                Figure(value: Units.clock(plan.total), note: "in all")
                DotView(picture: .legs(TriathlonBudget.Part.allCases.compactMap { plan.seconds[$0] }, palette: Look.shared.palette)).frame(maxWidth: .infinity, maxHeight: 60).accessibilityHidden(true)
            }
            Toggle("Keep the total time", isOn: $fixed)
            if issue { Text("Allow another leg to change or choose a shorter time.") }
            ForEach(TriathlonBudget.Part.allCases) { part in
                if let seconds = plan.seconds[part] {
                    VStack(alignment: .leading) {
                        HStack {
                            Text(part.legName).font(.headline)
                            Spacer()
                            Text(Units.clock(seconds)).monospacedDigit()
                            Button(locked.contains(part) ? "Allow changes" : "Lock leg",
                                   systemImage: locked.contains(part) ? "lock" : "lock.open") {
                                if locked.contains(part) { locked.remove(part) } else { locked.insert(part) }
                            }.buttonStyle(.borderless).labelStyle(TapIcon())
                        }
                        let upper = max(60, scale[part] ?? seconds * 2, seconds)
                        Slider(value: Binding(get: { seconds }, set: { value in
                            issue = !plan.set(part, to: value, keepTotal: fixed, locked: locked)
                            if !issue && abs(value - seconds) >= 15 { HapticPlayer.shared.play(.tick) }
                        }), in: 0...upper, step: 30)
                            .disabled(locked.contains(part)).accessibilityLabel(part.rawValue.athleteTitle)
                            .accessibilityValue(Units.clock(seconds))
                        if let target = plan.targets {
                            switch part {
                            case .swim: Text(Units.clock(target.swim) + " /100 m")
                            case .bike: Text("\(target.bike.trainingNumber) km/h")
                            case .run: Text(Units.clock(target.run) + " /km")
                            default: EmptyView()
                            }
                        }
                    }
                }
            }
            FormAction("Save leg times", isReady: !issue && plan.total > 0) { store.save(plan, for: race); HapticPlayer.shared.play(.confirm); dismiss() }
        }.navigationTitle("Leg times").navigationBarTitleDisplayMode(.inline)
            .onAppear { scale = plan.seconds.mapValues { ceil($0 / 30) * 60 } }
    }
}

extension DotPicture {
    /// The legs of a race behind each other, as long as they take. Neighbors differ in shade.
    static func legs(_ seconds: [Double], palette: DotPalette) -> DotPicture {
        let columns = 40, whole = max(seconds.reduce(0, +), 1)
        var ends: [Int] = [], sum = 0.0
        for part in seconds { sum += part; ends.append(Int((sum / whole * Double(columns)).rounded())) }
        return grid(columns: columns, rows: 5, palette: palette) { x, _ in
            let leg = ends.firstIndex { x < $0 } ?? max(ends.count - 1, 0)
            return Cell(leg % 2 == 0 ? .training : .goalStep, lit: 1, part: leg + 1)
        }
    }
}

struct FuelPlanner: View {
    let store: EnduranceStore
    let race: RaceEvent
    @State var plan: RaceFuelPlan
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        AtlasForm {
            Section("Planned totals") {
                LabeledContent("Carbs", value: "\(Words.whole(plan.totals.carbs)) g")
                LabeledContent("Fluid", value: "\(Words.whole(plan.totals.fluidMl)) ml")
                LabeledContent("Sodium", value: "\(Words.whole(plan.totals.sodiumMg)) mg")
                LabeledContent("Caffeine", value: "\(Words.whole(plan.totals.caffeineMg)) mg")
                ForEach(plan.flags.indices, id: \.self) { i in
                    Label(warning(plan.flags[i]), systemImage: "exclamationmark.triangle")
                }
            }
            ForEach($plan.legs) { $leg in
                Section(leg.part.rawValue.athleteTitle) {
                    control("Minutes", $leg.minutes, 1)
                    control("Carbs in g/h", $leg.carbs, 5)
                    control("Fluid in ml/h", $leg.fluidMl, 50)
                    control("Sodium in mg/h", $leg.sodiumMg, 50)
                    control("Caffeine in mg", $leg.caffeineMg, 5)
                }
            }
            FormAction("Save fuel plan") { store.save(plan, for: race); HapticPlayer.shared.play(.confirm); dismiss() }
        }.navigationTitle("Race fuel").navigationBarTitleDisplayMode(.inline)
    }
    private func control(_ name: String, _ value: Binding<Double>, _ step: Double) -> some View {
        Stepper("\(name): \(Words.whole(value.wrappedValue))", value: value, in: 0...max(10000, value.wrappedValue), step: step)
    }
    private func warning(_ flag: RaceFuelPlan.Flag) -> String {
        switch flag {
        case .muchCaffeine: "Check the total caffeine across both legs."
        case .muchFluid(let part): "Check the high fluid amount for the \(part.rawValue)."
        case .needsMixedCarbs(let part): "Check the mix of carbs for the \(part.rawValue)."
        case .highCarbs(let part): "The carb target for the \(part.rawValue) is high."
        case .hardToDigestOnRun: "This amount of carbs can be hard to digest on a run."
        }
    }
}

struct BrickPage: View {
    let stores: AthleteStores
    @State private var chosen = Set<UUID>()
    @State private var leg: Discipline?
    @State private var started = Date()
    @State private var measured: TimeInterval?
    @State private var editing: Brick?
    @ScaledMetric(relativeTo: .largeTitle) private var digits = 88.0
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var store: EnduranceStore { stores.endurance }
    private var available: [Brick.Leg] {
        stores.history.current.workouts.compactMap { row in
            guard let seconds = row.seconds, seconds > 0,
                  let sport = row.workoutType == "cycle" ? Discipline.cycling : Discipline(workoutType: row.workoutType, subtype: row.workoutSubtype),
                  [.running, .cycling, .swimming].contains(sport) else { return nil }
            return Brick.Leg(discipline: sport, start: row.startedAt, end: row.startedAt.addingTimeInterval(seconds),
                             meters: store.runs.first { $0.id == row.id }?.meters, workout: row.id)
        }.sorted { $0.start > $1.start }
    }
    var body: some View {
        ZStack {
            if let leg {
                AtlasRoom()
                VStack(alignment: .leading, spacing: AtlasDesign.Space.group) {
                    Text(leg == .cycling ? "Swim to bike" : "Bike to run").font(.title)
                    Spacer()
                    TimelineView(.periodic(from: started, by: 1)) { frame in
                        let seconds = max(Int(frame.date.timeIntervalSince(started)), 0)
                        VStack(alignment: .leading, spacing: AtlasDesign.Space.inset) {
                            DotView(picture: .minutes(seconds, palette: Look.shared.palette)).frame(maxWidth: .infinity, maxHeight: 130).accessibilityHidden(true)
                            Text(Units.clock(Double(seconds))).font(.system(size: digits, weight: .light).monospacedDigit())
                            Text("One dot for each second").foregroundStyle(AtlasDesign.Ink.secondary)
                        }
                    }
                    Spacer()
                    Button("End transition") {
                        measured = Date.now.timeIntervalSince(started)
                        present(nil)
                    }
                    .buttonStyle(AtlasActionStyle(emphasis: .primary))
                }
                .foregroundStyle(AtlasDesign.Ink.primary).padding(AtlasDesign.Space.gutter)
            } else {
                AtlasPage {
                    RecordsStatus(stores: stores)
                    AtlasSection("Time a transition") {
                        if let measured { Figure(value: Units.clock(measured), note: "last transition", isSmall: true) }
                        HStack {
                            Button("Swim to bike") { started = .now; present(.cycling) }.buttonStyle(ChipStyle(isOn: true))
                            Button("Bike to run") { started = .now; present(.running) }.buttonStyle(ChipStyle(isOn: true))
                        }
                    }
                    EndurancePlot(question: "T1, swim to bike", readings: store.bricks.compactMap { b in b.legs.first.flatMap { leg in b.t1.map { (leg.start, $0) } } }, value: Units.clock)
                    EndurancePlot(question: "T2, bike to run", readings: store.bricks.compactMap { b in b.legs.first.flatMap { leg in b.t2.map { (leg.start, $0) } } }, value: Units.clock)
                    if stores.sharing.scope.canEdit { builder }
                    ForEach(store.bricks) { brick in
                        if let start = brick.legs.first?.start {
                            AtlasSection(WorkoutLook.when(start)) {
                                DotView(picture: .legs(brick.legs.map(\.seconds), palette: Look.shared.palette)).frame(maxWidth: .infinity, maxHeight: 50).accessibilityHidden(true)
                                VStack(spacing: 0) {
                                    AtlasRow("Together", value: Units.clock(brick.total))
                                    ForEach(brick.legs.indices, id: \.self) { i in
                                        AtlasRow(brick.legs[i].discipline.rawValue.athleteTitle, value: Units.clock(brick.legs[i].seconds))
                                        if brick.transitions.indices.contains(i) {
                                            Button { editing = brick } label: { AtlasRow("Transition \(i + 1)", value: Units.clock(brick.transitions[i]), opens: true) }.buttonStyle(PressStyle())
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .navigationTitle("Brick sessions").navigationBarTitleDisplayMode(.inline)
            }
        }
        .toolbar(leg == nil ? .visible : .hidden, for: .navigationBar)
        .onDisappear { if leg != nil { ScreenAwake.shared.end(.race) } }
        .sheet(item: $editing) { brick in BrickEditor(store: store, brick: brick, legs: brick.legs).presentationBackground { AtlasRoom(isCalm: true) } }
    }

    private func present(_ value: Discipline?) {
        if value != nil { ScreenAwake.shared.begin(.race) } else { ScreenAwake.shared.end(.race) }
        withAnimation(MotionBudgetPolicy.current(reduceMotion: reduced).level == .still ? .linear(duration: 0.15) : .easeOut(duration: 0.2)) { leg = value }
    }

    private var builder: some View {
        AtlasSection("Combine sessions") {
            let legs = available, draft = Brick(legs.filter { value in value.workout.map(chosen.contains) == true })
            DisclosureGroup("Pick from your swims, rides and runs") {
                LazyVStack(spacing: 0) {
                    ForEach(legs, id: \.workout) { row in
                        if let id = row.workout {
                            let isOn = chosen.contains(id)
                            Button {
                                if isOn { chosen.remove(id) } else { chosen.insert(id) }
                            } label: { AtlasRow(row.discipline.rawValue.athleteTitle, detail: WorkoutLook.when(row.start), value: Units.clock(row.seconds)) { Image(systemName: isOn ? "checkmark.circle.fill" : "circle").accessibilityHidden(true) } }
                                .buttonStyle(PressStyle()).accessibilityAddTraits(isOn ? .isSelected : [])
                        }
                    }
                }
            }
            if let draft {
                Button("Save brick of \(Units.clock(draft.total))") {
                    store.save(draft)
                    chosen.removeAll()
                    HapticPlayer.shared.play(.success)
                }
                .buttonStyle(AtlasActionStyle(emphasis: .primary))
            } else { Text("Pick at least two sessions, up to 30 minutes apart.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary) }
        }
    }
}

private struct BrickEditor: View {
    let store: EnduranceStore
    let brick: Brick
    @State var legs: [Brick.Leg]
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            AtlasForm {
                ForEach(legs.indices.dropFirst(), id: \.self) { index in
                    DatePicker("Start of \(legs[index].discipline.rawValue)", selection: Binding(get: { legs[index].start }, set: { date in
                        let old = legs[index]
                        legs[index] = .init(discipline: old.discipline, start: date, end: old.end, meters: old.meters, workout: old.workout)
                    }))
                }
                if edited != nil {
                    FormAction("Save transitions") {
                        guard var changed = edited else { return }
                        changed.id = brick.id
                        store.save(changed)
                        HapticPlayer.shared.play(.success)
                        dismiss()
                    }
                } else { Text("Each leg must start after the last leg ends, within 30 minutes.") }
            }.navigationTitle("Transition times").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }.tint(AtlasDesign.Ink.primary)
    }
    private var edited: Brick? { Brick(legs) }
}
