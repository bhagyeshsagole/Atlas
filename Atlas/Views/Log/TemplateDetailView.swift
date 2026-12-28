import SwiftUI

/// One template: how many sets of what, in which order.
struct TemplateDetailView: View {
    let templateId: UUID
    let userId: UUID

    @Environment(\.dismiss) private var dismiss

    // ── Data ────────────────────────────────────────────────────────────
    @State private var templateName: String = ""
    @State private var workoutType: String = "lift"
    @State private var workoutSubtype: String? = nil
    @State private var exercises: [FlatTemplateExercise] = []

    @State private var problem: Change?
    @State private var deleted = false
    @State private var busy = false

    private enum Change {
        case load, add(UUID), remove(TemplateExercise), reorder([TemplateExercise]), rename(String), delete

        var failure: String {
            switch self {
            case .load: "Couldn’t load this template."
            case .add: "Couldn’t add the exercise."
            case .remove: "Couldn’t remove the exercise."
            case .reorder: "Couldn’t save the new order."
            case .rename: "Couldn’t rename this template."
            case .delete: "Couldn’t delete this template."
            }
        }
    }

    // ── UI state ─────────────────────────────────────────────────────────
    @State private var isLoading = true
    @State private var showExercisePicker = false
    @State private var showRenameAlert = false
    @State private var newName = ""
    @State private var showDeleteTemplateAlert = false
    @State private var isEditMode: EditMode = .inactive

    private struct FlatTemplateExercise: Identifiable {
        let entry: TemplateExercise
        let exercise: Exercise
        var id: UUID { entry.id }
        var exercise_id: UUID { exercise.id }
        var default_sets: Int { entry.default_sets }
        var exercise_name: String { exercise.name }
        var muscleGroupDisplay: String { exercise.muscleGroupDisplay }
    }

    private var kind: String { [WorkoutLook.group(workoutType), workoutSubtype?.split(separator: "_").joined(separator: " ").capitalized].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: ", ") }

    // MARK: - Body

    var body: some View {
        List {
            Group {
                if let problem { LoadRetry(problem.failure) { await perform(problem) } }
                if exercises.isEmpty {
                    if isLoading { Text("Loading the template").foregroundStyle(AtlasDesign.Ink.secondary) } else if !templateName.isEmpty {
                        EmptyPicture(picture: pattern, sentence: "Add the exercises you want in this template.", action: "Add an exercise") { showExercisePicker = true }
                    }
                } else {
                    lead
                }
            }
            .listRowInsets(.init(top: 8, leading: 20, bottom: 16, trailing: 20)).listRowSeparator(.hidden).listRowBackground(Color.clear)
            if !exercises.isEmpty {
                ForEach(exercises) { exercise in
                    AtlasRow(exercise.exercise_name, detail: exercise.muscleGroupDisplay, value: exercise.default_sets == 1 ? "1 set" : "\(exercise.default_sets) sets")
                        .contextMenu { Button("Remove", systemImage: "trash", role: .destructive) { Task { await perform(.remove(exercise.entry)) } } }
                }
                .onMove { from, to in
                    var order = exercises.map(\.entry)
                    order.move(fromOffsets: from, toOffset: to)
                    Task { await perform(.reorder(order)) }
                }
                .onDelete { offsets in
                    let entries = offsets.map { exercises[$0].entry }
                    Task {
                        for entry in entries {
                            await perform(.remove(entry))
                            if problem != nil { break }
                        }
                    }
                }
                .plainRow().listRowBackground(Color.clear)
                Button { showExercisePicker = true } label: { AtlasRow("Add an exercise") { PartBadge(role: .training, symbol: "plus", size: 36) } }.buttonStyle(PressStyle()).plainRow().listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain).scrollContentBackground(.hidden).foregroundStyle(AtlasDesign.Ink.primary).atlasRoom()
        .environment(\.editMode, $isEditMode)
        .navigationTitle(templateName).pageSubtitle(templateName.isEmpty ? "" : kind).navigationBarTitleDisplayMode(.inline)
        .toolbar { if !templateName.isEmpty { toolbarItems } }
        .disabled(busy)
        .alert("This template was deleted.", isPresented: $deleted) {
            Button("Close") { dismiss() }
        }
        .task { await perform(.load) }
        .sheet(isPresented: $showExercisePicker) {
            ExercisePicker(
                userId: userId,
                alreadyAddedIds: Set(exercises.map(\.exercise_id))
            ) { picked in
                Task { await perform(.add(picked.id)) }
            }
        }
        .alert("Rename the template", isPresented: $showRenameAlert) {
            TextField("Name", text: $newName)
            Button("Save") { Task { await perform(.rename(newName.trimmed)) } }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Delete \(templateName)?", isPresented: $showDeleteTemplateAlert) {
            Button("Delete", role: .destructive) { Task { await perform(.delete) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The workouts you did with it stay in your history.")
        }
    }

    // MARK: - Content

    /// One column for each exercise, one row of dots for each set.
    private var pattern: DotPicture {
        let tallest = max(exercises.map(\.default_sets).max() ?? 4, 4), empty = max(0, 6 - exercises.count)
        return .columns(exercises.map { .init(Double($0.default_sets) / Double(tallest), .training) } + Array(repeating: .init(nil, .training), count: empty), rows: tallest, thick: 3, gap: 1, palette: Look.shared.palette)
    }

    private var lead: some View {
        let sets = exercises.map(\.default_sets).reduce(0, +)
        return PageLead(picture: pattern, meaning: exercises.map { "\($0.exercise_name) \($0.default_sets)" }.joined(separator: ", "),
                        figure: "\(sets)", note: sets == 1 ? "set" : "sets", sentence: exercises.count == 1 ? "One exercise so far." : "\(exercises.count) exercises.", tallest: 120)
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder private var toolbarItems: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            if isEditMode == .active {
                Button("Done") { withAnimation { isEditMode = .inactive } }
            } else {
                Menu("Options", systemImage: "ellipsis") {
                    Button("Change the order", systemImage: "arrow.up.arrow.down") { withAnimation { isEditMode = .active } }
                    Button("Rename", systemImage: "pencil") {
                        newName = templateName
                        showRenameAlert = true
                    }
                    Button("Delete template", systemImage: "trash", role: .destructive) { showDeleteTemplateAlert = true }
                }
            }
        }
    }

    // MARK: - Data actions

    private func perform(_ change: Change) async {
        guard !busy else { return }
        busy = true
        problem = nil
        defer { busy = false; isLoading = false }
        let service = ExerciseService.shared
        var retry = change
        do {
            switch change {
            case .load: break
            case .add(let exercise): try await service.add(exercise, to: templateId)
            case .remove(let entry): try await service.remove(entry)
            case .reorder(let entries): try await service.reorder(entries, in: templateId)
            case .rename(let name):
                guard !name.isEmpty, name != templateName else { return }
                try await service.rename(templateId, to: name)
            case .delete:
                try await service.delete(templateId)
                await service.loadTemplates(userId: userId)
                dismiss()
                return
            }
            // The edit succeeded. Retrying a failed read must never repeat the edit.
            retry = .load
            guard let detail = try await service.template(templateId) else {
                deleted = true
                return
            }
            templateName = detail.template.name
            workoutType = detail.template.workout_type
            workoutSubtype = detail.template.workout_subtype
            exercises = detail.exercises.map { FlatTemplateExercise(entry: $0.0, exercise: $0.1) }
        } catch ExerciseService.TemplateFailure.notFound {
            deleted = true
        } catch {
            if !error.isCancellation { problem = retry }
        }
    }
}
