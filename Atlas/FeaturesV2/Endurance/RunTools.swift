import SwiftUI

struct RunTools: View {
    let distance: RaceDistance
    @State private var goal = ""
    @State private var length = ""
    @State private var segment = ""
    @State private var ceiling: Double?
    @State private var negative = 0.0
    @State private var slope = ""
    @State private var speed = ""
    @State private var grade = ""
    @State private var air = ""
    @State private var dew = ""
    @State private var gel = ""
    @State private var drink = ""
    @State private var marks = [Date]()
    @State private var lane = 1
    @State private var lastLaps = [Date]()

    var body: some View {
        AtlasForm {
            Section("Split plan") {
                TrainingField("Distance in meters", $length)
                TrainingField("Time goal", $goal, time: true)
                if let seconds = goal.trainingSeconds {
                    Slider(value: Binding(get: { seconds }, set: { goal = Units.clock(max(30, $0)) }),
                           in: 0...max(7200, ceiling ?? seconds * 1.25, seconds), step: 30, onEditingChanged: { moving in
                               ceiling = moving ? seconds * 1.25 : nil
                           })
                        .accessibilityLabel("Finish time").accessibilityValue(Units.clock(seconds))
                }
                Picker("Split every", selection: $segment) {
                    Text("1 km").tag("")
                    Text("1 mi").tag("mile")
                    Text("400 m").tag("lap")
                }
                TrainingField("Average slope in percent", $slope, signed: true)
                Stepper("Second half \(Int(negative))% faster", value: $negative, in: 0...10)
                if let meters = length.trainingValue, let seconds = goal.trainingSeconds,
                   let percent = slope.isEmpty ? 0 : TypedNumber.value(slope), abs(percent) <= 45 {
                    let every = segment == "mile" ? Units.kmPerMile * 1000 : segment == "lap" ? 400.0 : 1000
                    if let plan = SplitPlan.build(meters: meters, goal: seconds, every: every, negative: negative / 100,
                                                  grades: Array(repeating: percent / 100, count: min(Int(meters / every) + 1, 500))) {
                        DisclosureGroup("Splits for \(Units.clock(plan.total))") {
                            ForEach(plan.splits) { split in
                                LabeledContent("\(split.index). \(split.meters.trainingNumber) m",
                                               value: "\(Units.clock(split.seconds)), total \(Units.clock(split.elapsed))")
                            }
                        }
                    } else { Text("Use a shorter distance or longer splits.") }
                    fuel(seconds: seconds, meters: meters)
                }
            }
            Section("Treadmill") {
                TrainingField("Speed in km/h", $speed)
                TrainingField("Incline in percent", $grade)
                if let kph = speed.trainingValue, kph >= 0.1, let percent = TypedNumber.value(grade),
                   let flat = Treadmill.flatPace(kph: kph, grade: percent / 100) {
                    LabeledContent("Estimated pace on flat ground", value: Units.clock(flat) + " /km")
                } else if !grade.isEmpty { Text("Enter a speed and an incline between 0% and 25%.") }
            }
            Section("Heat and humidity") {
                TrainingField("Air temperature in °C", $air, signed: true)
                TrainingField("Dew point in °C", $dew, signed: true)
                if let temp = TypedNumber.value(air), let point = TypedNumber.value(dew),
                   (-80...70).contains(temp), (-100...temp).contains(point) {
                    let heat = HeatPace.adjust(celsius: temp, dewPoint: point)
                    Text("Estimated slowdown of \((heat.low * 100).trainingNumber)% to \((heat.high * 100).trainingNumber)%. Pace charts differ.")
                    if heat.isRisky { Label("High heat risk. Find shade and water or run at a cooler time.", systemImage: "exclamationmark.triangle") }
                } else if !dew.isEmpty { Text("Check the temperatures. Dew point can’t exceed air temperature.") }
            }
            track
        }
        .navigationTitle("Run tools").navigationBarTitleDisplayMode(.inline)
        .onAppear { if length.isEmpty, let meters = distance.legs?.run { length = MealNumbers.text(meters) } }
    }

