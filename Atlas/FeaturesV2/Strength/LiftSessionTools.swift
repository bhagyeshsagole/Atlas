import SwiftUI

/// What to do in the next set. A tap fills it in for a check.
struct NextSetTarget: View {
    let stores: AthleteStores
    let logger: WorkoutLoggerService
    let exercise: LoggedExercise
    @Binding var details: [UUID: SetDetails]
    @State private var isOpen = false

    var body: some View {
        let strength = stores.strength
        if let target = strength.plan(for: exercise.exercise.id).next {
            Button {
                isOpen = true
                HapticPlayer.shared.play(.confirm)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Figure(value: target.target(strength), note: "next set", isSmall: true)
                    Text(target.guidance).font(.title3).fixedSize(horizontal: false, vertical: true)
                }
                .multilineTextAlignment(.leading)
            }
            .buttonStyle(PressStyle()).accessibilityHint("Fills in a new set for you to check")
            .sheet(isPresented: $isOpen) {
                NavigationStack { SetEditor(stores: stores, logger: logger, exercise: exercise, details: $details, target: target) }.presentationBackground { AtlasRoom(isCalm: true) }
            }
        }
    }
}

/// Everything else for a lift: dictation, another exercise, its progress and the gym.
struct LiftSessionTools: View {
    let stores: AthleteStores
    let logger: WorkoutLoggerService
    let exercise: LoggedExercise
    @Binding var details: [UUID: SetDetails]
    @State private var tool: Tool?
    @State private var swapping = false
    @State private var failed = false

    private enum Tool: Int, Identifiable {
        case gym, progress, editor, alternatives
        var id: Self { self }
    }

    private var strength: StrengthStore { stores.strength }
    private var id: UUID { exercise.exercise.id }
    private var replaceable: Bool { !exercise.sets.contains(where: \.hasData) && exercise.note.trimmed.isEmpty }
    private var options: [SwapCandidate] {
        strength.swaps(for: id).filter { choice in !logger.exercises.contains { $0.exercise.id == choice.id } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let note = strength.plan(for: id).setup { AtlasRow("Setup", detail: note) }
            Button { tool = .editor } label: { AtlasRow("Type or dictate sets", detail: "Effort, tempo, supersets and timed sets too", opens: true) }
            if replaceable && !options.isEmpty { Button { tool = .alternatives } label: { AtlasRow("Swap the exercise", detail: options.prefix(2).map(\.name).joined(separator: ", "), opens: true) } }
            Button { tool = .progress } label: { AtlasRow("Progress", detail: "Records, goal and every session", opens: true) }
            Button { tool = .gym } label: { AtlasRow("Gym", detail: missing ? "This exercise needs equipment that isn’t there" : nil, value: strength.gym.name, opens: true) }
            recent
        }
        .buttonStyle(PressStyle())
        .sheet(item: $tool) { item in
            NavigationStack {
                Group {
                    switch item {
                    case .gym: GymSettings(store: strength)
                    case .progress: LiftProgress(stores: stores, id: id)
                    case .editor: SetEditor(stores: stores, logger: logger, exercise: exercise, details: $details)
                    case .alternatives:
                        AtlasPage {
                            if failed { Text("Couldn’t switch exercises. Check your connection and choose it again.") }
                            VStack(spacing: 0) {
                                ForEach(options) { option in Button { Task { await swap(to: option) } } label: { AtlasRow(option.name) }.buttonStyle(PressStyle()) }
                            }
                        }
                        .navigationTitle("Swap the exercise").navigationBarTitleDisplayMode(.inline).disabled(swapping)
                    }
                }
                .toolbar { if item != .editor { ToolbarItem(placement: .cancellationAction) { Button("Close") { tool = nil } } } }
            }
            .tint(AtlasDesign.Ink.primary).presentationBackground { AtlasRoom(isCalm: true) }
        }
    }

    private var missing: Bool { stores.history.current.movements[id].map { !strength.gym.allows($0) } ?? false }

    @ViewBuilder private var recent: some View {
        let points = (stores.history.current.log.points[id] ?? []).sorted { $0.date > $1.date }.prefix(3)
        if points.count > 1 {
            DisclosureGroup("Your last \(points.count) sessions") {
                ForEach(points) { point in
                    let sets = stores.history.current.sets(of: point.id).filter { $0.exercise == id && $0.kind.isWorking }
                    AtlasRow(Words.day(point.date), detail: sets.map { "\(strength.displayMass($0.kg)) × \($0.reps)" }.joined(separator: ", "))
                }
            }
            .tint(AtlasDesign.Ink.primary).padding(.vertical, 12)
        }
    }

