import OSLog
import SwiftUI
import Supabase

// MARK: - ExercisePicker
// Standalone exercise picker sheet. Owns its own data fetch — does NOT wrap
// ExerciseLibraryView, which has a nested NavigationStack that swallows the
// dismiss environment and breaks the callback chain.
//
// The view calls onSelect(exercise) then dismiss() itself. The parent does NOT
// need to set any isPresented binding — just handle the selection.

struct ExercisePicker: View {

    let userId: UUID
    var alreadyAddedIds: Set<UUID> = []
    let onSelect: (Exercise) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var exercises: [Exercise] = []
    @State private var searchText = ""
    @State private var isLoading = false
    @State private var showAddCustom = false

    private var filtered: [Exercise] {
        guard !searchText.isEmpty else { return exercises }
        return exercises.filter {
            $0.name.localizedCaseInsensitiveContains(searchText)
        }
    }

    // Group by muscle_group for display
    private var grouped: [(String, [Exercise])] {
        let order = MuscleGroup.muscleGroups
        var map: [String: [Exercise]] = [:]
        for ex in filtered { map[ex.muscle_group, default: []].append(ex) }
        return order.compactMap { key in
            guard let group = map[key], !group.isEmpty else { return nil }
            return (key, group.sorted { $0.name < $1.name })
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if isLoading {
                    ProgressView()
                        .tint(Theme.accent)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if !searchText.isEmpty && filtered.isEmpty {
                    // ── Empty search state ─────────────────────────────────
                    noResultsState
                } else {
                    List {
                        ForEach(grouped, id: \.0) { groupKey, groupExercises in
                            Section {
                                ForEach(groupExercises) { exercise in
                                    Button {
                                        AppLogger.ui.debug("[ExercisePicker] TAPPED: \(exercise.name) id: \(exercise.id)")
                                        onSelect(exercise)
                                        AppLogger.ui.debug("[ExercisePicker] onSelect CALLED")
                                        dismiss()
                                        AppLogger.ui.debug("[ExercisePicker] dismiss CALLED")
                                    } label: {
                                        HStack {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(exercise.name)
                                                    .font(Theme.Font.headline)
                                                    .foregroundStyle(Theme.textPrimary)
                                                Text(exercise.categoryDisplay)
                                                    .font(Theme.Font.caption)
                                                    .foregroundStyle(Theme.textSecondary)
                                            }
                                            Spacer()
                                            if alreadyAddedIds.contains(exercise.id) {
                                                Image(systemName: "checkmark.circle.fill")
                                                    .foregroundStyle(Theme.accentLifting)
                                            }
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .listRowBackground(Color.clear)
                                }
                            } header: {
                                Text(MuscleGroup(rawValue: groupKey)?.display ?? groupKey.capitalized)
                                    .font(Theme.Font.caption)
                                    .foregroundStyle(Theme.textSecondary)
                                    .textCase(nil)
                            }
                        }

                        // ── Always-visible "Create custom" row at bottom ──
                        Section {
                            Button {
                                showAddCustom = true
                            } label: {
                                HStack(spacing: Theme.Spacing.sm) {
                                    Image(systemName: "plus.circle.fill")
                                        .font(.system(size: 18))
                                        .foregroundStyle(Theme.accent)
                                    Text(searchText.isEmpty
                                         ? "Create custom exercise"
                                         : "Create \"\(searchText.trimmingCharacters(in: .whitespaces))\"")
                                        .font(Theme.Font.headline)
                                        .foregroundStyle(Theme.accent)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(Color.clear)
                        }
                    }
                    .listStyle(.insetGrouped)
                    .scrollContentBackground(.hidden)
                }
            }
            .atlasBackground()
            .navigationTitle("Add Exercise")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "Search exercises")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .tint(Theme.accent)
                }
            }
            .sheet(isPresented: $showAddCustom, onDismiss: {
                Task { await loadExercises() }
            }) {
                AddCustomExerciseSheet(
                    userId: userId,
                    prefillName: showAddCustom ? searchText.trimmingCharacters(in: .whitespaces) : ""
                ) {
                    Task { await loadExercises() }
                }
                .presentationBackground(Color.black)
            }
            .task { await loadExercises() }
        }
        .presentationBackground(Theme.background)
    }

