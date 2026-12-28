import SwiftUI

extension Course {
    var poolUnit: String { isYards ? "yd" : "m" }
    var poolName: String { "\(Int(length)) \(poolUnit)" }
}

struct SwimPage: View {
    let stores: AthleteStores
    @State private var entering = false
    @State private var reps = 1.0
    @State private var lengths = 1
    @State private var rest = ""
    @State private var session: SendOff?
    private var store: EnduranceStore { stores.endurance }
    private var course: Course { store.course }

    var body: some View {
        AtlasPage {
            RecordsStatus(stores: stores)
            VStack(alignment: .leading, spacing: AtlasDesign.Space.inset) {
                Picker("Pool", selection: Binding(get: { course }, set: { store.course = $0 })) { ForEach(Course.allCases) { Text($0.poolName).tag($0) } }.pickerStyle(.segmented).disabled(!stores.sharing.scope.canEdit)
                if let value = store.swimPace.value {
                    VStack(alignment: .leading, spacing: AtlasDesign.Space.hair) {
                        Figure(value: Units.clock(value.pace), note: "for 100 \(course.poolUnit)")
                        Text("The pace you can hold, tested \(value.date.formatted(.dateTime.month(.wide).day())).").font(.title3)
                    }
                    if case .stale = store.swimPace { Label("It’s been over six weeks. Repeat the test to update your pace.", systemImage: "clock").font(.subheadline) }
                } else if case .ready = stores.records.status {
                    EmptyPicture(picture: .distance(4, palette: Look.shared.palette), sentence: "Time a 400 \(course.poolUnit) swim. Rest, then time 200 \(course.poolUnit) in the same pool.")
                }
                if stores.sharing.scope.canEdit { Button(store.swimTests.isEmpty ? "Enter swim times" : "Repeat swim test") { entering = true }.buttonStyle(AtlasActionStyle(emphasis: store.swimTests.isEmpty ? .primary : .secondary)) }
            }
            if let value = store.swimPace.value {
                EndurancePlot(question: "How your pace changed", readings: store.swimTests.map { ($0.date, $0.pace) }, value: Units.clock)
                AtlasSection("Zones per 100 \(course.poolUnit)") {
                    VStack(spacing: 0) {
                        ForEach(value.zones) { zone in AtlasRow("Zone \(zone.id)", value: zone.fastest.map { fast in zone.slowest.map { "\(Units.clock(fast)) to \(Units.clock($0))" } ?? "\(Units.clock(fast)) or slower" } ?? zone.slowest.map { "Under \(Units.clock($0))" }) }
                    }
                }
                sendOff
                AtlasSection("Tests") {
                    VStack(spacing: 0) {
                        ForEach(store.swimTests.reversed()) { test in
                            AtlasRow(test.date.formatted(.dateTime.month(.abbreviated).day().year()), detail: "\(test.long.distance.trainingNumber) \(course.poolUnit) in \(Units.clock(test.long.seconds)), \(test.short.distance.trainingNumber) \(course.poolUnit) in \(Units.clock(test.short.seconds))", value: Units.clock(test.pace))
                        }
                    }
                }
            }
            NavigationLink { OpenWaterPage(store: store, editable: stores.sharing.scope.canEdit) } label: { AtlasRow("Open water", value: store.openWater.isEmpty ? nil : store.openWater.count.formatted(), opens: true) }.buttonStyle(PressStyle())
            swims
        }
        .navigationTitle("Swimming").navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $entering) { SwimTimes(store: store, course: course).presentationBackground { AtlasRoom(isCalm: true) } }
        .fullScreenCover(isPresented: Binding(get: { session != nil }, set: { if !$0 { session = nil } })) {
            if let session { SendOffRibbon(plan: session, unit: course.poolUnit) }
        }
    }

    /// Pool swims with their lengths. SWOLF is the strokes and seconds of one length together.
    @ViewBuilder private var swims: some View {
        let rows = stores.history.current.workouts.filter { stores.history.current.extras[$0.id]?.swim?.course == course && stores.history.current.extras[$0.id]?.swim?.lengths != nil }
        if !rows.isEmpty {
            AtlasSection("Swims in this pool") {
                LazyVStack(spacing: AtlasDesign.Space.related) {
                    ForEach(rows, id: \.id) { row in
                        if let lengths = stores.history.current.extras[row.id]?.swim?.lengths { DisclosureGroup(WorkoutLook.when(row.startedAt)) { detail(row.id, lengths) } }
                    }
                }
                Text("SWOLF adds the strokes and seconds of a length, and lower is better. Drills and kicks don’t count.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
            }
        }
    }

    private func detail(_ id: UUID, _ lengths: [SwimLength]) -> some View {
        VStack(spacing: 0) {
            ForEach(SwimLength.Kind.allCases, id: \.self) { stroke in
                if let report = store.strokes(id, stroke) {
                    AtlasRow(stroke.rawValue.athleteTitle, detail: "\(report.lengths) lengths, \(report.metersPerStroke.trainingNumber) m per stroke", value: "SWOLF \(Words.tenth(report.swolf))")
                }
            }
            ForEach(lengths.indices, id: \.self) { index in
                let length = lengths[index], one = StrokeReport.of([length], stroke: length.kind, course: course)
                AtlasRow("Length \(index + 1), \(length.kind.rawValue.athleteTitle.lowercased())", detail: "\(length.strokes) strokes" + (one.map { ", SWOLF \(Words.tenth($0.swolf))" } ?? ""), value: Units.clock(length.seconds))
            }
        }
    }

    private var sendOff: some View {
        AtlasSection("Swim a set") {
            Text("\(Int(reps)) \(reps == 1 ? "repeat" : "repeats") of \(Int(course.length) * lengths) \(course.poolUnit)").font(.title3.monospacedDigit())
            Slider(value: $reps, in: 1...100, step: 1).accessibilityLabel("Repeats")
            Stepper("\(lengths) \(lengths == 1 ? "length" : "lengths") each", value: $lengths, in: 1...60)
            TrainingField("Least rest in seconds", $rest)
            if let pause = TypedNumber.value(rest), (0...3600).contains(pause),
               let plan = store.sendOff(reps: Int(reps), distance: Double(lengths) * course.length, rest: pause) {
                Facts([.init("Leave every", Units.clock(plan.interval)), .init("Expected rest", Units.clock(plan.rest))])
                Button("Start the set") { session = plan }.buttonStyle(AtlasActionStyle(emphasis: .primary))
            }
        }
    }
}

