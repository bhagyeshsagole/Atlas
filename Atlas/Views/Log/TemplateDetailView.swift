import OSLog
import SwiftUI
import Supabase

// MARK: - TemplateDetailView
// Uses refreshTrigger UUID so .task(id:) re-runs the fetch every time
// an exercise is added or removed — no intermediate service layer.

struct TemplateDetailView: View {
    let templateId: UUID
    let userId: UUID

    @Environment(\.dismiss) private var dismiss

    // ── Data ────────────────────────────────────────────────────────────
    @State private var templateName: String = ""
    @State private var workoutType: String = "lift"
    @State private var workoutSubtype: String? = nil
    @State private var exercises: [FlatTemplateExercise] = []

    // ── Trigger ─────────────────────────────────────────────────────────
    // Changing this UUID causes .task(id: refreshTrigger) to re-run
    @State private var refreshTrigger = UUID()

    // ── UI state ─────────────────────────────────────────────────────────
    @State private var isLoading = true
    @State private var showExercisePicker = false
    @State private var showRenameAlert = false
    @State private var newName = ""
    @State private var showDeleteTemplateAlert = false
    @State private var isEditMode: EditMode = .inactive

    // MARK: - Supabase row type (flat join result)

    struct FlatTemplateExercise: Identifiable, Decodable {
        let id: UUID                 // template_exercises.id
        let display_order: Int
        let default_sets: Int
        let exercise_id: UUID
        let exercise_name: String
        let muscle_group: String

        var muscleGroupDisplay: String {
            MuscleGroup(rawValue: muscle_group)?.display
                ?? muscle_group.split(separator: "_")
                    .map { $0.prefix(1).uppercased() + $0.dropFirst() }
                    .joined(separator: " ")
        }

        // Custom decode because Supabase returns nested object for the join
        enum CodingKeys: String, CodingKey {
            case id, display_order, default_sets, exercise_id
            case exercises
        }

        struct ExerciseNested: Decodable {
            let id: UUID
            let name: String
            let muscle_group: String
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id            = try c.decode(UUID.self, forKey: .id)
            display_order = try c.decode(Int.self, forKey: .display_order)
            default_sets  = try c.decode(Int.self, forKey: .default_sets)
            exercise_id   = try c.decode(UUID.self, forKey: .exercise_id)
            let nested    = try c.decode(ExerciseNested.self, forKey: .exercises)
            exercise_name = nested.name
            muscle_group  = nested.muscle_group
        }
    }

    private var accentColor: Color {
        switch workoutType {
        case "lift": return Theme.accentLifting
        case "run":  return Theme.accentRunning
        default:     return Theme.accent
        }
    }

    private var typeBadge: String {
        let t = workoutType.prefix(1).uppercased() + workoutType.dropFirst()
        if let sub = workoutSubtype, !sub.isEmpty {
            let s = sub.prefix(1).uppercased() + sub.dropFirst()
            return "\(s) • \(t)"
        }
        return t
    }

    // MARK: - Body