    // MARK: - No Results State

    private var noResultsState: some View {
        VStack(spacing: Theme.Spacing.lg) {
            Spacer()

            VStack(spacing: Theme.Spacing.sm) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(Theme.textSecondary)

                Text("No exercises found for")
                    .font(Theme.Font.callout)
                    .foregroundStyle(Theme.textSecondary)
                Text("\"\(searchText)\"")
                    .font(Theme.Font.headline)
                    .foregroundStyle(Theme.textPrimary)
                    .multilineTextAlignment(.center)
            }

            Button {
                showAddCustom = true
            } label: {
                HStack(spacing: Theme.Spacing.sm) {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 18, weight: .semibold))
                    Text("Create \"\(searchText.trimmingCharacters(in: .whitespaces))\"")
                        .font(Theme.Font.headline)
                }
                .foregroundStyle(.black)
                .frame(maxWidth: .infinity)
                .padding(.vertical, Theme.Spacing.sm)
            }
            .buttonStyle(.glassProminent)
            .tint(Theme.accent)
            .padding(.horizontal, Theme.Spacing.xl)

            Spacer()
        }
    }

    private func loadExercises() async {
        isLoading = true
        defer { isLoading = false }
        SupabaseService.shared.logUserScopedQuery(table: "exercises", userId: userId.atlasId)
        do {
            let defaults: [Exercise] = try await SupabaseService.shared.client
                .from("exercises")
                .select()
                .eq("is_default", value: true)
                .order("name", ascending: true)
                .execute()
                .value
            let custom: [Exercise] = (try? await SupabaseService.shared.client
                .from("exercises")
                .select()
                .eq("is_default", value: false)
                .eq("created_by", value: userId.atlasId)
                .order("name", ascending: true)
                .execute()
                .value) ?? []
            exercises = (defaults + custom).sorted { $0.name < $1.name }
            AppLogger.ui.info("[ExercisePicker] Loaded \(exercises.count) exercises")
        } catch {
            AppLogger.ui.error("[ExercisePicker] ERROR loading: \(error)")
        }
    }
}

// MARK: - AddCustomExerciseSheet (inline, no ExerciseLibraryView dependency)

private struct AddCustomExerciseSheet: View {
    let userId: UUID
    var prefillName: String = ""
    var onSaved: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var muscleGroup = MuscleGroup.chest.rawValue
    @State private var isSaving = false

    init(userId: UUID, prefillName: String = "", onSaved: (() -> Void)? = nil) {
        self.userId = userId
        self.prefillName = prefillName
        self.onSaved = onSaved
        // Prefill the name field using State's initial value
        _name = State(initialValue: prefillName)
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
                        ForEach(MuscleGroup.allCases, id: \.rawValue) { g in
                            Text(g.display).tag(g.rawValue)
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
                                ProgressView().tint(Theme.background)
                            } else {
                                Text("Save")
                                    .font(Theme.Font.headline)
                                    .foregroundStyle(Theme.background)
                            }
                            Spacer()
                        }
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Theme.accent)
                    .opacity(name.trimmingCharacters(in: .whitespaces).isEmpty || isSaving ? 0.5 : 1)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || isSaving)
                    .listRowBackground(Color.clear)
                }
            }
            .scrollContentBackground(.hidden)
            .atlasBackground()
            .navigationTitle("New Exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.tint(Theme.accent)
                }
            }
        }
    }

    private func save() async {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        isSaving = true
        _ = await ExerciseService.shared.createExercise(
            name: trimmed, muscleGroup: muscleGroup, category: "compound", userId: userId
        )
        isSaving = false
        onSaved?()
        dismiss()
    }
}
