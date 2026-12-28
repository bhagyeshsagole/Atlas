import SwiftUI

/// Changes one entry before it is saved.
struct EntryEditor: View {
    let stores: AthleteStores
    let entry: AskEntry
    let done: (AskEntry) -> Void

    var body: some View {
        NavigationStack {
            switch entry.what {
            case .food(let name, let kcal, let protein, let carbs, let fat): FoodEditor(entry: entry, name: name, numbers: [kcal, protein, carbs, fat].map(EditorNumber.text), done: done)
            case .workout(let workout): WorkoutEditor(stores: stores, entry: entry, workout: workout, done: done)
            case .tag(let tag): TagEditor(entry: entry, tag: tag, done: done)
            case .drink, .weight, .night: AmountEditor(stores: stores, entry: entry, done: done)
            }
        }
        .tint(AtlasDesign.Ink.primary)
        .presentationDetents(isShort ? [.medium, .large] : [.large])
        .presentationBackground { AtlasRoom(isCalm: true) }
    }

    private var isShort: Bool { switch entry.what { case .drink, .weight, .night, .tag: true; default: false } }
}

private enum EditorNumber {
    static func text(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...1)).grouping(.never)) }
}

/// Close and Done, the same in every editor.
private struct EditorBar: ViewModifier {
    let title: String
    let isReady: Bool
    let save: () -> Void
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content.navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { save(); dismiss() }.disabled(!isReady).accessibilityIdentifier("entry.done") }
            }
    }
}

private extension AskEntry {
    /// The day and the time in one value for a date picker.
    var moment: Date {
        let calendar = Calendar.current, start = calendar.startOfDay(for: day), now = calendar.dateComponents([.hour, .minute], from: .now)
        let minutes = minute ?? (now.hour ?? 12) * 60 + (now.minute ?? 0)
        return min(calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: start) ?? start, .now)
    }

    /// Takes the picked moment. The time counts only when someone changed it, so that "now" stays now.
    mutating func move(to date: Date, from old: Date) {
        guard date != old else { return }
        let calendar = Calendar.current, time = calendar.dateComponents([.hour, .minute], from: date)
        day = calendar.startOfDay(for: date)
        minute = (time.hour ?? 12) * 60 + (time.minute ?? 0)
    }
}

private struct FoodEditor: View {
    let entry: AskEntry
    @State var name: String
    /// Kilocalories, protein, carbs and fat.
    @State var numbers: [String]
    let done: (AskEntry) -> Void
    @State private var meal = ""
    @State private var date = Date.now
    @State private var start = Date.now

    private var values: [Double]? {
        let found = numbers.enumerated().compactMap { index, text in (text.trimmed.isEmpty ? 0 : TypedNumber.value(text)).flatMap { (0...(index == 0 ? 10_000 : 1_000)).contains($0) ? $0 : nil } }
        return found.count == 4 ? found : nil
    }

    var body: some View {
        AtlasForm {
            Section {
                TextField("Name", text: $name, axis: .vertical)
                ForEach(0..<4, id: \.self) { index in SettingField(title: ["Energy", "Protein", "Carbs", "Fat"][index], hint: "0", text: $numbers[index], unit: index == 0 ? "kcal" : "g") }
            } footer: { if values == nil { Text("Check the numbers.") } }
            Section {
                Picker("Meal", selection: $meal) {
                    Text("By the time").tag("")
                    ForEach(["breakfast", "lunch", "dinner", "snack"], id: \.self) { Text($0.capitalizedFirst).tag($0) }
                }
                MomentPicker(title: "Eaten", date: $date, latest: .now)
            }
        }
        .modifier(EditorBar(title: "Food", isReady: values != nil && !name.trimmed.isEmpty) {
            guard let values else { return }
            var next = entry
            next.what = .food(name: name.trimmed, kcal: values[0], proteinG: values[1], carbsG: values[2], fatG: values[3])
            next.meal = meal.isEmpty ? nil : meal
            next.move(to: date, from: start)
            done(next)
        })
        .onAppear { (meal, date, start) = (entry.meal ?? "", entry.moment, entry.moment) }
    }
}

