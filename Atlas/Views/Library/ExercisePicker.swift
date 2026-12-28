import SwiftUI

/// The library: everything the person did, their own exercises and the ones Atlas knows. It takes one exercise or several.
/// It loads its own data, so any page can open it, and it works without a connection.
struct ExercisePicker: View {
    let userId: UUID
    private let addedIDs: Set<UUID>
    private let addedNames: Set<String>
    private let takesSeveral: Bool
    private let give: ([Exercise]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""
    @State private var showAddCustom = false
    @State private var filter = Filter.all
    @State private var tool: Equipment?
    @State private var chosen: [ShelfItem] = []
    @State private var items: [ShelfItem] = []
    @State private var recent: [ShelfItem] = []
    @State private var isAdding = false
    @State private var addFailed = false

    /// Hands over one exercise and closes.
    init(userId: UUID, alreadyAddedIds: Set<UUID> = [], onSelect: @escaping (Exercise) -> Void) {
        (self.userId, addedIDs, addedNames, takesSeveral) = (userId, alreadyAddedIds, [], false)
        give = { $0.first.map(onSelect) }
    }

    /// Hands over everything that was ticked, in the order of the taps. `added` has the name keys of what is there already.
    init(userId: UUID, added: Set<String>, onAdd: @escaping ([Exercise]) -> Void) {
        (self.userId, addedIDs, addedNames, takesSeveral, give) = (userId, [], added, true, onAdd)
    }

    enum Filter: String, CaseIterable, Identifiable {
        case all, chest, back, shoulders, arms, legs, core, plyometric, olympic, conditioning, mobility
        var id: Self { self }
        var title: String { self == .all ? "All" : kind?.title ?? rawValue.athleteTitle }
        var kind: CatalogExercise.Kind? { .init(rawValue: rawValue) }
        private var muscles: Set<String> {
            switch self { case .arms: ["biceps", "triceps"]; case .legs: ["quads", "hamstrings", "glutes", "calves"]; default: [rawValue] }
        }
        func takes(_ item: ShelfItem) -> Bool {
            if self == .all { return true }
            // Stretches have their own chip and would hide the lifts.
            return kind.map { item.kind == $0 } ?? (muscles.contains(item.muscle) && item.kind != .mobility)
        }
    }

    private var service: ExerciseService { .shared }
    private var query: String { searchText.trimmed }
    private var shown: [ShelfItem] { items.filter { filter.takes($0) && (tool.map($0.equipment.contains) ?? true) && ExerciseCatalog.matches($0.name, query) } }

    var body: some View {
        let shown = shown, groups = Dictionary(grouping: shown, by: \.muscle)
        NavigationStack {
            AtlasList {
                if service.failed.contains(.exercises), service.exercises.isEmpty { LoadRetry("Couldn’t load your own exercises.") { await load() }.listRowSeparator(.hidden) }
                if filter == .all, tool == nil, query.isEmpty, !recent.isEmpty {
                    Section("You do these most") { ForEach(recent) { row($0) } }
                }
                if shown.isEmpty { Text(query.isEmpty ? "Nothing in the library fits both filters." : "Nothing here is called \(query).").listRowSeparator(.hidden) }
                ForEach(MuscleGroup.muscleGroups, id: \.self) { muscle in
                    if let group = groups[muscle] { Section(MuscleGroup(rawValue: muscle)?.display ?? muscle.athleteTitle) { ForEach(group) { row($0) } } }
                }
                Button { showAddCustom = true } label: { AtlasRow(query.isEmpty ? "Create your own exercise" : "Create \(query)", opens: true) { PartBadge(role: .training, symbol: "plus", size: 36) } }.buttonStyle(PressStyle()).plainRow()
            }
            .safeAreaBar(edge: .top) { filters }
            .safeAreaBar(edge: .bottom) { if takesSeveral, !chosen.isEmpty { addButton } }
            .navigationTitle(takesSeveral ? "Add exercises" : "Add an exercise").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search \(items.count) exercises")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Picker("Equipment", selection: $tool) {
                            Text("Any equipment").tag(Equipment?.none)
                            ForEach([Equipment.barbell, .dumbbell, .kettlebell, .machine, .cable, .smith, .bands, .bodyweight, .pullUpBar, .box, .medicineBall, .rings, .sled]) { Text($0.rawValue.athleteTitle).tag(Equipment?.some($0)) }
                        }
                    } label: { Label(tool.map { "Only \($0.rawValue.athleteTitle.lowercasedFirst)" } ?? "Filter by equipment", systemImage: tool == nil ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill") }
                }
            }
            .sheet(isPresented: $showAddCustom) { AddCustomExerciseSheet(userId: userId, name: query, onSaved: created) }
            .alert("Couldn’t add this exercise", isPresented: $addFailed) { Button("OK") {} } message: { Text("Atlas has to look up its entry first. Check your connection and try again.") }
            .disabled(isAdding)
            .task {
                arrange()
                await load()
            }
        }
        .tint(AtlasDesign.Ink.primary)
        .presentationBackground { AtlasRoom(isCalm: true) }
    }

    private var filters: some View {
        ScrollView(.horizontal) {
            HStack(spacing: AtlasDesign.Space.tight) { ForEach(Filter.allCases) { item in Button(item.title) { filter = item; HapticPlayer.shared.play(.tick) }.buttonStyle(ChipStyle(isOn: filter == item)) } }.lineLimit(1).fixedSize()
        }
        .contentMargins(.horizontal, AtlasDesign.Space.gutter, for: .scrollContent).scrollIndicators(.hidden).padding(.bottom, 4)
    }

    private var addButton: some View {
        Button(isAdding ? "Adding" : chosen.count == 1 ? "Add 1 exercise" : "Add \(chosen.count) exercises") { Task { await finish(chosen) } }
            .buttonStyle(AtlasActionStyle(emphasis: .primary, showsProgress: isAdding)).padding(.horizontal, AtlasDesign.Space.gutter).padding(.bottom, AtlasDesign.Space.tight).accessibilityIdentifier("exercises.add")
    }

    private func row(_ item: ShelfItem) -> some View {
        let isAdded = item.stored.map { addedIDs.contains($0.id) } ?? false || addedNames.contains(ExerciseName.key(item.name)), place = chosen.firstIndex { $0.name == item.name }
        return Button {
            if takesSeveral {
                if let place { chosen.remove(at: place) } else { chosen.append(item) }
                HapticPlayer.shared.play(.tick)
            } else { Task { await finish([item]) } }
        } label: {
            AtlasRow(item.name, detail: detail(item), value: isAdded ? "Added" : nil) {
                if takesSeveral {
                    Image(systemName: place == nil && !isAdded ? "circle" : "checkmark.circle.fill").font(.title2.weight(.light)).foregroundStyle(place == nil && !isAdded ? AtlasDesign.Ink.secondary : AtlasDesign.Ink.primary)
                }
            }
        }
        .buttonStyle(PressStyle()).disabled(isAdded && takesSeveral).accessibilityAddTraits(place == nil ? [] : .isSelected).plainRow()
    }

    private func detail(_ item: ShelfItem) -> String {
        let tools = item.equipment.subtracting([.bench]).map { $0.rawValue.athleteTitle }.sorted()
        return ([item.kind == .strength || item.kind == filter.kind ? nil : item.kind.title] + tools).compactMap(\.self).enumerated().map { $0.offset == 0 ? $0.element : $0.element.lowercasedFirst }.joined(separator: ", ")
    }

    // MARK: - Data

    private func load() async {
        await service.loadExercises(userId: userId)
        arrange()
    }

    /// A new exercise is there to be used, so it is ticked right away.
    private func created(_ exercise: Exercise) {
        arrange()
        if takesSeveral, let item = items.first(where: { $0.stored?.id == exercise.id }) { chosen.append(item) }
    }

    private func arrange() {
        items = ExerciseShelf.items(ExerciseShelf.stored(for: userId))
        guard let stores = AthleteSession.shared.stores, stores.account == userId else { return }
        let often = stores.ask.exercises.prefix(8).filter { stores.history.current.log.points[$0.id]?.isEmpty == false }.map { ExerciseName.key($0.name) }
        recent = often.compactMap { key in items.first { ExerciseName.key($0.name) == key } }
    }

    private func finish(_ picked: [ShelfItem]) async {
        guard !isAdding else { return }
        isAdding = true
        defer { isAdding = false }
        do {
            let exercises = try await ExerciseShelf.exercise(for: picked, account: userId)
            give(exercises)
            HapticPlayer.shared.play(.confirm)
            dismiss()
        } catch { addFailed = true }
    }
}

