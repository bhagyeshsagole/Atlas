import Foundation
import Supabase

/// Changes to one template. Each one is a single request that either happens or throws, so a screen can
/// put the old state back and say what failed.
extension ExerciseService {
    enum TemplateFailure: Error { case notFound }

    /// Always asks the server. `loadTemplateDetail` answers from its cache and returns nil for a failure too.
    func template(_ id: UUID) async throws -> TemplateDetail? {
        struct Row: Decodable {
            struct Entry: Decodable {
                let id: UUID
                let display_order: Int
                let default_sets: Int
                let exercises: Exercise?
            }
            let template_exercises: [Entry]
        }
        async let templates: [WorkoutTemplate] = supabase.from("workout_templates").select()
            .eq("id", value: id).limit(1).execute().value
        async let contents: [Row] = supabase.from("workout_templates")
            .select("template_exercises(id, display_order, default_sets, exercises(*))")
            .eq("id", value: id).limit(1).execute().value
        guard let template = try await templates.first, let entries = try await contents.first?.template_exercises else { return nil }
        return TemplateDetail(template: template, exercises: entries
            .sorted { ($0.display_order, $0.id.atlasId) < ($1.display_order, $1.id.atlasId) }
            .compactMap { entry in
                entry.exercises.map { exercise in
                    (TemplateExercise(id: entry.id, template_id: id, exercise_id: exercise.id,
                                      display_order: entry.display_order, default_sets: entry.default_sets), exercise)
                }
            })
    }

    /// Adds the exercise at the end. The number of exercises can't be used as the position, because removing
    /// one leaves a gap and the next would share a position with the last.
    func add(_ exercise: UUID, to template: UUID, sets: Int = 3) async throws {
        struct Position: Decodable { let display_order: Int }
        let last: [Position] = try await supabase.from("template_exercises").select("display_order")
            .eq("template_id", value: template)
            .order("display_order", ascending: false)
            .limit(1).execute().value
        try await supabase.from("template_exercises").insert(TemplateExercise(
            id: UUID(), template_id: template, exercise_id: exercise,
            display_order: (last.first?.display_order ?? 0) + 1, default_sets: sets
        )).execute()
        invalidateTemplateDetailCache(templateId: template)
    }

    /// Removes one entry. The same exercise can be in a template twice.
    func remove(_ entry: TemplateExercise) async throws {
        try await supabase.from("template_exercises").delete().eq("id", value: entry.id).execute()
        invalidateTemplateDetailCache(templateId: entry.template_id)
    }

    /// Removes the exercise wherever it is in the template, for a workout that knows only its exercises.
    func remove(exercise: UUID, from template: UUID) async throws {
        try await supabase.from("template_exercises").delete()
            .eq("template_id", value: template).eq("exercise_id", value: exercise)
            .execute()
        invalidateTemplateDetailCache(templateId: template)
    }

    /// Saves the new order in one request, so a lost connection can't leave half of it.
    func reorder(_ exercises: [TemplateExercise], in template: UUID) async throws {
        let rows = exercises.enumerated().map { index, row in
            TemplateExercise(id: row.id, template_id: template, exercise_id: row.exercise_id,
                             display_order: index + 1, default_sets: row.default_sets)
        }
        guard !rows.isEmpty else { return }
        try await supabase.from("template_exercises").upsert(rows, onConflict: "id").execute()
        invalidateTemplateDetailCache(templateId: template)
    }

    func rename(_ template: UUID, to name: String) async throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let changed: [WorkoutTemplate] = try await supabase.from("workout_templates").update(["name": name])
            .eq("id", value: template).select().execute().value
        guard let renamed = changed.first else { throw TemplateFailure.notFound }
        if let index = templates.firstIndex(where: { $0.id == template }) { templates[index] = renamed }
        invalidateTemplateDetailCache(templateId: template)
    }

    /// The database removes the template's exercises with it.
    func delete(_ template: UUID) async throws {
        try await supabase.from("workout_templates").delete().eq("id", value: template).execute()
        templates.removeAll { $0.id == template }
        invalidateTemplateDetailCache(templateId: template)
    }
}
