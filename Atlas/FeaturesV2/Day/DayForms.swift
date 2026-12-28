import SwiftUI

/// The forms that the panel of a part opens. Each one starts on the day it was opened from.
enum DayForm: Identifiable, Hashable {
    case intake(IntakeEntry.Kind, Date), weight(Date), night(Date), sleepSource, bedtime, feeling(Date), journal(Date), modes, readings, write, foodTarget, finished(Date), meal(Date), checklist(UUID)
    var id: Self { self }

    /// Short forms leave the pentagon visible.
    var isShort: Bool {
        switch self { case .intake, .weight, .night, .sleepSource, .feeling, .foodTarget, .write: true; default: false }
    }
}

struct DayFormSheet: View {
    let stores: AthleteStores
    let form: DayForm
    var follow: (QuickDestination) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if case .meal(let day) = form {
            MealEntry(account: stores.account, day: Calendar.current.isDateInToday(day) ? nil : day)
        } else {
            NavigationStack {
                page.toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            }
            .tint(AtlasDesign.Ink.primary)
        }
    }

    @ViewBuilder private var page: some View {
        switch form {
        case .intake(let kind, let day): IntakeForm(stores: stores, kind: kind, day: day)
        case .weight(let day): IntakeForm(stores: stores, kind: nil, day: day)
        case .night(let day): NightForm(stores: stores, day: day)
        case .sleepSource: SleepSourcePage(stores: stores)
        case .bedtime: SleepPage(stores: stores)
        case .feeling(let day): FeelingForm(stores: stores, day: day)
        case .journal(let day): DayJournal(stores: stores, start: day)
        case .modes: TrainingModes(recovery: stores.recovery)
        case .readings: RecoveryPage(stores: stores)
        case .write: QuickLog(stores: stores, follow: follow)
        case .foodTarget: FoodTargetForm(stores: stores)
        case .finished(let day): FinishedForm(stores: stores, day: day)
        case .checklist(let id): RacePage(stores: stores, id: id, checklist: true)
        case .meal: EmptyView()
        }
    }
}

extension Date {
    /// This clock time on another day.
    func moved(to day: Date) -> Date {
        let calendar = Calendar.current, time = calendar.dateComponents([.hour, .minute], from: self)
        return calendar.date(bySettingHour: time.hour ?? 12, minute: time.minute ?? 0, second: 0, of: day) ?? day
    }
}

// MARK: - The night

/// Types in a night, with both times or with the hours alone.
struct NightForm: View {
    let stores: AthleteStores
    let day: Date
    @State private var knowsTimes = true
    @State private var bed = Date.now
    @State private var wake = Date.now
    @State private var hours = 7.5
    @State private var isReady = false
    @Environment(\.dismiss) private var dismiss

    private var typed: TypedNight? { stores.recovery.typedNight(on: day) }
    private var length: Double { knowsTimes ? wake.timeIntervalSince(bed) / 3_600 : hours }
    private var isValid: Bool { length > 0 && length <= 16 }

    var body: some View {
        AtlasForm {
            Section {
                Figure(value: isValid ? Words.hours(length) : "Check the times", isSmall: !isValid)
                Picker("What do you know?", selection: $knowsTimes) {
                    Text("Both times").tag(true)
                    Text("Only the hours").tag(false)
                }
                .pickerStyle(.segmented)
                if knowsTimes {
                    DatePicker("Asleep", selection: $bed, in: ...wake)
                    DatePicker("Awake", selection: $wake, in: ...Date.now)
                } else {
                    Stepper("Slept \(Words.hours(hours))", value: $hours, in: 0.5...16, step: 0.25)
                }
            } footer: {
                Text("This is the night before \(Words.day(day).lowercasedToday). Your entry counts before the one from a device.")
            }
            FormAction("Save the night", isReady: isValid, id: "night.save") {
                if knowsTimes { stores.recovery.saveNight(bed: bed, wake: wake, on: day) } else { stores.recovery.saveNight(hours: hours, on: day) }
                HapticPlayer.shared.play(.confirm)
                dismiss()
            }
            if typed != nil {
                Section {
                    Button("Use the device’s night again", role: .destructive) {
                        stores.recovery.removeNight(on: day)
                        dismiss()
                    }
                }
            }
        }
        .navigationTitle(typed == nil ? "Type in the night" : "Change the night").navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: fill)
    }

    private func fill() {
        guard !isReady else { return }
        isReady = true
        let calendar = Calendar.current, morning = calendar.startOfDay(for: day)
        let measured = stores.recovery.nights.first { calendar.isDate($0.day, inSameDayAs: day) }?.asleep
        let usual = stores.today.wakeMinutes ?? 7 * 60
        wake = min(typed?.wake ?? measured.flatMap { $0.duration > 0 ? $0.end : nil } ?? morning.addingTimeInterval(Double(usual) * 60), .now)
        bed = typed?.bed ?? measured.flatMap { $0.duration > 0 ? $0.start : nil } ?? wake.addingTimeInterval(-7.5 * 3_600)
        if let typed {
            hours = typed.hours
            knowsTimes = typed.bed != nil
        }
    }
}