extension View {
    /// A row that draws its own line, inside a list.
    func plainRow() -> some View { listRowInsets(.init(top: 0, leading: AtlasDesign.Space.gutter, bottom: 0, trailing: AtlasDesign.Space.gutter)).listRowSeparator(.hidden) }
}

private struct AddCustomExerciseSheet: View {
    let userId: UUID
    @State var name: String
    let onSaved: (Exercise) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var muscleGroup = MuscleGroup.chest.rawValue
    @State private var isSaving = false
    @State private var saveFailed = false

    var body: some View {
        NavigationStack {
            AtlasForm {
                Section("Name") { TextField("Such as incline dumbbell press", text: $name).textInputAutocapitalization(.words) }
                Picker("Muscle group", selection: $muscleGroup) { ForEach(MuscleGroup.allCases, id: \.rawValue) { Text($0.display).tag($0.rawValue) } }
            }
            .navigationTitle("New exercise").navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(isSaving)
            .alert("Couldn’t save this exercise", isPresented: $saveFailed) { Button("OK") {} } message: { Text("Check your connection and try again. What you entered is still here.") }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(isSaving ? "Saving" : "Save") { Task { await save() } }.disabled(name.trimmed.isEmpty || isSaving) }
            }
        }
        .tint(AtlasDesign.Ink.primary)
        .presentationBackground { AtlasRoom(isCalm: true) }
    }

    private func save() async {
        isSaving = true
        let saved = await ExerciseService.shared.createExercise(name: name.trimmed, muscleGroup: muscleGroup, category: ExerciseCatalog[name]?.category ?? "compound", userId: userId)
        isSaving = false
        guard let saved else { return saveFailed = true }
        onSaved(saved)
        dismiss()
    }
}
