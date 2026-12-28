import SwiftUI

/// UI draft for the fields that the basic logger doesn't display.
struct SetDetails: Codable, Equatable {
    var kind = SetKind.normal
    var load = LoadKind.external
    var side = StrengthSet.Side.both
    var rir: Double?
    var seconds: Int?
    var group: UUID?
    var tempo: Tempo?

    var cadence: String { tempo.map { "\($0.lower)-\($0.bottom)-\($0.lift)-\($0.top)" } ?? "" }

    var summary: String {
        var parts: [String] = []
        if kind != .normal && kind != .warmup { parts.append(kind.rawValue.athleteTitle) }
        if let seconds { parts.append("\(seconds) s") }
        if load != .external { parts.append(load.rawValue.athleteTitle) }
        if side != .both { parts.append(side.rawValue.athleteTitle) }
        if let rir { parts.append("\(rir.formatted()) RIR") }
        if tempo != nil { parts.append(cadence) }
        if group != nil { parts.append("Superset") }
        return parts.joined(separator: ", ")
    }

    // Reuse the completed workout and set identities. Never resave the parent,
    // which might be an attached Health workout or have notes and a subtype.
    func row(for set: LoggedSet, workout: UUID, exercise: UUID, number: Int) -> Tables.SetWrite {
        Tables.SetWrite(id: set.id, workoutId: workout, exerciseId: exercise, setNumber: number,
                        weightKg: load == .bodyweight ? 0 : set.weightLb.map { WeightConversion.kg(fromLb: $0) },
                        weightLb: load == .bodyweight ? 0 : set.weightLb,
                        reps: set.reps, isWarmup: set.isWarmup, isEachHand: set.isEachHand,
                        setKind: kind.rawValue, rir: rir, seconds: seconds, loadKind: load.rawValue,
                        side: side.rawValue, setGroup: group, tempo: tempo == nil ? nil : cadence)
    }
}