    private func swap(to option: SwapCandidate) async {
        guard !swapping else { return }
        swapping = true
        defer { swapping = false }
        let service = ExerciseService.shared
        if !service.exercises.contains(where: { $0.id == option.id }) {
            await service.loadExercises(userId: stores.account)
        }
        guard replaceable, let item = service.exercises.first(where: { $0.id == option.id }),
              let index = logger.exercises.firstIndex(where: { $0.id == exercise.id }) else { failed = true; return }
        let swapped = LoggedExercise(exercise: item, prefillSets: [])
        swapped.target = exercise.target
        logger.exercises[index] = swapped
        logger.saveSnapshot()
        HapticPlayer.shared.play(.confirm)
        tool = nil
    }
}

struct SessionCut: View {
    let items: [SessionCompressor.Item]
    var apply: (([SessionCompressor.Item]) -> Void)?
    @State private var minutes = 30.0
    @Environment(\.accessibilityReduceMotion) private var reduced

    static func item(_ exercise: Exercise, sets: Int, strength: StrengthStore) -> SessionCompressor.Item {
        let movement = Movement(name: exercise.name, muscle: exercise.muscle_group, category: exercise.category)
        return .init(id: exercise.id, name: exercise.name, isCompound: movement.pattern.isCompound,
                     sets: max(1, sets), rest: strength.plan(for: exercise.id).goal?.restSeconds ?? 90)
    }

    var body: some View {
        let result = SessionCompressor.fit(items, into: minutes)
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Figure(value: "\(Int(minutes))", note: "minutes you have")
                Slider(value: $minutes, in: 5...180, step: 5).tint(AtlasDesign.Ink.training).accessibilityLabel("Time you have").accessibilityValue("\(Int(minutes)) minutes")
                    .onChange(of: minutes) { _, _ in HapticPlayer.shared.play(.tick) }
            }
            if result.kept.isEmpty {
                Text("The first exercise alone takes longer. Try a few more minutes.")
            } else {
                Text(items == result.kept ? "Everything fits. It takes about \(Int(result.minutes.rounded(.up))) minutes." : "This takes about \(Int(result.minutes.rounded(.up))) minutes.")
                VStack(spacing: 0) { ForEach(result.kept) { item in AtlasRow(item.name, value: item.sets == 1 ? "1 set" : "\(item.sets) sets") } }
                forCuts(result)
                if let apply, items != result.kept { Button("Use the shorter plan") { apply(result.kept) }.buttonStyle(AtlasActionStyle(emphasis: .secondary)) }
            }
            Text("Counts 40 seconds for each set, and 90 seconds of rest unless you set your own.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(reduced ? nil : .easeOut(duration: 0.2), value: result.kept)
    }

    @ViewBuilder private func forCuts(_ result: SessionCompressor.Result) -> some View {
        let cuts = items.compactMap { item -> String? in
            let left = result.kept.first { $0.id == item.id }?.sets ?? 0
            guard left < item.sets else { return nil }
            return left == 0 ? "Leave out \(item.name)." : "\(item.name): \(item.sets - left) fewer \(item.sets - left == 1 ? "set" : "sets")."
        }
        if !cuts.isEmpty { Text(cuts.joined(separator: " ")).font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary) }
    }
}

struct RemainingPlan: View {
    let stores: AthleteStores
    let logger: WorkoutLoggerService
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let remaining = logger.exercises.filter { !$0.sets.contains(where: \.hasData) && $0.note.trimmed.isEmpty }
        let items = remaining.map { exercise in
            let last = stores.strength.plan(for: exercise.exercise.id).last.count
            return SessionCut.item(exercise.exercise, sets: max(last, exercise.sets.count), strength: stores.strength)
        }
        AtlasPage {
            if items.isEmpty {
                Text("Every exercise has a set or a note already, so there is nothing to shorten.")
            } else {
                SessionCut(items: items)
                Text("Only exercises you haven’t started count here, with the sets of the last session.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
            }
        }
        .navigationTitle("Less time today").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .presentationBackground { AtlasRoom(isCalm: true) }
    }
}
