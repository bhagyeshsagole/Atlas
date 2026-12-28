import OSLog
import SwiftUI
import AppIntents

// MARK: - ExerciseLibraryView

struct ExerciseLibraryView: View {

    // MARK: - Properties

    let userId: UUID
    var onSelect: ((Exercise) -> Void)?
    var alreadyAddedIds: Set<UUID> = []

    @Environment(\.dismiss) private var dismiss

    @State private var searchText: String = ""
    @State private var selectedMuscleGroup: MuscleGroup? = nil
    @State private var showingAddExercise: Bool = false

    // MARK: - Computed

    private var isPickerMode: Bool { onSelect != nil }

    private var filteredExercises: [Exercise] {
        ExerciseService.shared.exercises.filter { exercise in
            let matchesSearch = searchText.isEmpty ||
                exercise.name.localizedCaseInsensitiveContains(searchText)
            let matchesMuscleGroup = selectedMuscleGroup == nil ||
                exercise.muscle_group == selectedMuscleGroup?.rawValue
            return matchesSearch && matchesMuscleGroup
        }
    }

    /// Exercises grouped by muscle group, preserving the canonical MuscleGroup order.
    private var groupedExercises: [(MuscleGroup, [Exercise])] {
        MuscleGroup.allCases.compactMap { group in
            let exercises = filteredExercises
                .filter { $0.muscle_group == group.rawValue }
                .sorted { $0.name < $1.name }
            guard !exercises.isEmpty else { return nil }
            return (group, exercises)
        }
    }