/// A drink, a weigh-in or a night: one number and its day.
private struct AmountEditor: View {
    let stores: AthleteStores
    let entry: AskEntry
    let done: (AskEntry) -> Void
    @State private var text = ""
    @State private var minutes = ""
    @State private var kind = IntakeEntry.Kind.water
    @State private var date = Date.now
    @State private var start = Date.now
    private var unit: MassUnit { stores.strength.unit }

    private var what: AskEntry.What? {
        let value = TypedNumber.value(text)
        switch entry.what {
        case .drink: return value.flatMap { (1...(kind == .caffeine ? 1_000 : 10_000)).contains($0) ? .drink(kind, amount: $0) : nil }
        case .weight: return value.map(unit.kg).flatMap { (20...400).contains($0) ? .weight(kg: $0) : nil }
        case .night:
            let hours = (value ?? 0) + (TypedNumber.value(minutes) ?? 0) / 60
            return hours > 0 && hours <= 16 ? .night(hours: hours) : nil
        default: return nil
        }
    }

    var body: some View {
        AtlasForm {
            Section {
                switch entry.what {
                case .drink:
                    Picker("Drink", selection: $kind) { Text("Water").tag(IntakeEntry.Kind.water); Text("Caffeine").tag(IntakeEntry.Kind.caffeine) }
                    SettingField(title: "Amount", hint: "250", text: $text, unit: kind.quantityUnit)
                    MomentPicker(title: "When", date: $date, latest: .now)
                case .weight:
                    SettingField(title: "Weight", hint: unit == .kg ? "72.5" : "160", text: $text, unit: unit.rawValue)
                    MomentPicker(title: "Day", date: $date, latest: .now, showsTime: false)
                default:
                    SettingField(title: "Hours", hint: "7", text: $text, unit: "h")
                    SettingField(title: "Minutes", hint: "30", text: $minutes, unit: "min", keys: .numberPad)
                    MomentPicker(title: "Woke up on", date: $date, latest: .now, showsTime: false)
                }
            } footer: { if what == nil, !text.trimmed.isEmpty { Text("Check the number and its unit.") } }
        }
        .modifier(EditorBar(title: AskWords.title(entry), isReady: what != nil) {
            guard let what else { return }
            var next = entry
            next.what = what
            next.move(to: date, from: start)
            if case .drink = what {} else { next.minute = nil }
            done(next)
        })
        .onAppear {
            (date, start) = (entry.moment, entry.moment)
            switch entry.what {
            case .drink(let kind, let amount): (self.kind, text) = (kind, EditorNumber.text(amount))
            case .weight(let kg): text = EditorNumber.text(unit.from(kg: kg))
            case .night(let hours?):
                let all = Int((hours * 60).rounded())
                (text, minutes) = ("\(all / 60)", "\(all % 60)")
            default: break
            }
        }
    }
}

private struct TagEditor: View {
    let entry: AskEntry
    @State var tag: JournalTag
    let done: (AskEntry) -> Void
    @State private var date = Date.now

    var body: some View {
        AtlasForm {
            Section {
                Picker("Tag", selection: $tag) { ForEach(JournalTag.allCases) { Text($0.rawValue.athleteTitle).tag($0) } }
                MomentPicker(title: "Day", date: $date, latest: .now, showsTime: false)
            }
        }
        .modifier(EditorBar(title: "Journal", isReady: true) {
            var next = entry
            (next.what, next.day) = (.tag(tag), Calendar.current.startOfDay(for: date))
            done(next)
        })
        .onAppear { date = entry.moment }
    }
}

// MARK: - A workout

private struct WorkoutEditor: View {
    struct SetDraft: Identifiable { var id = UUID(); var reps = "", weight = ""; var rir: Double?; var seconds: Int? }
    struct LiftDraft: Identifiable { var id = UUID(); var name: String; var muscle: String?; var exercise: UUID?; var sets: [SetDraft] }
    struct ClimbDraft: Identifiable { var id = UUID(); var grade = "", count = 1, outcome = ClimbOutcome.send }

