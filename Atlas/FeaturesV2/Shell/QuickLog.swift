import SwiftUI

extension IntakeEntry.Kind {
    var quantityUnit: String {
        switch self {
        case .water: "ml"
        case .supplement: "servings"
        default: "mg"
        }
    }
    var symbol: String {
        switch self {
        case .water: "drop"
        case .caffeine: "cup.and.saucer"
        case .electrolytes: "waterbottle"
        case .supplement: "pills"
        }
    }
}

struct IntakeForm: View {
    let stores: AthleteStores
    let kind: IntakeEntry.Kind?
    /// The day the form starts on. Today without one.
    var day: Date?
    var now = Date.now
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""
    @State private var name = ""
    @State private var date = Date()
    @State private var saved = false

    private var unit: MassUnit { MassUnit(rawValue: UserPreferences.shared.weightUnit) ?? .kg }
    private var amount: Double? {
        guard let value = TypedNumber.value(input), value.isFinite, value > 0 else { return nil }
        switch kind {
        case .water: return value <= 10_000 ? value : nil
        case .caffeine: return value <= 1_000 ? value : nil
        case .electrolytes: return value <= 20_000 ? value : nil
        case .supplement: return name.trimmed.isEmpty ? nil : value
        case nil:
            let kg = unit.kg(value)
            return kg > 20 && kg < 400 ? kg : nil
        }
    }

    var body: some View {
        AtlasPage {
            if let kind { DrinkHistory(stores: stores, kind: kind, now: now, input: $input, name: $name) }
            AtlasPanel {
                VStack(alignment: .leading, spacing: AtlasDesign.Space.related) {
                    if kind == .supplement { LabeledContent("Supplement") { TextField("Name", text: $name).multilineTextAlignment(.trailing) }.frame(minHeight: 44) }
                    LabeledContent("Amount") {
                        HStack(spacing: 6) {
                            TextField("0", text: $input).keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit().accessibilityLabel("Amount in \(kind?.quantityUnit ?? unit.rawValue)")
                            Text(kind?.quantityUnit ?? unit.rawValue).foregroundStyle(AtlasDesign.Ink.secondary)
                        }
                    }
                    .frame(minHeight: 44)
                    MomentPicker(title: "When", date: $date, latest: .now, showsTime: kind != nil).frame(minHeight: 44)
                    if !input.isEmpty && amount == nil {
                        Label(kind == .supplement && name.trimmed.isEmpty ? "Enter a supplement name." : "Check the amount and unit.", systemImage: "exclamationmark.triangle").font(.footnote)
                    }
                    Button("Save entry", action: save).buttonStyle(AtlasActionStyle(emphasis: .primary)).disabled(amount == nil || saved)
                }
            }
            if let kind { DrinkEntries(stores: stores, kind: kind) }
        }
        .onAppear { if let day, !Calendar.current.isDate(day, inSameDayAs: date) { date = min(date.moved(to: day), .now) } }
        .navigationTitle("Log \(kind?.rawValue ?? "weight")").navigationBarTitleDisplayMode(.inline)
    }

    private func save() {
        guard let amount, !saved, stores.sharing.scope.canEdit else { return }
        saved = true
        if let kind { stores.fuel.log(kind, amount: amount, name: name.trimmed.isEmpty ? nil : name.trimmed, at: date) } else { stores.fuel.logWeight(kg: amount, on: date) }
        HapticPlayer.shared.play(.confirm)
        dismiss()
    }
}

/// One line for anything, and every form under it.
struct QuickLog: View {
    let stores: AthleteStores
    let follow: (QuickDestination) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var saved = false
    private var unit: MassUnit { MassUnit(rawValue: UserPreferences.shared.weightUnit) ?? .kg }
    private var draft: LogDraft? {
        stores.today.read(text, unit: unit, usesMiles: UserPreferences.shared.distanceUnit == "mi")
    }