    // MARK: - Body

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                muscleGroupFilterBar
                exerciseList
            }
            .atlasBackground()
            .navigationTitle(isPickerMode ? "Add Exercise" : "Exercise Library")
            .navigationBarTitleDisplayMode(isPickerMode ? .inline : .large)
            .searchable(text: $searchText, prompt: "Search exercises")
            .toolbar { toolbarContent }
            .sheet(isPresented: $showingAddExercise) {
                AddExerciseSheet(userId: userId) {
                    Task { await ExerciseService.shared.loadExercises(userId: userId) }
                }
                .presentationBackground { AtlasRoom() }
            }
            .task {
                await ExerciseService.shared.loadExercises(userId: userId)
            }
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        // Cancel always on the left in picker mode
        if isPickerMode {
            ToolbarItem(placement: .navigationBarLeading) {
                Button("Cancel") { dismiss() }
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        // New Exercise always on the right
        ToolbarItem(placement: .navigationBarTrailing) {
            Button {
                showingAddExercise = true
            } label: {
                Label("New", systemImage: "plus")
            }
            .buttonStyle(.glass)
            .tint(Theme.accent)
        }
    }

    // MARK: - Filter Bar

    private var muscleGroupFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Theme.Spacing.xs) {
                chipButton(label: "All", isSelected: selectedMuscleGroup == nil) {
                    selectedMuscleGroup = nil
                }
                ForEach(MuscleGroup.allCases, id: \.self) { group in
                    chipButton(label: group.display, isSelected: selectedMuscleGroup == group) {
                        selectedMuscleGroup = (selectedMuscleGroup == group) ? nil : group
                    }
                }
            }
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.vertical, Theme.Spacing.sm)
        }
    }

    @ViewBuilder
    private func chipButton(label: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(Theme.Font.caption)
                .foregroundStyle(isSelected ? Theme.accent : Theme.textSecondary)
                .padding(.horizontal, Theme.Spacing.sm)
                .padding(.vertical, Theme.Spacing.xs - 2)
        }
        .buttonStyle(.glass)
        .tint(isSelected ? Theme.accent : Theme.textSecondary)
    }

    // MARK: - Exercise List

    private var exerciseList: some View {
        List {
            // ── Create custom exercise — always at top ─────────
            Section {
                Button {
                    showingAddExercise = true
                } label: {
                    HStack(spacing: Theme.Spacing.sm) {
                        ZStack {
                            Circle()
                                .fill(Theme.accent.opacity(0.18))
                                .frame(width: 36, height: 36)
                            Image(systemName: "plus")
                                .font(Theme.Font.rounded(16, weight: .semibold))
                                .foregroundStyle(Theme.accent)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Create Custom Exercise")
                                .font(Theme.Font.headline)
                                .foregroundStyle(Theme.accent)
                            Text("Add your own exercise to the library")
                                .font(Theme.Font.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(Theme.Font.rounded(12, weight: .semibold))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .padding(.vertical, Theme.Spacing.xs)
                }
                .buttonStyle(.plain)
                .listRowBackground(
                    RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                        .fill(Theme.accent.opacity(0.06))
                )
            }

            if groupedExercises.isEmpty {
                Section {
                    VStack(spacing: Theme.Spacing.sm) {
                        Image(systemName: "dumbbell")
                            .font(Theme.Font.rounded(36))
                            .foregroundStyle(Theme.textSecondary)
                        Text("No exercises found")
                            .font(Theme.Font.callout)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Theme.Spacing.xl)
                    .listRowBackground(Color.clear)
                }
            } else {
                ForEach(groupedExercises, id: \.0) { group, exercises in
                    Section {
                        ForEach(exercises) { exercise in
                            ExerciseRow(
                                exercise: exercise,
                                isAlreadyAdded: alreadyAddedIds.contains(exercise.id)
                            ) {
                                if let onSelect {
                                    AppLogger.ui.debug("[ExercisePicker] tapped exercise: \(exercise.name)")
                                    onSelect(exercise)
                                    if !isPickerMode { dismiss() }
                                }
                            }
                            .tag(exercise)
                        }
                    } header: {
                        Text(group.display)
                            .font(Theme.Font.caption)
                            .foregroundStyle(Theme.textSecondary)
                            .textCase(nil)
                    }
                }
            }
        }
        .appEntityIdentifier(forSelectionType: Exercise.self) { exercise in
            EntityIdentifier(for: ExerciseEntity.self, identifier: exercise.id)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
    }
}

// MARK: - ExerciseRow

private struct ExerciseRow: View {
    let exercise: Exercise
    var isAlreadyAdded: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Spacing.sm) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(exercise.name)
                        .font(Theme.Font.headline)
                        .foregroundStyle(Theme.textPrimary)
                    Text(exercise.muscleGroupDisplay)
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                if isAlreadyAdded {
                    Image(systemName: "checkmark.circle.fill")
                        .font(Theme.Font.rounded(18, weight: .semibold))
                        .foregroundStyle(Theme.accentLifting)
                } else {
                    Text(exercise.categoryDisplay)
                        .font(Theme.Font.micro)
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, Theme.Spacing.sm)
                        .padding(.vertical, Theme.Spacing.xs - 2)
                        .glassEffect(.regular.tint(Theme.accent.opacity(0.3)), in: Capsule())
                }
            }
            .padding(.vertical, Theme.Spacing.xs)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - AddExerciseSheet

private struct AddExerciseSheet: View {

    let userId: UUID
    var onSaved: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss

    @State private var name: String = ""
    @State private var muscleGroup: String = MuscleGroup.chest.rawValue
    @State private var isSaving: Bool = false

    private var isSaveDisabled: Bool {
        name.trimmingCharacters(in: .whitespaces).isEmpty || isSaving
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Exercise Name") {
                    TextField("e.g. Incline Dumbbell Press", text: $name)
                        .foregroundStyle(Theme.textPrimary)
                        .autocorrectionDisabled(false)
                        .textInputAutocapitalization(.words)
                }

                Section("Muscle Group") {
                    Picker("Muscle Group", selection: $muscleGroup) {
                        ForEach(MuscleGroup.allCases, id: \.rawValue) { group in
                            Text(group.display).tag(group.rawValue)
                        }
                    }
                    .pickerStyle(.menu)
                }

                Section {
                    Button {
                        Task { await save() }
                    } label: {
                        HStack {
                            Spacer()
                            if isSaving {
                                ProgressView()
                                    .tint(Theme.background)
                            } else {
                                Text("Save Exercise")
                                    .font(Theme.Font.headline)
                                    .foregroundStyle(Theme.onAccent)
                            }
                            Spacer()
                        }
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Theme.accent)
                    .opacity(isSaveDisabled ? 0.5 : 1)
                    .disabled(isSaveDisabled)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(
                        top: Theme.Spacing.xs,
                        leading: 0,
                        bottom: Theme.Spacing.xs,
                        trailing: 0
                    ))
                }
            }
            .scrollContentBackground(.hidden)
            .atlasBackground()
            .navigationTitle("New Exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") {
                        dismiss()
                    }
                    .foregroundStyle(Theme.textSecondary)
                }
            }
        }
    }

    private func save() async {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        isSaving = true
        _ = await ExerciseService.shared.createExercise(
            name: trimmed,
            muscleGroup: muscleGroup,
            category: "compound",
            userId: userId
        )
        isSaving = false
        onSaved?()
        dismiss()
    }
}
