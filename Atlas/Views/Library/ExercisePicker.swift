import SwiftUI

/// Every exercise by muscle group. A tap hands it over and closes the list. It loads its own data, so any page can open it.
struct ExercisePicker: View {
    let userId: UUID
    var alreadyAddedIds: Set<UUID> = []
    let onSelect: (Exercise) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""
    @State private var isLoading = false
    @State private var showAddCustom = false

    private var service: ExerciseService { .shared }
    private var loadFailed: Bool { service.failed.contains(.exercises) }
    private var query: String { searchText.trimmed }
    private var filtered: [Exercise] { query.isEmpty ? service.exercises : service.exercises.filter { $0.name.localizedCaseInsensitiveContains(query) } }

    private var grouped: [(group: String, exercises: [Exercise])] {
        let all = Dictionary(grouping: filtered, by: \.muscle_group)
        return MuscleGroup.muscleGroups.compactMap { key in all[key].map { (key, $0.sorted { $0.name < $1.name }) } }
    }

    var body: some View {
        NavigationStack {
            AtlasList {
                if loadFailed { LoadRetry("Couldn’t load the exercises.") { await loadExercises() }.listRowSeparator(.hidden) }
                if isLoading && service.exercises.isEmpty {
                    Text("Loading exercises").foregroundStyle(AtlasDesign.Ink.secondary).listRowSeparator(.hidden)
                } else if !query.isEmpty && filtered.isEmpty {
                    Text("Nothing here is called \(query).").listRowSeparator(.hidden)
                }
                ForEach(grouped, id: \.group) { group, exercises in
                    Section(MuscleGroup(rawValue: group)?.display ?? group.capitalized) {
                        ForEach(exercises) { exercise in
                            let isAdded = alreadyAddedIds.contains(exercise.id)
                            Button {
                                onSelect(exercise)
                                dismiss()
                            } label: {
                                HStack {
                                    AtlasRow(exercise.name, detail: exercise.categoryDisplay, value: isAdded ? "Added" : nil)
                                }
                            }
                            .buttonStyle(PressStyle()).plainRow()
                        }
                    }
                }
                Button { showAddCustom = true } label: { AtlasRow(query.isEmpty ? "Create your own exercise" : "Create \(query)", opens: true) { PartBadge(role: .training, symbol: "plus", size: 36) } }.buttonStyle(PressStyle()).plainRow()
            }
            .navigationTitle("Add an exercise").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "Search exercises")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .sheet(isPresented: $showAddCustom) { AddCustomExerciseSheet(userId: userId, name: query) { Task { await loadExercises() } } }
            .task { await loadExercises() }
        }
        .tint(AtlasDesign.Ink.primary)
        .presentationBackground { AtlasRoom(isCalm: true) }
    }

    private func loadExercises() async {
        isLoading = true
        defer { isLoading = false }
        await service.loadExercises(userId: userId)
    }
}

extension View {
    /// A row that draws its own line, inside a list.
    func plainRow() -> some View { listRowInsets(.init(top: 0, leading: AtlasDesign.Space.gutter, bottom: 0, trailing: AtlasDesign.Space.gutter)).listRowSeparator(.hidden) }
}

private struct AddCustomExerciseSheet: View {
    let userId: UUID
    @State var name: String
    let onSaved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var muscleGroup = MuscleGroup.chest.rawValue
    @State private var isSaving = false

    var body: some View {
        NavigationStack {
            AtlasForm {
                Section("Name") { TextField("Such as incline dumbbell press", text: $name).textInputAutocapitalization(.words) }
                Picker("Muscle group", selection: $muscleGroup) { ForEach(MuscleGroup.allCases, id: \.rawValue) { Text($0.display).tag($0.rawValue) } }
            }
            .navigationTitle("New exercise").navigationBarTitleDisplayMode(.inline)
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
        _ = await ExerciseService.shared.createExercise(name: name.trimmed, muscleGroup: muscleGroup, category: "compound", userId: userId)
        isSaving = false
        onSaved()
        dismiss()
    }
}