    var body: some View {
        let actions = stores.today.quickActions().filter { $0.url != nil && $0 != .hangTimer }
        AtlasPage {
            AtlasPanel {
                VStack(alignment: .leading, spacing: AtlasDesign.Space.related) {
                    TextField("Bench 3 x 8 at 60 kg", text: $text, axis: .vertical).font(.title3).lineLimit(1...4).frame(minHeight: 44).accessibilityLabel("Type or dictate an entry").accessibilityIdentifier("quick.text")
                    if !text.trimmed.isEmpty {
                        if let draft { review(draft) } else {
                            Text("Couldn’t read this entry. Choose a form below or use it as a meal description.").font(.subheadline)
                            Button("Review as a meal") { follow(.meal(text)) }.buttonStyle(AtlasActionStyle(emphasis: .secondary))
                        }
                    }
                }
            }
            if !actions.isEmpty {
                AtlasSection("Suggested now") {
                    ChipFlow {
                        ForEach(actions, id: \.self) { action in
                            if let url = action.url {
                                Button(action.actionTitle) {
                                    HapticPlayer.shared.play(.tick)
                                    follow(.url(url))
                                }
                            }
                        }
                    }
                    .buttonStyle(ChipStyle())
                }
            }
            AtlasSection("Everything you can log") {
                VStack(spacing: 0) {
                    Button { follow(.workout) } label: { AtlasRow("Workout", opens: true) { PartBadge(role: .training, symbol: "dumbbell") } }
                    Button { follow(.meal("")) } label: { AtlasRow("Meal", opens: true) { PartBadge(role: .energy, symbol: "fork.knife") } }
                    Button { follow(.camera) } label: { AtlasRow("Meal from a photo", opens: true) { PartBadge(role: .energy, symbol: "camera") } }
                    ForEach(IntakeEntry.Kind.allCases, id: \.self) { kind in
                        NavigationLink { IntakeForm(stores: stores, kind: kind) } label: { AtlasRow(kind.rawValue.capitalizedFirst, opens: true) { PartBadge(role: .energy, symbol: kind.symbol) } }
                    }
                    NavigationLink { IntakeForm(stores: stores, kind: nil) } label: { AtlasRow("Weight", opens: true) { PartBadge(role: .goalStep, symbol: "scalemass") } }
                    NavigationLink { DayJournal(stores: stores) } label: { AtlasRow("Journal", opens: true) { PartBadge(role: .sleep, symbol: "book.closed") } }
                }
                .buttonStyle(PressStyle())
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Quick log").navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func review(_ draft: LogDraft) -> some View {
        switch draft {
        case .meal(let description):
            Button("Review meal description") { follow(.meal(description)) }.buttonStyle(AtlasActionStyle(emphasis: .primary))
        case .weight(let kg):
            Button("Save weight of \(unit.from(kg: kg).formatted(.number.precision(.fractionLength(0...2)))) \(unit.rawValue)") {
                save { stores.fuel.logWeight(kg: kg) }
            }
            .buttonStyle(AtlasActionStyle(emphasis: .primary))
        case .intake(let kind, let value, let name):
            let suffix = name == "creatine" ? "mg" : kind.quantityUnit
            Button("Save \(value.formatted()) \(suffix) of \(name ?? kind.rawValue)") {
                save { stores.fuel.log(kind, amount: value, name: name) }
            }
            .buttonStyle(AtlasActionStyle(emphasis: .primary)).disabled(value <= 0)
        case .set, .run, .swim, .climbs:
            NavigationLink {
                QuickSession(stores: stores, draft: draft) { dismiss() }
            } label: {
                Text("Review \(draft.trainingLabel)")
            }
            .buttonStyle(AtlasActionStyle(emphasis: .primary))
        }
    }

    private func save(_ action: () -> Void) {
        guard !saved, stores.sharing.scope.canEdit else { return }
        saved = true
        action()
        HapticPlayer.shared.play(.confirm)
        dismiss()
    }
}

private extension LogDraft {
    var trainingLabel: String {
        switch self {
        case .run(let meters, _): "run of \(meters.formatted()) m"
        case .swim(let meters, _): "swim of \(meters.formatted()) m"
        case .climbs(let grade, _, let n, let outcome): "\(n) × \(grade) (\(outcome.rawValue))"
        case .set(let phrase):
            "\(phrase.sets) × \(phrase.reps) reps, " + (phrase.weight.map { "\($0.formatted()) \(phrase.unit.rawValue)" } ?? "body weight")
        default: ""
        }
    }
}

private struct QuickSession: View {
    let stores: AthleteStores
    let draft: LogDraft
    let done: () -> Void
    @State private var id = UUID()
    @State private var end = Date()
    @State private var minutes = ""
    @State private var exercise: Exercise?
    @State private var picking = false
    @State private var failed = false
    @State private var saved = false

    private var parsedSeconds: Double? {
        switch draft {
        case .run(_, let seconds), .swim(_, let seconds): seconds
        default: nil
        }
    }

    private var seconds: Int? {
        guard let duration = parsedSeconds ?? TypedNumber.value(minutes).map({ $0 * 60 }),
              duration.isFinite, duration >= 1, duration <= 86400 else { return nil }
        return Int(duration.rounded())
    }

    var body: some View {
        AtlasForm {
            Section {
                Text(draft.trainingLabel.capitalizedFirst).font(.title3)
                if case .set(let phrase) = draft {
                    Button { picking = true } label: { LabeledContent("Exercise", value: exercise?.name ?? "Choose") }
                    if let rir = phrase.rir { Text("\(rir.formatted()) reps in reserve") }
                }
                if let time = parsedSeconds { LabeledContent("Duration", value: Duration.seconds(time).formatted(.time(pattern: .hourMinuteSecond))) } else {
                    SettingField(title: "Duration", hint: "45", text: $minutes, unit: "minutes")
                }
                DatePicker("Finished", selection: $end, in: ...Date.now)
            } footer: { if case .swim = draft { Text("The distance will appear in the workout title. Lengths and splits need a swim log.") } }
            Section {
                if failed { Label("Couldn’t save the workout. Your entry is still here.", systemImage: "exclamationmark.triangle").font(.footnote) }
                Button(failed ? "Try again" : "Save workout") {
                    guard !saved, let entry = session, stores.sharing.scope.canEdit else { return }
                    do {
                        try stores.history.save(entry)
                        saved = true
                        HapticPlayer.shared.play(.confirm)
                        done()
                    } catch { failed = true }
                }
                .buttonStyle(AtlasActionStyle(emphasis: .primary)).disabled(seconds == nil || saved || requiresExercise)
            }
            .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
        }
        .sheet(isPresented: $picking) { ExercisePicker(userId: stores.account) { exercise = $0 } }
        .navigationTitle("Review workout").navigationBarTitleDisplayMode(.inline)
    }

    private var requiresExercise: Bool {
        if case .set = draft { return exercise == nil }
        return false
    }

    private var session: FinishedSession? {
        guard let seconds else { return nil }
        let start = end.addingTimeInterval(-Double(seconds))
        func entry(_ sport: Discipline, _ title: String) -> FinishedSession {
            FinishedSession(id: id, discipline: sport, title: title, start: start, end: end, seconds: seconds)
        }
        switch draft {
        case .run(let meters, _), .swim(let meters, _):
            guard meters >= 1 else { return nil }
            let run: Bool = if case .run = draft { true } else { false }
            var result = entry(run ? .running : .swimming, run ? "Run" : "Swim \(meters.formatted()) m")
            result.meters = meters
            return result
        case .climbs(let grade, let scale, let count, let outcome):
            guard count > 0 else { return nil }
            var result = entry(scale.isBouldering ? .bouldering : .ropeClimbing, "Climbing")
            result.climbs = (0..<count).map { _ in
                ClimbEntry(id: UUID(), session: id, date: end, scale: scale, grade: grade,
                           outcome: outcome, attempts: 1)
            }
            return result
        case .set(let phrase):
            guard let exercise, phrase.sets > 0 else { return nil }
            var result = entry(.lifting, exercise.name)
            result.sets = (0..<phrase.sets).map { _ in
                .init(set: StrengthSet(workout: id, exercise: exercise.id, date: end,
                                       kg: phrase.unit.kg(phrase.weight ?? 0), reps: phrase.reps, rir: phrase.rir,
                                       load: phrase.weight == nil ? .bodyweight : .external))
            }
            return result
        default: return nil
        }
    }
}