private extension String {
    /// "Today" inside a sentence. A weekday keeps its capital.
    var lowercasedToday: String { self == "Today" || self == "Yesterday" ? lowercased() : self }
}

/// Which device decides about the night, when several send one.
struct SleepSourcePage: View {
    let stores: AthleteStores

    var body: some View {
        let sources = stores.recovery.sources(of: .sleepHours), chosen = stores.recovery.choices[.sleepHours]
        AtlasForm {
            Section {
                row("Automatic", "Atlas takes the device with the fullest nights.", isOn: chosen == nil) { stores.recovery.choose(nil, for: .sleepHours) }
                ForEach(sources, id: \.source) { item in
                    row(stores.recovery.name(of: item.source) ?? item.source.deviceName, "\(item.days) of the last 28 nights", isOn: chosen == item.source) { stores.recovery.choose(item.source, for: .sleepHours) }
                }
            } header: { Text("Whose night counts?") } footer: {
                Text(sources.isEmpty ? "No device has sent a night in the last four weeks." : "A night you type in always counts first.")
            }
            Section { NavigationLink("Devices and readings") { RecoveryPage(stores: stores) } }
        }
        .navigationTitle("Sleep source").navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ title: String, _ detail: String, isOn: Bool, choose: @escaping () -> Void) -> some View {
        Button {
            choose()
            HapticPlayer.shared.play(.tick)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    Text(detail).font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary)
                }
                Spacer()
                if isOn { Image(systemName: "checkmark").fontWeight(.semibold) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: - How someone feels

/// Soreness and stress from 1 to 5. Nobody has to answer both.
struct FeelingForm: View {
    let stores: AthleteStores
    let day: Date
    @State private var soreness: Int?
    @State private var stress: Int?
    @State private var region: BodyRegion?
    @State private var isReady = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        AtlasForm {
            Section {
                scale("Sore muscles", ["None", "A little", "Some", "Very", "It hurts"], $soreness)
                if (soreness ?? 1) > 1 {
                    Picker("Where?", selection: $region) {
                        Text("All over").tag(nil as BodyRegion?)
                        ForEach(BodyRegion.allCases) { Text($0.rawValue.athleteTitle).tag(Optional($0)) }
                    }
                }
                scale("Stress", ["None", "A little", "Some", "A lot", "Too much"], $stress)
            } footer: {
                Text("Only what you log here. Your answers appear in your journal, where Atlas compares them with your nights.")
            }
            FormAction("Save", isReady: soreness != nil || stress != nil, id: "feeling.save") { save() }
            if (soreness ?? 0) >= 4 {
                Section { NavigationLink("Mark an injury or a sick day") { TrainingModes(recovery: stores.recovery) } }
            }
        }
        .navigationTitle("How do you feel?").navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !isReady else { return }
            isReady = true
            let entries = stores.journal.entries(on: day)
            soreness = entries.first { $0.tag == .soreness }.map { $0.level ?? 3 }
            region = entries.first { $0.tag == .soreness }?.region
            stress = entries.first { $0.tag == .stress }.map { $0.level ?? 3 }
        }
    }