    let stores: AthleteStores
    let entry: AskEntry
    let workout: AskWorkout
    let done: (AskEntry) -> Void
    @State private var sport = Discipline.lifting
    @State private var title = ""
    @State private var minutes = ""
    @State private var distance = ""
    @State private var lifts: [LiftDraft] = []
    @State private var climbs: [ClimbDraft] = []
    @State private var date = Date.now
    @State private var start = Date.now
    @State private var picks: Pick?

    private enum Pick: Identifiable { case new, change(UUID); var id: String { if case .change(let id) = self { id.uuidString } else { "new" } } }

    private var unit: MassUnit { stores.strength.unit }
    private var usesMiles: Bool { UserPreferences.shared.distanceUnit == "mi" }
    private var isMoving: Bool { [.running, .cycling, .swimming].contains(sport) }
    private var isClimbing: Bool { sport == .bouldering || sport == .ropeClimbing }
    private var distanceUnit: String { sport == .swimming ? "m" : usesMiles ? "mi" : "km" }

    private var result: AskWorkout {
        var next = AskWorkout(discipline: sport, title: title.trimmed.isEmpty ? sport.displayTitle : title.trimmed)
        next.seconds = TypedNumber.value(minutes).flatMap { (0.5...1_440).contains($0) ? Int(($0 * 60).rounded()) : nil }
        if isMoving { next.meters = TypedNumber.value(distance).map { sport == .swimming ? $0 : usesMiles ? Units.km(miles: $0) * 1_000 : $0 * 1_000 }.flatMap { (1...500_000).contains($0) ? $0 : nil } }
        if sport == .lifting {
            next.lifts = lifts.map { lift in
                .init(id: lift.id, name: lift.name, muscle: lift.muscle, exercise: lift.exercise, sets: lift.sets.map { set in
                    .init(id: set.id, reps: TypedNumber.value(set.reps).flatMap { (1...500).contains($0) ? Int($0) : nil }, kg: TypedNumber.value(set.weight).flatMap { $0 > 0 ? unit.kg($0) : nil }, rir: set.rir, seconds: set.seconds)
                })
            }
        }
        if isClimbing { next.climbs = climbs.compactMap { climb in scale(climb.grade).map { .init(id: climb.id, scale: $0.scale, grade: $0.grade, count: climb.count, outcome: climb.outcome) } } }
        return next
    }

    private func scale(_ grade: String) -> (scale: GradeScale, grade: String)? {
        let grade = grade.trimmed
        return GradeScale.allCases.first { $0.isBouldering == (sport == .bouldering) && $0.level(of: grade) != nil }.map { ($0, $0 == .vScale ? grade.uppercased() : grade) }
    }

