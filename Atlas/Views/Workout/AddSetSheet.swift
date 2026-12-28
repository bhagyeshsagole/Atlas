import SwiftUI

/// Logs one set. The last weight is there already, so most sets take one tap.
struct AddSetSheet: View {
    @Bindable var loggedEx: LoggedExercise
    let userId: UUID
    let logger: WorkoutLoggerService

    @Environment(\.dismiss) private var dismiss
    @Environment(UserPreferences.self) private var prefs

    enum InputMode: String, CaseIterable { case weight = "Weight", plates = "Plates" }

    @State private var applyingRack = false
    @State private var rackOpen = false
    @State private var mode = InputMode.weight
    @State private var weightText = ""
    @State private var selectedReps = 8
    @State private var isWarmup = false
    @State private var isEachHand = false
    @FocusState private var weightFocused: Bool
    @State private var equipmentWeight = 45.0
    @State private var plateCounts: [Double: Int] = [:]
    @ScaledMetric(relativeTo: .largeTitle) private var large = 52.0

    /// In pounds, as Atlas stores them.
    private let plateOptions: [Double] = [45, 35, 25, 15, 10, 5, 2.5]
    private var plateTotal: Double { equipmentWeight + plateCounts.reduce(0) { $0 + $1.key * 2 * Double($1.value) } }
    private var isMetric: Bool { prefs.weightUnit == "kg" }
    private var unit: String { isMetric ? "kg" : "lb" }
    private var stores: AthleteStores? { logger.workoutType == "lift" ? AthleteSession.shared.stores.flatMap { $0.account == userId ? $0 : nil } : nil }
    private var isInvalid: Bool { mode == .weight && !weightText.trimmed.isEmpty && (TypedNumber.value(weightText) ?? -1) < 0 }

    private func shown(_ pounds: Double) -> Double { isMetric ? WeightConversion.kg(fromLb: pounds) : pounds }
    private func pounds(_ shown: Double) -> Double { isMetric ? WeightConversion.lb(fromKg: shown) : shown }
    private func text(_ value: Double) -> String { value.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(value))" : String(format: "%.1f", value) }

    var body: some View {
        NavigationStack {
            AtlasPage(spacing: 24) {
                Picker("How to enter the weight", selection: $mode) { ForEach(InputMode.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                if mode == .weight { weight } else { plates }
                amount("Reps", value: Text("\(selectedReps)"), less: "One rep less", more: "One rep more") { selectedReps = max(1, selectedReps - 1) } plus: { selectedReps = min(100, selectedReps + 1) }
                VStack(spacing: 8) {
                    Toggle("Warm-up set", isOn: $isWarmup)
                    Toggle(isOn: $isEachHand) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Each hand")
                            Text("The weight of one dumbbell").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
                        }
                    }
                    if let stores {
                        Button {
                            weightFocused = false
                            rackOpen = true
                        } label: { AtlasRow("Plates and warm-up", detail: stores.strength.gym.name, opens: true) }.buttonStyle(PressStyle())
                    }
                }
                .tint(AtlasDesign.Ink.training)
            }
            .safeAreaBar(edge: .bottom) {
                Button("Log set", action: save).buttonStyle(AtlasActionStyle(emphasis: .primary)).disabled(isInvalid).padding(.horizontal, 20).padding(.vertical, 8)
            }
            .navigationTitle("Set \(loggedEx.sets.filter(\.hasData).count + 1)").pageSubtitle(loggedEx.exercise.name).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .sheet(isPresented: $rackOpen) { rack }
        }
        .tint(AtlasDesign.Ink.primary)
        .presentationBackground { AtlasRoom(isCalm: true) }
        .task { await prefill() }
        .onChange(of: mode) { _, new in
            guard new == .weight else { return }
            if !applyingRack && plateTotal > 0 { weightText = text(shown(plateTotal)) }
            applyingRack = false
        }
        .onChange(of: plateTotal) { _, total in if mode == .plates { weightText = text(shown(total)) } }
    }

    // MARK: - Fields

    private var weight: some View {
        let step = isMetric ? 2.5 : 5
        return amount("Weight in \(unit)", value: TextField("0", text: $weightText).keyboardType(.decimalPad).focused($weightFocused).accessibilityLabel("Weight in \(unit)"),
                      less: "\(text(step)) \(unit) less", more: "\(text(step)) \(unit) more") {
            weightText = text(max(0, (TypedNumber.value(weightText) ?? 0) - step))
        } plus: { weightText = text((TypedNumber.value(weightText) ?? 0) + step) }
    }