    @ViewBuilder private func fuel(seconds: Double, meters: Double) -> some View {
        TrainingField("Minutes between gels", $gel)
        TrainingField("Minutes between drinks", $drink)
        let schedule = FuelSchedule(reminders: [FuelSchedule.Reminder.Kind.gel, .drink].compactMap { kind in
            guard let minutes = Int(kind == .gel ? gel : drink), (1...1440).contains(minutes) else { return nil }
            return .init(kind: kind, every: .minutes(minutes))
        })
        if !schedule.reminders.isEmpty {
            DisclosureGroup("Fuel plan") {
                let minutes = Int(seconds / 60)
                let due = (0..<minutes).compactMap { m -> String? in
                    let t = Double(m * 60)
                    let items = schedule.due(from: (t, 0), to: (t + 60, 0))
                    return items.isEmpty ? nil : Units.clock(t + 60) + "  " + items.map(\.kind.rawValue).joined(separator: ", ")
                }
                if due.isEmpty { Text("Nothing due before the finish.") }
                ForEach(due, id: \.self) { Text($0) }
            }
        }
    }

    private var track: some View {
        Section("Track laps") {
            Stepper("Lane \(lane)", value: $lane, in: 1...9)
                .disabled(!marks.isEmpty || !lastLaps.isEmpty)
            if let start = marks.first {
                Text(start, style: .timer).font(.largeTitle.weight(.light).monospacedDigit())
                if lastLaps.count > 1 {
                    let lap = Track.lap(lane: lane)
                    let past = lastLaps.enumerated().map { (Double($0.offset) * lap, $0.element.timeIntervalSince(lastLaps[0])) }
                    if let end = marks.last, marks.count > 1,
                       let lead = Ghost.secondsAhead(meters: Double(marks.count - 1) * lap, seconds: end.timeIntervalSince(start), past: past) {
                        GhostStrip(lead: lead)
                    }
                }
            }
            Button(marks.isEmpty ? "Start laps" : "Mark lap") {
                marks.append(.now)
                HapticPlayer.shared.play(.tick)
            }
            let laps = Track.laps(marks, lane: lane)
            ForEach(laps.indices.reversed(), id: \.self) { index in
                LabeledContent("Lap \(index + 1)", value: "\(Units.clock(laps[index].seconds)), \(Units.clock(laps[index].pace)) /km")
            }
            if !laps.isEmpty { Button("Compare with these laps") { lastLaps = marks; marks = [] } }
            if !marks.isEmpty || !lastLaps.isEmpty { Button("Clear lap times", role: .destructive) { marks = []; lastLaps = [] } }
        }
    }
}

/// Behind or ahead of the last set of laps, up to 30 seconds each way from the middle.
private struct GhostStrip: View {
    let lead: Double
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(abs(lead).trainingNumber) s \(lead >= 0 ? "ahead of" : "behind") the last set of laps")
            DotView(picture: .balance(lead / 30, role: .training, palette: Look.shared.palette)).frame(maxWidth: .infinity, maxHeight: 40).accessibilityHidden(true)
        }
    }
}

extension DotPicture {
    /// A row that fills to the right when ahead and to the left when behind.
    static func balance(_ share: Double, role: DotRole, palette: DotPalette) -> DotPicture {
        let half = 15, count = Int((min(abs(share), 1) * Double(half)).rounded())
        return grid(columns: half * 2 + 1, rows: 3, palette: palette) { x, y in
            let place = x - half
            if place == 0 { return Cell(role, lit: 1, shade: 0.2) }
            return Cell(role, lit: (share >= 0 ? place > 0 && place <= count : place < 0 && -place <= count) ? 1 : 0, hint: y == 1 ? 1 : 0)
        }
    }
}
