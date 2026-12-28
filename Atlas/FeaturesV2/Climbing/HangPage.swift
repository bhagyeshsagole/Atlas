import SwiftUI

/// Timed hangs. The field of dots drains, so the time reads from two meters away.
struct HangPage: View {
    let stores: AthleteStores
    @State private var preset = 0
    @State private var plan = IntervalPlan.maxHangs
    @SceneStorage("atlas.hang.grip") private var grip = ""
    @SceneStorage("atlas.hang.edge") private var edge = ""
    @SceneStorage("atlas.hang.load") private var load = ""
    @SceneStorage("atlas.hang.owner") private var owner = ""
    @State private var stopping = false
    @State private var previous = Date.now
    @Environment(\.scenePhase) private var phase

    private var store: ClimbingStore { stores.climbing }
    private let plans: [IntervalPlan] = [.maxHangs, .repeaters, .density, .everyMinute]
    private var unit: MassUnit { stores.strength.unit }
    private var valid: Bool {
        GripKind(rawValue: grip) != nil && Int(edge).map { (1...500).contains($0) } == true &&
        (load.isEmpty || TypedNumber.value(load).map { (-500...500).contains($0) } == true)
    }

    var body: some View {
        Group {
            if let clock = store.clock {
                TimelineView(.periodic(from: .now, by: 0.25)) { context in
                    if let moment = clock.moment(at: context.date) {
                        active(clock, moment)
                    } else {
                        review(clock, at: context.date)
                    }
                }
                .onChange(of: phase) { _, _ in previous = .now }
                .toolbar {
                    ToolbarItem(placement: .destructiveAction) {
                        Button("End", role: .destructive) { stopping = true }
                    }
                }
                .confirmationDialog("Discard this hang session?", isPresented: $stopping, titleVisibility: .visible) {
                    Button("Discard session", role: .destructive) { store.stop(); clear() }
                    Button("Keep timer", role: .cancel) {}
                }
            } else {
                setup
            }
        }
        .navigationTitle("Hang timer").navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if owner != stores.account.atlasId { clear() }
            previous = .now
        }
    }

    private var setup: some View {
        AtlasForm {
            Section {
                Picker("Plan", selection: $preset) {
                    ForEach(plans.indices, id: \.self) { Text(plans[$0].name).tag($0) }
                }.onChange(of: preset) { _, index in plan = plans[index] }
                Text("\(plan.sets) \(plan.sets == 1 ? "set" : "sets") of \(plan.reps) \(plan.reps == 1 ? "hang" : "hangs"), \(plan.work) seconds each")
                    .font(.headline.monospacedDigit())
                DisclosureGroup("Edit intervals") {
                    Stepper("Prepare \(plan.prepare) s", value: $plan.prepare, in: 1...120)
                    Stepper("Hang \(plan.work) s", value: $plan.work, in: 1...300)
                    Stepper("Rest \(plan.rest) s", value: $plan.rest, in: 0...600)
                    Stepper("Reps \(plan.reps)", value: $plan.reps, in: 1...30)
                    Stepper("Sets \(plan.sets)", value: $plan.sets, in: 1...30)
                    Stepper("Between sets \(plan.setRest) s", value: $plan.setRest, in: 0...600)
                    Stepper("Warning \(plan.warning) s", value: $plan.warning, in: 0...60)
                    Stepper("Countdown \(plan.countdown) s", value: $plan.countdown, in: 0...10)
                }
            }
            equipment
            Button("Start timer") {
                previous = .now
                store.start(plan)
                HapticPlayer.shared.play(.confirm)
            }
            .buttonStyle(AtlasActionStyle(emphasis: .primary)).disabled(!valid)
            .listRowInsets(.init()).listRowBackground(Color.clear)
            RecordsStatus(stores: stores)
            if !store.hangSessions.isEmpty { history }
        }
    }

    @ViewBuilder private var equipment: some View {
        Section {
            GripMenu(grip: $grip)
            TextField("Edge depth in mm", text: $edge).keyboardType(.numberPad)
            TextField("Added weight in \(unit.rawValue)", text: $load).keyboardType(.numbersAndPunctuation)
        } footer: {
            Text("Choose the grip and enter the edge depth. Leave weight blank for bodyweight or use a negative number for assistance.")
        }
    }

    private var history: some View {
        let hangs = store.hangSessions.flatMap(\.sets)
        let groups = Dictionary(grouping: hangs) { $0.grip.rawValue.athleteTitle + ", \($0.edge) mm" }
        return Section("Longest hang by grip and edge") {
            ForEach(groups.keys.sorted(), id: \.self) { key in
                if let best = groups[key]?.max(by: { $0.seconds < $1.seconds }) {
                    LabeledContent(key, value: "\(best.seconds) s")
                }
            }
            DisclosureGroup("Past sessions") {
                ForEach(store.hangSessions) { session in
                    DisclosureGroup(session.date.formatted()) {
                        Text(session.plan.name)
                        ForEach(session.sets) { set in
                            Text("\(set.grip.rawValue.athleteTitle), \(set.edge) mm, \(set.seconds) s × \(set.reps)")
                            Text("Added weight \(stores.strength.displayMass(set.addedKg))").font(.footnote)
                        }
                    }
                }
            }
        }
    }

    private func active(_ clock: IntervalClock, _ moment: IntervalClock.Moment) -> some View {
        GeometryReader { geo in
            let wide = geo.size.width > geo.size.height
            let layout = wide ? AnyLayout(HStackLayout(spacing: 32)) : AnyLayout(VStackLayout(spacing: 24))
            ScrollView {
                layout {
                    HangDial(moment: moment)
                        .frame(maxWidth: wide ? geo.size.width * 0.5 : .infinity)
                        .contentShape(Rectangle())
                        .onTapGesture { toggle(moment) }
                        .gesture(DragGesture().onEnded { if abs($0.translation.width) > 60 { store.skip() } })
                    AtlasPanel {
                        VStack(alignment: .leading, spacing: 16) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Set \(moment.phase.set) of \(clock.plan.sets), hang \(moment.phase.rep) of \(clock.plan.reps)").font(.title3.monospacedDigit())
                                if valid { Text("\(grip.athleteTitle), \(edge) mm" + (load.isEmpty ? "" : ", added weight \(load) \(unit.rawValue)")).foregroundStyle(AtlasDesign.Ink.secondary) }
                            }
                            Button(moment.isPaused ? "Resume" : "Pause") { toggle(moment) }.buttonStyle(AtlasActionStyle(emphasis: .primary))
                            HStack(spacing: 8) {
                                Button("5 s less") { store.adjust(by: -5) }
                                Button("5 s more") { store.adjust(by: 5) }
                                Spacer(minLength: 0)
                                Button("Skip") { store.skip() }
                            }
                            .buttonStyle(ChipStyle())
                        }
                    }
                    .frame(maxWidth: AtlasDesign.Layout.formWidth)
                }
                .padding(20)
                .frame(minWidth: geo.size.width, minHeight: geo.size.height)
            }
        }
        .foregroundStyle(AtlasDesign.Ink.primary).atlasRoom()
        .onChange(of: moment.remaining) { _, _ in tick(clock) }
        .onChange(of: moment.index) { _, _ in tick(clock) }
        .onChange(of: moment.isPaused) { _, _ in previous = .now }
    }

    private func toggle(_ moment: IntervalClock.Moment) {
        if moment.isPaused { store.resume() } else { store.pause() }
        HapticPlayer.shared.play(.tick)
    }
    private func tick(_ clock: IntervalClock) {
        let now = Date.now
        defer { previous = now }
        guard phase == .active, now.timeIntervalSince(previous) < 2 else { return }
        for cue in clock.cues(after: previous) where cue.date <= now {
            switch cue.cue {
            case .count: HapticPlayer.shared.play(.countdown)
            case .warning: HapticPlayer.shared.play(.warning)
            case .start: HapticPlayer.shared.play(.go)
            case .stop, .finished: HapticPlayer.shared.play(.stop)
            }
        }
    }

    private func review(_ clock: IntervalClock, at now: Date) -> some View {
        AtlasForm {
            Section("Time hanging") { Figure(value: clock.worked(at: now).formatted(), note: "seconds") }
            equipment
            FormAction("Save hangs", isReady: valid && clock.worked(at: now) != 0) {
                guard let grip = GripKind(rawValue: grip), let edge = Int(edge) else { return }
                let rows = Self.completed(clock, grip: grip, edge: edge, addedKg: unit.kg(TypedNumber.value(load) ?? 0))
                store.finish(rows, bodyweightKg: stores.strength.bodyweightKg)
                clear()
                HapticPlayer.shared.play(.success)
            }
        }.onAppear { tick(clock) }
    }

    static func completed(_ clock: IntervalClock, grip: GripKind, edge: Int, addedKg: Double) -> [HangSet] {
        var start = clock.startedAt
        return clock.phases.compactMap { phase in
            defer { start.addTimeInterval(TimeInterval(phase.seconds)) }
            guard phase.kind == .work, phase.seconds > 0 else { return nil }
            return HangSet(date: start, grip: grip, edge: edge, addedKg: addedKg, seconds: phase.seconds, reps: 1)
        }
    }
    private func clear() { owner = stores.account.atlasId; grip = ""; edge = ""; load = "" }
}

