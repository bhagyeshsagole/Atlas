import SwiftUI

/// Opens a session from a card. The chat and the planner close themselves first.
/// Two of them are equal when they belong to the same place, so a card isn't drawn again for a new closure.
struct SessionStart: Equatable {
    var place = "app"
    var run: @MainActor (WorkoutLoggerService) -> Void = { WorkoutSessionManager.shared.startSession($0) }

    static func == (one: Self, other: Self) -> Bool { one.place == other.place }
    @MainActor func callAsFunction(_ logger: WorkoutLoggerService) { run(logger) }
}

extension EnvironmentValues {
    @Entry var startSession = SessionStart()
}

/// A planned session in the chat: its sets as dots, every exercise to change, and the two ways to use it.
struct RoutineCard: View {
    let stores: AthleteStores
    let answer: AskAnswer
    let plan: RoutinePlan

    var body: some View {
        RoutineEditor(stores: stores, plan: Binding { plan } set: { stores.ask.change($0, in: answer.id) }, isSaved: answer.template != nil) { stores.ask.markSaved($0, in: answer.id) }
    }
}

/// The same plan wherever it is shown: in the chat and on the page that plans a session.
struct RoutineEditor: View {
    let stores: AthleteStores
    @Binding var plan: RoutinePlan
    var showsTitle = true
    var isSaved = false
    /// The planning page has room for more than the chat.
    var hasTools = false
    let saved: (UUID) -> Void
    @State private var isAdding = false
    @State private var isStarting = false
    @State private var isSaving = false
    @State private var problem: String?
    @Environment(\.startSession) private var start

    /// The session that is running, which can take the exercises instead.
    private var running: WorkoutLoggerService? { WorkoutSessionManager.shared.activeLogger.flatMap { $0.workoutType == "lift" ? $0 : nil } }