private struct SwimTimes: View {
    let store: EnduranceStore
    let course: Course
    @State private var long = ""
    @State private var short = ""
    @State private var date = Date.now
    @Environment(\.dismiss) private var dismiss
    private var test: SwimTest? {
        guard let first = long.trainingSeconds, let second = short.trainingSeconds else { return nil }
        return try? SwimTest(date: date, long: .init(distance: 400, seconds: first, course: course),
                             short: .init(distance: 200, seconds: second, course: course))
    }
    var body: some View {
        NavigationStack {
            AtlasForm {
                DatePicker("Test date", selection: $date, in: ...Date.now, displayedComponents: .date)
                TrainingField("400 \(course.poolUnit)", $long, time: true)
                TrainingField("200 \(course.poolUnit)", $short, time: true)
                if !long.isEmpty && !short.isEmpty && test == nil { Text("Check both times. The shorter swim needs a faster pace.") }
                FormAction("Save swim test", isReady: test != nil) {
                    if let test { store.save(test); HapticPlayer.shared.play(.confirm); dismiss() }
                }
            }.navigationTitle("\(course.poolName) pool").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }.tint(AtlasDesign.Ink.primary)
    }
}

/// The time to the next start as dots that drain.
struct SendOffRibbon: View {
    let plan: SendOff
    let unit: String
    @State private var start = Date.now
    @ScaledMetric(relativeTo: .largeTitle) private var digits = 88.0
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            AtlasRoom()
            VStack(alignment: .leading, spacing: AtlasDesign.Space.group) {
                Text("\(plan.reps) \(plan.reps == 1 ? "repeat" : "repeats") of \(plan.distance.trainingNumber) \(unit)").font(AtlasDesign.TypeStyle.heading)
                Spacer(minLength: 0)
                TimelineView(.periodic(from: start, by: 0.25)) { frame in
                    if let next = plan.next(startedAt: start, now: frame.date) {
                        let left = 1 - frame.date.timeIntervalSince(start).truncatingRemainder(dividingBy: plan.interval) / plan.interval
                        VStack(alignment: .leading, spacing: AtlasDesign.Space.inset) {
                            DotView(picture: .drain(left, columns: 20, rows: 12, palette: Look.shared.palette)).frame(maxWidth: .infinity).accessibilityHidden(true)
                            Text(Units.clock(Double(next.seconds))).font(.system(size: digits, weight: .light).monospacedDigit()).minimumScaleFactor(0.5).lineLimit(1)
                                .onChange(of: next.seconds) { old, seconds in
                                    if seconds > old { HapticPlayer.shared.play(.go) } else if seconds <= 3 { HapticPlayer.shared.play(.countdown) }
                                }
                            Text(next.rep == plan.reps ? "Last repeat. The set ends then." : "Then repeat \(next.rep + 1) of \(plan.reps)").font(.title3)
                        }
                    } else if frame.date >= start {
                        VStack(alignment: .leading, spacing: AtlasDesign.Space.inset) {
                            DotView(picture: .drain(1, columns: 20, rows: 12, palette: Look.shared.palette), lightsUp: true).frame(maxWidth: .infinity).accessibilityHidden(true)
                            Text("Set complete").font(.largeTitle.weight(.light))
                        }
                        .onAppear { HapticPlayer.shared.play(.stop) }
                    }
                }
                Spacer(minLength: 0)
                Button("End set") { dismiss() }.buttonStyle(AtlasActionStyle(emphasis: .primary))
            }
            .padding(AtlasDesign.Space.gutter)
        }
        .foregroundStyle(AtlasDesign.Ink.primary)
        .onAppear { ScreenAwake.shared.begin(.workout); HapticPlayer.shared.prepare(); HapticPlayer.shared.play(.go) }
        .onDisappear { ScreenAwake.shared.end(.workout) }
    }
}