struct SetEditor: View {
    let stores: AthleteStores
    let logger: WorkoutLoggerService
    let exercise: LoggedExercise
    let existing: UUID?
    @Binding var details: [UUID: SetDetails]
    @State private var draft: SetDetails
    @State private var weight: String
    @State private var reps: String
    @State private var times = 1
    @State private var reserve: String
    @State private var duration: String
    @State private var tempo: String
    @State private var each: Bool
    @State private var phrase = ""
    @State private var issue: String?
    @State private var usingRPE = false
    @State private var asking = false
    @State private var holding = false
    @StateObject private var speech = MealSpeechTranscriber()
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dismiss) private var dismiss

    init(stores: AthleteStores, logger: WorkoutLoggerService, exercise: LoggedExercise,
         details: Binding<[UUID: SetDetails]>, set: LoggedSet? = nil, target: Progression? = nil) {
        self.stores = stores
        self.logger = logger
        self.exercise = exercise
        self._details = details
        existing = set?.id
        let plan = stores.strength.plan(for: exercise.exercise.id)
        let info = set.flatMap { details.wrappedValue[$0.id] } ??
            SetDetails(kind: set?.isWarmup == true ? .warmup : .normal, tempo: plan.goal?.tempo)
        _draft = State(initialValue: info)
        let kg = set?.weightLb.map { MassUnit.lb.kg($0) } ?? target?.kg
        _weight = State(initialValue: kg.map { Self.number(stores.strength.unit.from(kg: $0)) } ?? "")
        _reps = State(initialValue: set?.repsText ?? target.map { String($0.reps.lowerBound) } ?? "")
        _each = State(initialValue: set?.isEachHand ?? false)
        _tempo = State(initialValue: info.cadence)
        _reserve = State(initialValue: info.rir.map(Self.number) ?? "")
        _duration = State(initialValue: info.seconds.map(String.init) ?? "")
    }

    nonisolated private static func number(_ n: Double) -> String {
        n.formatted(.number.grouping(.never).precision(.fractionLength(0...2)))
    }
    private var strength: StrengthStore { stores.strength }
    private var input: Double? { TypedNumber.value(weight) }
    private var valid: Bool {
        (draft.load == .bodyweight || input.map { (0...2000).contains($0) } == true) &&
        (Int(reps).map { (1...1000).contains($0) } == true || draft.kind == .timed && reps.isEmpty) &&
        (reserve.isEmpty || effort != nil) &&
        (tempo.isEmpty || Tempo(tempo) != nil) &&
        (draft.kind != .timed || Int(duration).map { (1...7200).contains($0) } == true)
    }
    private var effort: Double? {
        guard let value = TypedNumber.value(reserve), (0...10).contains(value) else { return nil }
        return usingRPE ? StrengthSet.rir(rpe: value) : value
    }

    var body: some View {
        AtlasForm {
            if existing == nil {
                Section {
                    TextField("Describe a set", text: $phrase, axis: .vertical)
                    HStack {
                        Button("Fill fields", action: parse).disabled(phrase.isEmpty || holding)
                        Spacer()
                        mic
                    }.buttonStyle(.borderless)
                    if let error = issue ?? speech.errorMessage { Text(error).foregroundStyle(AtlasDesign.Ink.secondary) }
                } footer: {
                    Text("Type or hold the microphone. Check the weight, reps and effort before logging. Atlas reads these on your device.")
                }
            }
            Section("Set") {
                Picker("Kind", selection: $draft.kind) {
                    ForEach(SetKind.allCases, id: \.self) { Text($0.rawValue.athleteTitle).tag($0) }
                }
                Picker("Load", selection: $draft.load) {
                    ForEach(LoadKind.allCases, id: \.self) { Text($0.rawValue.athleteTitle).tag($0) }
                }
                if draft.load != .bodyweight {
                    field("Weight (\(strength.unit.rawValue))", $weight)
                    NavigationLink("Load plates or warm up") {
                        RackCalculator(store: strength, kg: input.map { strength.unit.kg($0) },
                                       previous: exercise.sets.last?.weightLb.map { MassUnit.lb.kg($0) }) { kg in
                            weight = Self.number(strength.unit.from(kg: kg))
                        }
                    }
                }
                field("Reps", $reps, decimal: false)
                if draft.kind == .timed { field("Seconds", $duration, decimal: false) }
                if existing == nil { Stepper("Sets to log: \(times)", value: $times, in: 1...100) }
            }
            Section("Effort and technique") {
                Picker("Side", selection: $draft.side) {
                    Text("Both").tag(StrengthSet.Side.both)
                    Text("Left").tag(StrengthSet.Side.left)
                    Text("Right").tag(StrengthSet.Side.right)
                }
                if draft.side == .both && draft.load != .bodyweight { Toggle("Weight in each hand", isOn: $each) }
                Picker("Effort", selection: $usingRPE) {
                    Text("Reps in reserve").tag(false)
                    Text("RPE").tag(true)
                }.onChange(of: usingRPE) { _, _ in reserve = "" }
                field(usingRPE ? "RPE from 1 to 10" : "Reps left, 0 to 10", $reserve)
                TextField("Tempo in seconds", text: $tempo)
                Text("Lower, pause, lift, pause. Separate the four times with spaces.").font(.footnote)
                Picker("Group", selection: $draft.group) {
                    Text("Separate set").tag(nil as UUID?)
                    ForEach(groups, id: \.self) { id in
                        Text("Superset \((groups.firstIndex(of: id) ?? 0) + 1)").tag(Optional(id))
                    }
                }
                Button("Start a superset") { draft.group = UUID() }
            }
            Section {
                if !valid { Text("Check the weight, reps and any extra fields you filled in. Choose bodyweight for an unweighted set.").font(.footnote) }
                Button(existing != nil ? "Save changes" : times == 1 ? "Log set" : "Log \(times) sets", action: save).buttonStyle(AtlasActionStyle(emphasis: .primary)).disabled(!valid || holding)
            }
            .listRowBackground(Color.clear).listRowInsets(EdgeInsets()).listRowSeparator(.hidden)
        }
        .tint(AtlasDesign.Ink.primary)
        .navigationTitle(exercise.exercise.name).navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        .onChange(of: speech.transcript) { _, words in if !words.isEmpty { phrase = words } }
        .onChange(of: draft.kind) { _, _ in HapticPlayer.shared.play(.tick) }
        .onDisappear { stop() }
        .alert("Dictate sets on this device?", isPresented: $asking) {
            Button("Allow dictation") {
                Task {
                    if !(await MealPermissionManager.shared.request(.voiceDictation)) {
                        issue = "Allow microphone and speech recognition in Settings to dictate sets."
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Atlas uses the microphone and speech recognition to fill the set fields. You can type instead.") }
    }

    private var groups: [UUID] {
        let active = logger.exercises.flatMap(\.sets).compactMap { details[$0.id]?.group }
        return Set(active + [draft.group].compactMap { $0 }).sorted { $0.uuidString < $1.uuidString }
    }

    private func field(_ title: String, _ text: Binding<String>, decimal: Bool = true) -> some View {
        LabeledContent(title) {
            TextField(title, text: text).labelsHidden().multilineTextAlignment(.trailing)
                .keyboardType(decimal ? .decimalPad : .numberPad).frame(minWidth: 72)
        }
    }

    private var mic: some View {
        Image(systemName: holding ? "stop.circle.fill" : "mic.fill")
            .frame(minWidth: 48, minHeight: 48).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { _ in if !holding { start() } }.onEnded { _ in stop() })
            .accessibilityLabel(holding ? "Stop dictation" : "Dictate a set")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { if holding { stop() } else { start() } }
    }
    private func start() {
        issue = nil
        guard MealPermissionManager.shared.status(for: .voiceDictation) == .authorized else { asking = true; return }
        holding = true
        speech.startOnDevice()
    }
    private func stop() {
        if holding { speech.cancelRecording(); holding = false }
    }
    private func parse() {
        guard let parsed = strength.read(phrase) else {
            issue = "Couldn’t read this set. Include reps and weight or say bodyweight."
            return
        }
        issue = nil
        withAnimation(reduced ? nil : .easeOut(duration: 0.2)) {
            draft.load = parsed.weight == nil ? .bodyweight : .external
            weight = parsed.weight.map { Self.number(strength.unit.from(kg: parsed.unit.kg($0))) } ?? ""
            reps = String(parsed.reps)
            times = parsed.sets
            reserve = parsed.rir.map { Self.number(usingRPE ? 10 - $0 : $0) } ?? ""
        }
        HapticPlayer.shared.play(.confirm)
    }

    private func save() {
        guard valid else { return }
        draft.rir = effort
        draft.seconds = draft.kind == .timed ? Int(duration) : nil
        draft.tempo = Tempo(tempo)
        var pounds = draft.load == .bodyweight ? nil : input.map { MassUnit.lb.from(kg: strength.unit.kg($0)) }
        if let existing, draft.load != .bodyweight, let old = exercise.sets.first(where: { $0.id == existing })?.weightLb,
           weight == Self.number(strength.unit.from(kg: MassUnit.lb.kg(old))) { pounds = old }
        for _ in 0..<times {
            let set = LoggedSet(id: existing ?? UUID(), weightText: pounds.map { String($0) } ?? "",
                                repsText: reps.isEmpty && pounds == nil ? "0" : reps, isWarmup: draft.kind == .warmup,
                                isEachHand: each && draft.side == .both && draft.load != .bodyweight)
            if let existing {
                guard let index = exercise.sets.firstIndex(where: { $0.id == existing }) else { return }
                exercise.sets[index] = set
            } else { exercise.sets.append(set) }
            details[set.id] = draft
        }
        logger.saveSnapshot()
        if existing == nil, let seconds = strength.plan(for: exercise.exercise.id).goal?.restSeconds {
            logger.startRest(seconds: seconds)
        }
        HapticPlayer.shared.play(.confirm)
        dismiss()
    }
}