    var body: some View {
        VStack(alignment: .leading, spacing: AtlasDesign.Space.inset) {
            VStack(alignment: .leading, spacing: 2) {
                if showsTitle { Text(plan.title).font(.title2).accessibilityAddTraits(.isHeader) }
                Text("\(plan.items.count == 1 ? "1 exercise" : "\(plan.items.count) exercises"), \(plan.sets == 1 ? "1 set" : "\(plan.sets) sets"), about \(plan.minutes) min").font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary)
            }
            DotView(picture: .lift(plan.items.map { item in (0..<item.target.sets).map { _ in (item.target.reps ?? (item.target.seconds ?? 40) / 5, false) } }, palette: Look.shared.palette), lightsUp: true)
                .frame(maxWidth: .infinity, maxHeight: 96).accessibilityHidden(true)
            RowStack {
                ForEach(plan.items) { item in row(item) }
                Button { isAdding = true } label: { AtlasRow("Add exercises") { Image(systemName: "plus").font(.body.weight(.medium)).frame(width: 34, height: 34) } }.buttonStyle(PressStyle())
            }
            if hasTools, !plan.items.isEmpty {
                VStack(alignment: .leading, spacing: AtlasDesign.Space.related) {
                    DisclosureGroup("Less time today") { SessionCut(items: plan.items.map { .init(id: $0.id, name: $0.name, isCompound: $0.movement.pattern.isCompound, sets: $0.target.sets, rest: $0.rest ?? 90) }) { cut(to: $0) }.padding(.top, 8) }.tint(AtlasDesign.Ink.primary)
                    SessionOverlap(stores: stores, movements: plan.items.map(\.movement))
                }
            }
            if let problem { Label(problem, systemImage: "exclamationmark.triangle").font(.footnote) }
            Button(running == nil ? "Start this session" : "Add to the running session") { Task { await begin() } }
                .buttonStyle(AtlasActionStyle(emphasis: .primary, showsProgress: isStarting)).disabled(plan.items.isEmpty || isStarting).accessibilityIdentifier("routine.start")
            if isSaved { Label("Saved in your routines", systemImage: "checkmark").font(.subheadline.weight(.medium)).frame(minHeight: 40) } else {
                Button("Save as a routine") { Task { await save() } }.buttonStyle(AtlasActionStyle(emphasis: .secondary, showsProgress: isSaving)).disabled(plan.items.isEmpty || isSaving).accessibilityIdentifier("routine.save")
            }
        }
        .sheet(isPresented: $isAdding) {
            ExercisePicker(userId: stores.account, added: Set(plan.items.map { ExerciseName.key($0.name) })) { chosen in
                plan.items += chosen.map { .init(name: $0.name, muscle: $0.muscle_group, target: .usual($0.name), rest: 90) }
            }
        }
    }

    private func row(_ item: RoutinePlan.Item) -> some View {
        HStack(spacing: 0) {
            AtlasRow(item.name, detail: Self.words(item)) { PartBadge(role: .training, symbol: ExerciseCatalog.kind(item.name).symbol, size: 34) }
            OptionsMenu("Change \(item.name)") {
                Button("One more set", systemImage: "plus") { change(item) { $0.target.sets = min($0.target.sets + 1, 10) } }
                Button("One set fewer", systemImage: "minus") { change(item) { $0.target.sets = max($0.target.sets - 1, 1) } }.disabled(item.target.sets == 1)
                Button("Swap for a similar one", systemImage: "arrow.triangle.2.circlepath") {
                    if let next = plan.swap(item.id, equipment: stores.strength.gyms.isEmpty ? nil : stores.strength.gym.equipment) { change(item) { $0 = next } } else { problem = "The library has no similar exercise for \(item.name)." }
                }
                if plan.items.first?.id != item.id { Button("Move up", systemImage: "arrow.up") { move(item) } }
                Button("Remove", systemImage: "trash", role: .destructive) { withAnimation(.smooth(duration: 0.24)) { plan.items.removeAll { $0.id == item.id } } }
            }
        }
    }

    static func words(_ item: RoutinePlan.Item) -> String {
        let sets = item.target.sets == 1 ? "1 set" : "\(item.target.sets) sets"
        let each = item.target.seconds.map { "of \($0) s" } ?? item.target.reps.map { "of \($0)" } ?? ""
        return [sets + (each.isEmpty ? "" : " " + each), item.rest.flatMap { $0 > 0 ? "rest \($0 >= 120 && $0 % 60 == 0 ? "\($0 / 60) min" : "\($0) s")" : nil }].compactMap(\.self).joined(separator: ", ")
    }

    private func change(_ item: RoutinePlan.Item, _ edit: (inout RoutinePlan.Item) -> Void) {
        guard let index = plan.items.firstIndex(where: { $0.id == item.id }) else { return }
        problem = nil
        withAnimation(.smooth(duration: 0.24)) { edit(&plan.items[index]) }
        HapticPlayer.shared.play(.tick)
    }

    private func cut(to kept: [SessionCompressor.Item]) {
        withAnimation(.smooth(duration: 0.24)) {
            plan.items = plan.items.compactMap { item in
                guard let left = kept.first(where: { $0.id == item.id }) else { return nil }
                var item = item
                item.target.sets = left.sets
                return item
            }
        }
    }

    private func move(_ item: RoutinePlan.Item) {
        guard let index = plan.items.firstIndex(where: { $0.id == item.id }), index > 0 else { return }
        withAnimation(.smooth(duration: 0.24)) { plan.items.swapAt(index, index - 1) }
        HapticPlayer.shared.play(.tick)
    }

    private func begin() async {
        (isStarting, problem) = (true, nil)
        defer { isStarting = false }
        let logger = running ?? WorkoutLoggerService(name: plan.title, workoutType: "lift")
        do {
            try await logger.add(plan, for: stores.account)
            HapticPlayer.shared.play(.confirm)
            start(logger)
        } catch { problem = "Couldn’t look up the exercises. Check your connection and try again. Your plan is still here." }
    }

    private func save() async {
        (isSaving, problem) = (true, nil)
        defer { isSaving = false }
        do {
            let routine = try await ExerciseService.shared.save(plan, for: stores.account)
            HapticPlayer.shared.play(.confirm)
            withAnimation(.smooth(duration: 0.24)) { saved(routine.id) }
        } catch { problem = "Couldn’t save the routine. Check your connection and try again. Your plan is still here." }
    }
}

extension CatalogExercise.Kind {
    var title: String { switch self { case .strength: "Strength"; case .plyometric: "Plyometrics"; case .olympic: "Olympic lifts"; case .conditioning: "Conditioning"; case .mobility: "Mobility" } }
    var symbol: String { switch self { case .strength: "dumbbell"; case .plyometric: "figure.jumprope"; case .olympic: "figure.strengthtraining.traditional"; case .conditioning: "figure.highintensity.intervaltraining"; case .mobility: "figure.flexibility" } }
}

extension WorkoutLoggerService {
    /// A session without exercises. It gets its name from what is trained in it.
    static func open() -> WorkoutLoggerService { WorkoutLoggerService(name: SessionName.open, workoutType: "lift") }

    func nameFromExercises() {
        guard sessionName == SessionName.open, templateId == nil, attachToWorkoutId == nil else { return }
        sessionName = SessionName.from(Dictionary(exercises.map { ($0.exercise.muscle_group, $0.sets.count(where: \.hasData)) }, uniquingKeysWith: +))
    }
}