    private func amount(_ title: String, value: some View, less: String, more: String, minus: @escaping () -> Void, plus: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
            HStack(spacing: 12) {
                value.font(.system(size: large, weight: .light)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6).frame(maxWidth: .infinity, alignment: .leading).contentTransition(.numericText())
                round("minus", less, minus)
                round("plus", more, plus)
            }
        }
    }

    private func round(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button {
            action()
            HapticPlayer.shared.play(.tick)
        } label: { Image(systemName: symbol).font(.title3.weight(.medium)).frame(width: 56, height: 56).background(AtlasDesign.Paper.white(0.55), in: Circle()).contentShape(Circle()) }
            .buttonStyle(PressStyle()).buttonRepeatBehavior(.enabled).accessibilityLabel(label)
    }

    private var plates: some View {
        VStack(alignment: .leading, spacing: 12) {
            Figure(value: text(shown(plateTotal)), note: "\(unit) with the bar")
            VStack(spacing: 0) {
                HStack {
                    Text("Bar")
                    Spacer()
                    TextField(isMetric ? "20" : "45", value: Binding(get: { shown(equipmentWeight) }, set: { equipmentWeight = pounds($0) }), format: .number.precision(.fractionLength(0...1)))
                        .keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit().frame(maxWidth: 100).accessibilityLabel("Weight of the bar in \(unit)")
                    Text(unit).foregroundStyle(AtlasDesign.Ink.secondary)
                }
                .frame(minHeight: 48)
                ForEach(plateOptions, id: \.self) { plate in
                    let count = plateCounts[plate] ?? 0, name = "\(text(shown(plate))) \(unit)"
                    Divider()
                    Stepper(value: Binding(get: { count }, set: { plateCounts[plate] = $0 }), in: 0...12) {
                        HStack {
                            Text(name).monospacedDigit()
                            Spacer()
                            Text(count == 0 ? "None" : "\(count) each side").font(.subheadline.monospacedDigit()).foregroundStyle(AtlasDesign.Ink.secondary)
                        }
                    }
                    .frame(minHeight: 48).accessibilityLabel("\(name) plates").accessibilityValue("\(count) each side")
                }
            }
        }
    }

    @ViewBuilder private var rack: some View {
        if let stores {
            NavigationStack {
                RackCalculator(store: stores.strength, kg: TypedNumber.value(weightText).map { stores.strength.unit.kg($0) }, previous: loggedEx.sets.last?.weightLb.map { MassUnit.lb.kg($0) }) { kg in
                    applyingRack = mode == .plates
                    mode = .weight
                    weightText = stores.strength.unit.from(kg: kg).formatted(.number.grouping(.never).precision(.fractionLength(0...3)))
                }
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { rackOpen = false } } }
            }
            .tint(AtlasDesign.Ink.primary)
        }
    }

    // MARK: - Values

    private func prefill() async {
        let logged = loggedEx.sets.filter(\.hasData), before = logger.history[loggedEx.exercise.id]?.first?.sets ?? []
        if let reps = logged.last?.reps ?? before.first(where: { $0.reps != nil })?.reps { selectedReps = min(max(reps, 1), 100) }
        if let last = logged.last, let pounds = last.weightLb {
            weightText = text(shown(pounds))
            isEachHand = last.isEachHand
        } else if let last = await logger.fetchLastSessionWeight(for: loggedEx.exercise.id, userId: userId) {
            guard weightText.isEmpty, !rackOpen else { return }
            weightText = text(shown(last.weightLb))
            isEachHand = last.isEachHand
        }
        weightFocused = weightText.isEmpty
    }

    private func save() {
        let typed = weightText.trimmed
        let value = mode == .plates ? text(plateTotal) : TypedNumber.value(typed).map { text(pounds($0)) } ?? typed
        loggedEx.sets.append(LoggedSet(id: UUID(), weightText: value, repsText: String(selectedReps), isWarmup: isWarmup, isEachHand: isEachHand))
        logger.saveSnapshot()
        if let seconds = AthleteSession.shared.stores.flatMap({ $0.account == userId ? $0 : nil })?.strength.plan(for: loggedEx.exercise.id).goal?.restSeconds { logger.startRest(seconds: seconds) }
        HapticPlayer.shared.play(.confirm)
        dismiss()
    }
}