private struct OpenWaterPage: View {
    let store: EnduranceStore
    let editable: Bool
    @State private var date = Date.now
    @State private var place = ""
    @State private var planned = ""
    @State private var swum = ""
    @State private var temp = ""
    @State private var suit: Bool?
    var body: some View {
        AtlasForm {
            if editable {
                Section("Add a swim") {
                    DatePicker("Swam on", selection: $date, in: ...Date.now)
                    TextField("Place", text: $place)
                    TrainingField("Distance swum in meters", $swum)
                    TrainingField("Planned meters, if known", $planned)
                    TrainingField("Water temperature in °C", $temp, signed: true)
                    Picker("Wetsuit", selection: $suit) {
                        Text("Unspecified").tag(Bool?.none)
                        Text("Yes").tag(true as Bool?)
                        Text("No").tag(false as Bool?)
                    }
                }
                FormAction("Log swim", isReady: swum.trainingValue != nil && (planned.isEmpty || planned.trainingValue != nil) && (temp.isEmpty || TypedNumber.value(temp) != nil)) {
                    guard let meters = swum.trainingValue else { return }
                    store.save(OpenWaterSwim(date: date, place: place.isEmpty ? nil : place, celsius: TypedNumber.value(temp),
                                             wetsuit: suit, plannedMeters: planned.trainingValue, swumMeters: meters))
                    HapticPlayer.shared.play(.confirm)
                    swum = ""; planned = ""; temp = ""; place = ""; suit = nil
                }
            }
            ForEach(store.openWater.sorted { $0.date > $1.date }) { swim in
                Section(swim.date.formatted()) {
                    if let name = swim.place { Text(name).font(.headline) }
                    if let distance = swim.swumMeters { LabeledContent("Swam", value: "\(distance.trainingNumber) m") }
                    if let drift = swim.drift { LabeledContent("Difference from plan", value: drift.formatted(.percent.precision(.fractionLength(1)))) }
                    if let temp = swim.celsius { LabeledContent("Water", value: "\(temp.trainingNumber) °C") }
                    if let suit = swim.wetsuit { Text(suit ? "Wore a wetsuit" : "No wetsuit") }
                }
            }
        }.navigationTitle("Open water").navigationBarTitleDisplayMode(.inline)
    }
}