    var body: some View {
        ZStack {
            if isLoading && exercises.isEmpty {
                ProgressView().tint(Theme.accent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .atlasBackground()
            } else {
                contentView
            }
        }
        .navigationTitle(templateName)
        .navigationBarTitleDisplayMode(.large)
        .toolbar { toolbarItems }
        // Fetch whenever refreshTrigger changes (initial load + after every add/remove)
        .task(id: refreshTrigger) {
            await loadExercises()
        }
        .sheet(isPresented: $showExercisePicker) {
            ExercisePicker(
                userId: userId,
                alreadyAddedIds: Set(exercises.map(\.exercise_id))
            ) { picked in
                AppLogger.data.debug("[TemplateDetail] RECEIVED exercise: \(picked.name)")
                Task {
                    do {
                        struct TEInsert: Encodable {
                            let id: UUID
                            let template_id: UUID
                            let exercise_id: UUID
                            let display_order: Int
                            let default_sets: Int
                        }
                        let row = TEInsert(
                            id: UUID(),
                            template_id: templateId,
                            exercise_id: picked.id,
                            display_order: exercises.count + 1,
                            default_sets: 3
                        )
                        try await SupabaseService.shared.client
                            .from("template_exercises")
                            .insert(row)
                            .execute()
                        ExerciseService.shared.invalidateTemplateDetailCache(templateId: templateId)
                        AppLogger.data.debug("[TemplateDetail] INSERT SUCCESS — refreshing")
                        refreshTrigger = UUID()
                    } catch {
                        AppLogger.data.error("[TemplateDetail] INSERT ERROR: \(error)")
                    }
                }
            }
            .presentationBackground(Color.black)
        }
        .alert("Rename Template", isPresented: $showRenameAlert) {
            TextField("Name", text: $newName)
            Button("Save") { Task { await rename() } }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Delete \"\(templateName)\"?", isPresented: $showDeleteTemplateAlert) {
            Button("Delete", role: .destructive) { Task { await deleteTemplate() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This will delete the template and all its exercises. This cannot be undone.")
        }
    }

    // MARK: - Content

    @ViewBuilder
    private var contentView: some View {
        VStack(spacing: Theme.Spacing.md) {
            Spacer().frame(height: Theme.Spacing.xs)

            // Type badge
            if !typeBadge.isEmpty {
                HStack {
                    Text(typeBadge)
                        .font(Theme.Font.caption)
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, Theme.Spacing.sm)
                        .padding(.vertical, Theme.Spacing.xs)
                        .background(Capsule().fill(accentColor.opacity(0.15)))
                    Spacer()
                }
                .padding(.horizontal, Theme.Spacing.md)
            }

            // Exercise list
            if exercises.isEmpty {
                emptyState
                Spacer(minLength: 0)
            } else {
                List {
                    ForEach(exercises) { ex in
                        exerciseRow(ex)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                    }
                    .onMove { from, to in
                        exercises.move(fromOffsets: from, toOffset: to)
                        Task { await saveReorder() }
                    }
                    .onDelete { offsets in
                        Task {
                            for i in offsets {
                                await removeExercise(exercises[i])
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .environment(\.editMode, $isEditMode)
            }
        }
        .atlasBackground()
        .safeAreaInset(edge: .bottom, spacing: Theme.Spacing.sm) {
            addExerciseButton
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.top, Theme.Spacing.xs)
                .padding(.bottom, Theme.Spacing.sm)
                .background(.ultraThinMaterial.opacity(0.8))
        }
    }

    private var addExerciseButton: some View {
        Button { showExercisePicker = true } label: {
            HStack(spacing: Theme.Spacing.xs) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 16, weight: .semibold))
                Text("Add Exercise")
                    .font(Theme.Font.headline)
            }
            .foregroundStyle(accentColor)
            .frame(maxWidth: .infinity)
            .padding(.vertical, Theme.Spacing.sm)
        }
        .buttonStyle(.glass)
        .tint(accentColor)
    }

    // MARK: - Exercise row (plain HStack, no List)

    @ViewBuilder
    private func exerciseRow(_ ex: FlatTemplateExercise) -> some View {
        HStack(spacing: Theme.Spacing.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text(ex.exercise_name)
                    .font(Theme.Font.headline)
                    .foregroundStyle(Theme.textPrimary)
                Text(ex.muscleGroupDisplay)
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            let n = ex.default_sets
            Text(n == 1 ? "1 set" : "\(n) sets")
                .font(Theme.Font.callout)
                .foregroundStyle(Theme.textSecondary)
            Button {
                Task { await removeExercise(ex) }
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 14))
                    .foregroundStyle(.red.opacity(0.7))
            }
            .buttonStyle(.plain)
        }
        .padding(Theme.Spacing.md)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                .fill(Theme.textSecondary.opacity(0.06))
        )
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
    }

    // MARK: - Empty state

    private var emptyState: some View {
        VStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "dumbbell")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(Theme.textSecondary)
            Text("No exercises yet")
                .font(Theme.Font.headline)
                .foregroundStyle(Theme.textSecondary)
            Text("Tap \"Add Exercise\" to build this template.")
                .font(Theme.Font.caption)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Theme.Spacing.xl)
        .padding(.horizontal, Theme.Spacing.lg)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
        .padding(.horizontal, Theme.Spacing.md)
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarItems: some ToolbarContent {
        ToolbarItem(placement: .navigationBarTrailing) {
            HStack(spacing: Theme.Spacing.xs) {
                // Edit/Done toggles drag handles
                Button(isEditMode == .active ? "Done" : "Edit") {
                    withAnimation {
                        isEditMode = isEditMode == .active ? .inactive : .active
                    }
                }
                .tint(Theme.accent)

                Button {
                    newName = templateName
                    showRenameAlert = true
                } label: {
                    Image(systemName: "pencil")
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .tint(Theme.accent)

                Button { showDeleteTemplateAlert = true } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .tint(.red)
            }
        }
    }

    // MARK: - Data actions

    private func saveReorder() async {
        struct OrderUpdate: Encodable { let display_order: Int }
        for (index, ex) in exercises.enumerated() {
            _ = try? await SupabaseService.shared.client
                .from("template_exercises")
                .update(OrderUpdate(display_order: index + 1))
                .eq("id", value: ex.id.uuidString)
                .execute()
        }
        ExerciseService.shared.invalidateTemplateDetailCache(templateId: templateId)
    }

    private func loadExercises() async {
        isLoading = true
        defer { isLoading = false }

        // Load template metadata
        struct TRow: Decodable {
            let name: String; let workout_type: String; let workout_subtype: String?
        }
        if let t = try? await SupabaseService.shared.client
            .from("workout_templates")
            .select("name, workout_type, workout_subtype")
            .eq("id", value: templateId.uuidString)
            .limit(1)
            .execute()
            .value as [TRow],
           let first = t.first {
            templateName = first.name
            workoutType = first.workout_type
            workoutSubtype = first.workout_subtype
        }

        // Load exercises via join
        do {
            let rows: [FlatTemplateExercise] = try await SupabaseService.shared.client
                .from("template_exercises")
                .select("id, display_order, default_sets, exercise_id, exercises(id, name, muscle_group)")
                .eq("template_id", value: templateId.uuidString)
                .order("display_order", ascending: true)
                .execute()
                .value
            exercises = rows
            AppLogger.data.debug("[TemplateDetail] LOADED \(rows.count) exercises")
        } catch {
            AppLogger.data.error("[TemplateDetail] LOAD ERROR: \(error)")
        }
    }

    private func removeExercise(_ ex: FlatTemplateExercise) async {
        do {
            try await SupabaseService.shared.client
                .from("template_exercises")
                .delete()
                .eq("id", value: ex.id.uuidString)
                .execute()
            ExerciseService.shared.invalidateTemplateDetailCache(templateId: templateId)
            AppLogger.data.debug("[TemplateDetail] Removed exercise: \(ex.exercise_name)")
            refreshTrigger = UUID()
        } catch {
            AppLogger.data.error("[TemplateDetail] REMOVE ERROR: \(error)")
        }
    }

    private func rename() async {
        let trimmed = newName.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed != templateName else { return }
        await ExerciseService.shared.updateTemplateName(templateId: templateId, name: trimmed)
        templateName = trimmed
    }

    private func deleteTemplate() async {
        do {
            // Delete exercises first
            let count = exercises.count
            try await SupabaseService.shared.client
                .from("template_exercises")
                .delete()
                .eq("template_id", value: templateId.uuidString)
                .execute()
            ExerciseService.shared.invalidateTemplateDetailCache(templateId: templateId)
            // Delete template
            try await SupabaseService.shared.client
                .from("workout_templates")
                .delete()
                .eq("id", value: templateId.uuidString)
                .execute()
            AppLogger.data.info("[Templates] Deleted template: \(templateName) and \(count) exercises")
            await ExerciseService.shared.loadTemplates(userId: userId)
            dismiss()
        } catch {
            AppLogger.data.error("[Templates] DELETE ERROR: \(error)")
        }
    }
}