    private func scale(_ title: String, _ words: [String], _ value: Binding<Int?>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent(title, value: value.wrappedValue.map { words[$0 - 1] } ?? "Not answered")
            HStack(spacing: 6) {
                ForEach(1...5, id: \.self) { level in
                    Button {
                        value.wrappedValue = value.wrappedValue == level ? nil : level
                        HapticPlayer.shared.play(.tick)
                    } label: {
                        Text("\(level)").font(.headline.monospacedDigit()).frame(maxWidth: .infinity, minHeight: 44)
                            .foregroundStyle(value.wrappedValue == level ? AtlasDesign.Ink.onPrimary : AtlasDesign.Ink.primary)
                            .background(value.wrappedValue == level ? AtlasDesign.Ink.primary : AtlasDesign.Paper.white(0.5), in: Capsule())
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel("\(title), \(words[level - 1])")
                    .accessibilityAddTraits(value.wrappedValue == level ? .isSelected : [])
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func save() {
        func put(_ tag: JournalTag, _ level: Int?) {
            guard let level else { return }
            var entry = stores.journal.entries(on: day).first { $0.tag == tag } ?? JournalEntry(day: day, tag: tag)
            entry.level = level
            if tag == .soreness { entry.region = level > 1 ? region : nil }
            stores.journal.set(entry, finishing: false)
        }
        put(.soreness, soreness)
        put(.stress, stress)
        HapticPlayer.shared.play(.confirm)
        dismiss()
    }
}

// MARK: - Food target

/// The two numbers that fill the energy and the protein corner.
struct FoodTargetForm: View {
    let stores: AthleteStores
    @State private var kcal = ""
    @State private var protein = ""
    @Environment(\.dismiss) private var dismiss

    private var calories: Int? { TypedNumber.value(kcal).flatMap { (800...8_000).contains($0) ? Int($0) : nil } }
    private var grams: Int? { TypedNumber.value(protein).flatMap { (20...500).contains($0) ? Int($0) : nil } }
    private var weightGoal: GoalPlan? { stores.goals.plans.first { if case .weight = $0.kind { true } else { false } } }

    var body: some View {
        AtlasForm {
            Section {
                LabeledContent("Energy, kcal a day") { TextField("2350", text: $kcal).keyboardType(.numberPad).multilineTextAlignment(.trailing).accessibilityIdentifier("target.kcal") }
                LabeledContent("Protein, g a day") { TextField("150", text: $protein).keyboardType(.numberPad).multilineTextAlignment(.trailing).accessibilityIdentifier("target.protein") }
            } footer: {
                Text("The new target counts from today. Earlier days keep the one they had.")
            }
            if let energy = stores.fuel.expenditure.value {
                Section("What your logs show") { Text("You use about \(Words.whole(energy.kcal)) kcal a day. Atlas estimates this from your weight and your meals.") }
            }
            if let weightGoal {
                Section { Text("Your goal “\(GoalWords.name(weightGoal, stores))” also moves this target once a week.") }
            }
            if !kcal.isEmpty && calories == nil || !protein.isEmpty && grams == nil {
                Section { Text("Enter 800 to 8,000 kcal and 20 to 500 g of protein.") }
            }
            FormAction("Save the target", isReady: calories != nil && grams != nil) {
                guard let calories, let grams else { return }
                stores.fuel.setTarget(kcal: calories, proteinG: grams)
                HapticPlayer.shared.play(.confirm)
                dismiss()
            }
        }
        .navigationTitle("Food target").navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard kcal.isEmpty, protein.isEmpty, let goal = stores.fuel.goal else { return }
            (kcal, protein) = ("\(goal.kcal)", "\(goal.proteinG)")
        }
    }
}

// MARK: - A finished workout

/// A workout that already happened. Sets and climbs can be added afterwards on its own page.
struct FinishedForm: View {
    let stores: AthleteStores
    let day: Date
    @State private var id = UUID()
    @State private var sport = Discipline.lifting
    @State private var title = ""
    @State private var end = Date.now
    @State private var minutes = ""
    @State private var distance = ""
    @State private var sets: [Entry] = []
    @State private var picking = false
    @State private var failed = false
    @State private var isReady = false
    @Environment(\.dismiss) private var dismiss

    private struct Entry: Identifiable {
        let id = UUID()
        let exercise: Exercise
        var weight = ""
        var reps = ""
        var count = 3
    }

    private var miles: Bool { UserPreferences.shared.distanceUnit == "mi" }
    private var hasDistance: Bool { [.running, .swimming, .cycling].contains(sport) }
    private var seconds: Int? { TypedNumber.value(minutes).flatMap { $0 >= 1 && $0 <= 1_440 ? Int($0 * 60) : nil } }
    private var meters: Double? {
        guard hasDistance, let value = TypedNumber.value(distance), value > 0 else { return nil }
        return sport == .swimming ? value : (miles ? Units.km(miles: value) : value) * 1_000
    }
    private var isTooFast: Bool { seconds.flatMap { seconds in meters.map { sport.isTooFast($0, in: seconds) } } ?? false }
    private var sports: [Discipline] {
        let mine = stores.today.sports.filter { $0 != .triathlon }
        return mine + [.lifting, .running, .cycling, .swimming, .bouldering, .ropeClimbing].filter { !mine.contains($0) }
    }

    var body: some View {
        AtlasForm {
            Section {
                Picker("Sport", selection: $sport) { ForEach(sports, id: \.self) { Text($0.displayTitle).tag($0) } }
                TextField("Name, if you like", text: $title)
                DatePicker("Finished", selection: $end, in: ...Date.now)
                LabeledContent("Minutes") { TextField("60", text: $minutes).keyboardType(.decimalPad).multilineTextAlignment(.trailing).accessibilityIdentifier("finished.minutes") }
                if hasDistance {
                    LabeledContent(sport == .swimming ? "Distance in m" : miles ? "Distance in miles" : "Distance in km") {
                        TextField("0", text: $distance).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    }
                    if isTooFast { Text("Nobody is that fast. Check the minutes and the distance.").font(.footnote) }
                }
            }
            if sport == .lifting {
                Section("Sets") {
                    ForEach($sets) { $entry in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(entry.exercise.name).font(.headline)
                            HStack {
                                TextField("Weight", text: $entry.weight).keyboardType(.decimalPad).accessibilityLabel("Weight in \(stores.strength.unit.rawValue)")
                                Text(stores.strength.unit.rawValue).foregroundStyle(AtlasDesign.Ink.secondary)
                                TextField("Reps", text: $entry.reps).keyboardType(.numberPad)
                                Text("reps").foregroundStyle(AtlasDesign.Ink.secondary)
                            }
                            Stepper("\(entry.count) \(entry.count == 1 ? "set" : "sets")", value: $entry.count, in: 1...20)
                        }
                    }
                    .onDelete { sets.remove(atOffsets: $0) }
                    Button("Add an exercise") { picking = true }
                }
            }
            if failed { Section { Text("Couldn’t save the workout. Your entry is still here.") } }
            FormAction(failed ? "Try again" : "Save the workout", isReady: seconds != nil && !isTooFast, id: "finished.save") { save() }
        }
        .navigationTitle("Finished workout").navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $picking) { ExercisePicker(userId: stores.account) { sets.append(Entry(exercise: $0)) } }
        .onAppear {
            guard !isReady else { return }
            isReady = true
            sport = sports.first ?? .lifting
            end = min(Date.now.moved(to: day), .now)
        }
    }

    private func save() {
        guard let seconds else { return }
        var session = FinishedSession(id: id, discipline: sport, title: title.trimmed.isEmpty ? sport.displayTitle : title.trimmed, start: end.addingTimeInterval(-Double(seconds)), end: end, seconds: seconds)
        session.meters = meters
        session.sets = sport != .lifting ? [] : sets.flatMap { entry -> [FinishedSession.LoggedSet] in
            guard let reps = Int(entry.reps), reps > 0 else { return [] }
            let weight = TypedNumber.value(entry.weight)
            return (0..<entry.count).map { _ in
                .init(set: StrengthSet(workout: id, exercise: entry.exercise.id, date: end, kg: stores.strength.unit.kg(weight ?? 0), reps: reps, load: weight == nil ? .bodyweight : .external))
            }
        }
        do {
            try stores.history.save(session)
            HapticPlayer.shared.play(.confirm)
            dismiss()
        } catch { failed = true }
    }
}