struct HangDial: View {
    let moment: IntervalClock.Moment
    @ScaledMetric(relativeTo: .largeTitle) private var large = 96.0
    private var working: Bool { moment.phase.kind == .work }
    private var caption: String {
        if moment.isPaused { return "Paused" }
        switch moment.phase.kind {
        case .prepare: return "Get ready"
        case .work: return "Hang"
        case .rest: return "Rest"
        case .setRest: return "Rest between sets"
        }
    }

    var body: some View {
        // A hang drains full dots. Rest drains warm ones, so the two differ in form and in color.
        let share = Double(moment.remaining) / Double(max(1, moment.phase.seconds))
        VStack(alignment: .leading, spacing: 16) {
            DotView(picture: .drain(share, role: working ? .training : .breathing, palette: Look.shared.palette)).frame(maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 0) {
                Text(caption).font(.title.weight(working ? .semibold : .regular))
                Text("\(moment.remaining)").font(.system(size: large, weight: .light)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5).contentTransition(.numericText(countsDown: true))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(caption), \(moment.remaining) seconds")
    }
}

/// The grip as a menu whose name may take a second line. The system's own menu label cuts a long name at the largest text sizes.
private struct GripMenu: View {
    @Binding var grip: String

    var body: some View {
        let name = GripKind(rawValue: grip)?.rawValue.athleteTitle
        Menu {
            Picker("Grip", selection: $grip) {
                Text("Choose a grip").tag("")
                ForEach(GripKind.allCases, id: \.self) { Text($0.rawValue.athleteTitle).tag($0.rawValue) }
            }
        } label: {
            LabeledContent("Grip") {
                HStack(spacing: 6) {
                    Text(name ?? "Choose").fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "chevron.up.chevron.down").font(.footnote).accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Grip").accessibilityValue(name ?? "Not chosen")
    }
}