    var body: some View {
        let gap = result.gap, isGradeWrong = isClimbing && climbs.contains { scale($0.grade) == nil }
        AtlasForm {
            Section {
                TextField("Name of the workout", text: $title)
                Picker("Sport", selection: $sport) { ForEach([Discipline.lifting, .bouldering, .ropeClimbing, .running, .swimming, .cycling]) { Text($0.displayTitle).tag($0) } }
                SettingField(title: "Duration", hint: "45", text: $minutes, unit: "min")
                if isMoving { SettingField(title: "Distance", hint: sport == .swimming ? "1500" : "5", text: $distance, unit: distanceUnit) }
                MomentPicker(title: "Finished", date: $date, latest: .now)
            }
            if sport == .lifting {
                ForEach($lifts) { $lift in
                    Section {
                        Button { picks = .change(lift.id) } label: { LabeledContent("Exercise", value: lift.name) }
                        ForEach($lift.sets) { $set in setRow($set, number: (lift.sets.firstIndex { $0.id == set.id } ?? 0) + 1) }.onDelete { lift.sets.remove(atOffsets: $0) }
                        Button("Add a set") { lift.sets.append(SetDraft(reps: lift.sets.last?.reps ?? "", weight: lift.sets.last?.weight ?? "")) }
                        Button("Remove \(lift.name)", role: .destructive) { lifts.removeAll { $0.id == lift.id } }
                    }
                }
                Section { Button("Add an exercise") { picks = .new } }
            }
            if isClimbing {
                Section {
                    ForEach($climbs) { $climb in
                        VStack(alignment: .leading, spacing: 8) {
                            SettingField(title: "Grade", hint: sport == .bouldering ? "V4" : "5.10a", text: $climb.grade, keys: .asciiCapable, problem: climb.grade.trimmed.isEmpty || scale(climb.grade) != nil ? nil : "This isn’t a grade Atlas knows.")
                            Stepper("\(climb.count) times", value: $climb.count, in: 1...60)
                            Picker("Result", selection: $climb.outcome) { Text("Tried").tag(ClimbOutcome.attempt); Text("Sent").tag(ClimbOutcome.send); Text("Flashed").tag(ClimbOutcome.flash); Text("Onsighted").tag(ClimbOutcome.onsight) }
                        }
                    }
                    .onDelete { climbs.remove(atOffsets: $0) }
                    Button("Add a climb") { climbs.append(ClimbDraft()) }
                }
            }
            if let gap { Section { Label(AskWords.gap(gap), systemImage: "exclamationmark.triangle").font(.footnote) } }
        }
        .sheet(item: $picks) { pick in
            ExercisePicker(userId: stores.account) { found in
                if case .change(let id) = pick, let index = lifts.firstIndex(where: { $0.id == id }) { (lifts[index].name, lifts[index].exercise) = (found.name, found.id) } else {
                    lifts.append(LiftDraft(name: found.name, exercise: found.id, sets: [SetDraft()]))
                }
            }
        }
        .modifier(EditorBar(title: "Workout", isReady: !isGradeWrong) {
            var next = entry
            next.what = .workout(result)
            // The form shows when it finished. The entry keeps when it started.
            if date != start { next.move(to: date.addingTimeInterval(-Double(result.seconds ?? 0)), from: start) }
            done(next)
        })
        .onAppear(perform: show)
    }

    private func setRow(_ set: Binding<SetDraft>, number: Int) -> some View {
        HStack(spacing: 6) {
            Text("Set \(number)").foregroundStyle(AtlasDesign.Ink.secondary)
            Spacer(minLength: 8)
            if let seconds = set.wrappedValue.seconds, set.wrappedValue.reps.isEmpty { Text("\(seconds) s") } else {
                TextField("8", text: set.reps).keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(maxWidth: 56).accessibilityLabel("Reps in set \(number)")
                Text("reps").foregroundStyle(AtlasDesign.Ink.secondary)
            }
            TextField("body", text: set.weight).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 72).accessibilityLabel("Weight of set \(number) in \(unit.rawValue), empty for body weight")
            Text(unit.rawValue).foregroundStyle(AtlasDesign.Ink.secondary)
        }
        .monospacedDigit()
    }

    private func show() {
        guard title.isEmpty else { return }
        (sport, title) = (workout.discipline, workout.title)
        minutes = workout.seconds.map { EditorNumber.text(Double($0) / 60) } ?? ""
        distance = workout.meters.map { (sport == .swimming ? $0 : usesMiles ? Units.miles(km: $0 / 1_000) : $0 / 1_000).formatted(.number.precision(.fractionLength(0...2)).grouping(.never)) } ?? ""
        lifts = workout.lifts.map { lift in
            LiftDraft(id: lift.id, name: lift.name, muscle: lift.muscle, exercise: lift.exercise, sets: lift.sets.map { set in
                SetDraft(id: set.id, reps: set.reps.map(String.init) ?? "", weight: set.kg.map { EditorNumber.text(unit.from(kg: $0)) } ?? "", rir: set.rir, seconds: set.seconds)
            })
        }
        climbs = workout.climbs.map { ClimbDraft(id: $0.id, grade: $0.grade, count: $0.count, outcome: $0.outcome) }
        // A time in the entry is when it started.
        let end = entry.minute == nil ? entry.moment : min(entry.moment.addingTimeInterval(Double(workout.seconds ?? 0)), .now)
        (date, start) = (end, end)
    }
}
