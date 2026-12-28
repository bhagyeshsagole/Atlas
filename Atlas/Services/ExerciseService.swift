import OSLog
import Foundation
import Supabase
import AppIntents

// MARK: - ExerciseService
// Owns exercise library + template CRUD.
// Access via ExerciseService.shared everywhere.

@MainActor
@Observable
final class ExerciseService {

    static let shared = ExerciseService()

    let supabase: SupabaseClient

    init(supabase: SupabaseClient = SupabaseService.shared.client) {
        self.supabase = supabase
    }

    // MARK: - Published State

    var exercises: [Exercise] = []
    var templates: [WorkoutTemplate] = []
    /// Exercises in each routine, loaded with `templates`.
    private(set) var templateCounts: [UUID: Int] = [:]
    var templateGroups: [TemplateGroup] = []
    var templateGroupItems: [TemplateGroupItem] = []
    var isLoading = false
    var templateGroupError: String? = nil

    enum Part { case exercises, templates }
    private(set) var failed = LoadFailures<Part>()
    private var templateDetailCache: [UUID: TemplateDetail] = [:]

    // MARK: - Load Exercises

    /// Returns all default exercises plus any custom exercises created by this user.
    /// Updates the `exercises` published array and also returns the result for one-shot use.
    @discardableResult
    func loadAllExercises() async -> [Exercise] {
        // If already loaded, return the cached list immediately
        if !exercises.isEmpty { return exercises }
        // Otherwise fall through — caller should use loadExercises(userId:) for cold starts
        return exercises
    }

    /// Loads all default exercises plus any custom exercises created by this user.
    func loadExercises(userId: UUID) async {
        isLoading = true
        defer { isLoading = false }
        let userIdValue = userId.atlasId
        SupabaseService.shared.logUserScopedQuery(table: "exercises", userId: userIdValue)

        do {
            // Fetch defaults
            let defaults: [Exercise] = try await supabase
                .from("exercises")
                .select()
                .eq("is_default", value: true)
                .order("name", ascending: true)
                .execute()
                .value

            // Fetch user's custom exercises separately (avoids .or() encoding issues)
            let custom: [Exercise] = try await supabase
                .from("exercises")
                .select()
                .eq("is_default", value: false)
                .eq("created_by", value: userIdValue)
                .order("name", ascending: true)
                .execute()
                .value

            guard supabase.isSignedIn(as: userId) else { return }
            exercises = (defaults + custom).sorted { $0.name < $1.name }
            failed.record(.exercises)
            AppLogger.data.debug("[ExerciseService] loadExercises: \(defaults.count) defaults + \(custom.count) custom = \(self.exercises.count) total")
        } catch {
            AppLogger.data.error("[ExerciseService] loadExercises failed: \(error)")
            if supabase.isSignedIn(as: userId) { failed.record(.exercises, error) }
        }
    }

    // MARK: - Load Templates

    /// Loads all workout templates belonging to the user.
    func loadTemplates(userId: UUID) async {
        let userIdValue = userId.atlasId
        SupabaseService.shared.logUserScopedQuery(table: "workout_templates", userId: userIdValue)
        do {
            let rows: [WorkoutTemplate] = try await supabase
                .from("workout_templates")
                .select()
                .eq("user_id", value: userIdValue)
                .order("created_at", ascending: false)
                .execute()
                .value
            guard supabase.isSignedIn(as: userId) else { return }
            templates = rows
            failed.record(.templates)
            async let counts: () = loadTemplateCounts(userId: userId)
            await loadTemplateGroups(userId: userId)
            await counts
        } catch {
            AppLogger.data.error("[ExerciseService] loadTemplates failed: \(error)")
            if supabase.isSignedIn(as: userId) { failed.record(.templates, error) }
        }
    }

    /// One request for every routine. Opening each routine only to count it takes one request each.
    private func loadTemplateCounts(userId: UUID) async {
        struct Row: Decodable {
            struct Count: Decodable { let count: Int }
            let id: UUID
            let template_exercises: [Count]
        }
        do {
            let rows: [Row] = try await supabase
                .from("workout_templates")
                .select("id, template_exercises(count)")
                .eq("user_id", value: userId.atlasId)
                .execute()
                .value
            guard supabase.isSignedIn(as: userId) else { return }
            templateCounts = Dictionary(rows.map { ($0.id, $0.template_exercises.first?.count ?? 0) }, uniquingKeysWith: { first, _ in first })
        } catch {
            AppLogger.data.error("[ExerciseService] loadTemplateCounts failed: \(error)")
        }
    }

    func forget() {
        TemplateDraft.forgetUnowned()
        failed = LoadFailures()
        exercises = []
        templates = []
        templateCounts = [:]
        templateGroups = []
        templateGroupItems = []
        templateGroupError = nil
        templateDetailCache = [:]
    }

    func loadTemplateGroups(userId: UUID) async {
        templateGroupError = nil
        do {
            async let groups: [TemplateGroup] = supabase
                .from("template_groups").select()
                .eq("user_id", value: userId.atlasId)
                .order("created_at", ascending: true).execute().value
            async let items: [TemplateGroupItem] = supabase
                .from("template_group_items").select()
                .order("sort_order", ascending: true).execute().value
            let (loadedGroups, loadedItems) = try await (groups, items)
            guard supabase.isSignedIn(as: userId) else { return }
            templateGroups = loadedGroups
            templateGroupItems = loadedItems
        } catch {
            templateGroupError = groupErrorMessage(for: error)
            AppLogger.data.error("[ExerciseService] loadTemplateGroups failed: \(error)")
        }
    }

    func templates(in group: TemplateGroup) -> [WorkoutTemplate] {
        let order = templateGroupItems.filter { $0.group_id == group.id }
        let byId = Dictionary(templates.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return order.compactMap { byId[$0.template_id] }
    }

    @discardableResult
    func createTemplateGroup(name: String, userId: UUID) async -> TemplateGroup? {
        struct Insert: Encodable { let id: UUID; let user_id: String; let name: String }
        templateGroupError = nil
        do {
            let rows: [TemplateGroup] = try await supabase.from("template_groups")
                .insert(Insert(id: UUID(), user_id: userId.atlasId, name: name))
                .select().execute().value
            if let group = rows.first {
                templateGroups.append(group)
                refreshWidgetSnapshot(userId: userId)
                return group
            }
        } catch {
            templateGroupError = groupErrorMessage(for: error)
            AppLogger.data.error("[ExerciseService] createTemplateGroup failed: \(error)")
        }
        return nil
    }

    func deleteTemplateGroup(id: UUID) async {
        templateGroupError = nil
        do {
            try await supabase.from("template_groups").delete().eq("id", value: id).execute()
            templateGroups.removeAll { $0.id == id }
            templateGroupItems.removeAll { $0.group_id == id }
            refreshWidgetSnapshot()
        } catch {
            templateGroupError = groupErrorMessage(for: error)
            AppLogger.data.error("[ExerciseService] deleteTemplateGroup failed: \(error)")
        }
    }

    @discardableResult
    func setTemplate(_ templateId: UUID, in groupId: UUID, included: Bool) async -> Bool {
        struct Row: Encodable { let group_id: UUID; let template_id: UUID; let sort_order: Int }
        templateGroupError = nil
        do {
            if included {
                let order = templateGroupItems.filter { $0.group_id == groupId }.count
                try await supabase.from("template_group_items")
                    .upsert(Row(group_id: groupId, template_id: templateId, sort_order: order), onConflict: "group_id,template_id")
                    .execute()
                if !templateGroupItems.contains(where: { $0.group_id == groupId && $0.template_id == templateId }) {
                    templateGroupItems.append(TemplateGroupItem(group_id: groupId, template_id: templateId, sort_order: order))
                }
            } else {
                try await supabase.from("template_group_items").delete()
                    .eq("group_id", value: groupId).eq("template_id", value: templateId).execute()
                templateGroupItems.removeAll { $0.group_id == groupId && $0.template_id == templateId }
            }
            refreshWidgetSnapshot()
            return true
        } catch {
            templateGroupError = groupErrorMessage(for: error)
            AppLogger.data.error("[ExerciseService] setTemplate group membership failed: \(error)")
            return false
        }
    }

    private func groupErrorMessage(for error: Error) -> String {
        if let postgrest = error as? PostgrestError {
            let combined = "\(postgrest.code ?? "") \(postgrest.message) \(postgrest.detail ?? "")".lowercased()
            if combined.contains("42p01")
                || combined.contains("pgrst205")
                || combined.contains("template_groups")
                || combined.contains("template_group_items") {
                return "Workout folders are unavailable right now. Try again later."
            }
            if combined.contains("42501") || combined.contains("row-level security") {
                return "Couldn’t save this folder. Sign in again and retry."
            }
        }
        return "Atlas could not save the workout folder. Check your connection and try again."
    }

    private func refreshWidgetSnapshot(userId: UUID? = nil) {
        guard let resolvedUserId = userId ?? UUID(uuidString: SupabaseService.shared.currentUserId) else { return }
        Task { await WidgetSnapshotBuilder.shared.refresh(userId: resolvedUserId) }
    }

    // MARK: - Load Template Detail

    /// Fetches a single template with all its exercises, sorted by display_order.
    func loadTemplateDetail(templateId: UUID) async -> TemplateDetail? {
        if let cached = templateDetailCache[templateId] {
            return cached
        }

        // 1. Fetch the template itself
        do {
            let templateRows: [WorkoutTemplate] = try await supabase
                .from("workout_templates")
                .select()
                .eq("id", value: templateId.uuidString)
                .limit(1)
                .execute()
                .value

            guard let template = templateRows.first else {
                AppLogger.data.debug("[ExerciseService] loadTemplateDetail: template \(templateId) not found")
                return nil
            }

            // 2. Fetch template_exercises for this template
            let templateExercises: [TemplateExercise] = try await supabase
                .from("template_exercises")
                .select()
                .eq("template_id", value: templateId.uuidString)
                .order("display_order", ascending: true)
                .execute()
                .value

            guard !templateExercises.isEmpty else {
                let detail = TemplateDetail(template: template, exercises: [])
                templateDetailCache[templateId] = detail
                return detail
            }

            // 3. Collect the exercise IDs and fetch exercise details
            let exerciseIds = templateExercises.map { $0.exercise_id.uuidString }
            let _ = exerciseIds.joined(separator: ",")

            let exerciseRows: [Exercise] = try await supabase
                .from("exercises")
                .select()
                .in("id", values: exerciseIds)
                .execute()
                .value

            // 4. Build a lookup map, then assemble pairs sorted by display_order
            let exerciseMap = Dictionary(exerciseRows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

            let pairs: [(templateExercise: TemplateExercise, exercise: Exercise)] = templateExercises
                .sorted { $0.display_order < $1.display_order }
                .compactMap { te in
                    guard let ex = exerciseMap[te.exercise_id] else { return nil }
                    return (templateExercise: te, exercise: ex)
                }

            let detail = TemplateDetail(template: template, exercises: pairs)
            templateDetailCache[templateId] = detail
            return detail

        } catch {
            AppLogger.data.error("[ExerciseService] loadTemplateDetail failed: \(error)")
            return nil
        }
    }

    func invalidateTemplateDetailCache(templateId: UUID) {
        templateDetailCache.removeValue(forKey: templateId)
    }

    // MARK: - Create Exercise

    /// Creates a custom exercise for the given user and appends it to the local cache.
    @discardableResult
    func createExercise(
        name: String,
        muscleGroup: String,
        category: String,
        userId: UUID
    ) async -> Exercise? {
        struct ExerciseInsert: Encodable {
            let id: UUID
            let name: String
            let muscle_group: String
            let category: String
            let is_default: Bool
            let created_by: String
        }

        let newId = UUID()
        let row = ExerciseInsert(
            id: newId,
            name: name,
            muscle_group: muscleGroup,
            category: category,
            is_default: false,
            created_by: userId.atlasId
        )

        do {
            let inserted: [Exercise] = try await supabase
                .from("exercises")
                .insert(row)
                .select()
                .execute()
                .value

            if let exercise = inserted.first {
                exercises.append(exercise)
                exercises.sort { $0.name < $1.name }
                await AtlasSpotlightIndexer.shared.indexExercise(exercise)
                AtlasShortcuts.updateAppShortcutParameters()
                return exercise
            }
            return nil
        } catch {
            AppLogger.data.error("[ExerciseService] createExercise failed: \(error)")
            return nil
        }
    }

    // MARK: - Create Template

    /// Creates a new workout template and appends it to the local cache.
    @discardableResult
    func createTemplate(
        name: String,
        workoutType: String,
        workoutSubtype: String?,
        userId: UUID
    ) async -> WorkoutTemplate? {
        struct TemplateInsert: Encodable {
            let id: UUID
            let user_id: String
            let name: String
            let workout_type: String
            let workout_subtype: String?
        }

        let row = TemplateInsert(
            id: UUID(),
            user_id: userId.atlasId,
            name: name,
            workout_type: workoutType,
            workout_subtype: workoutSubtype
        )

        do {
            let inserted: [WorkoutTemplate] = try await supabase
                .from("workout_templates")
                .insert(row)
                .select()
                .execute()
                .value

            if let template = inserted.first {
                // A reload can bring the new routine before this answer does.
                templates.removeAll { $0.id == template.id }
                templates.insert(template, at: 0)
                return template
            }
            return nil
        } catch {
            AppLogger.data.error("[ExerciseService] createTemplate failed: \(error)")
            return nil
        }
    }

    // MARK: - Add Exercise to Template

    /// Adds an exercise to a template at a given display order with a default set count.
    func addExerciseToTemplate(
        templateId: UUID,
        exerciseId: UUID,
        displayOrder: Int,
        defaultSets: Int
    ) async {
        struct TemplateExerciseInsert: Encodable {
            let id: UUID
            let template_id: UUID
            let exercise_id: UUID
            let display_order: Int
            let default_sets: Int
        }

        let row = TemplateExerciseInsert(
            id: UUID(),
            template_id: templateId,
            exercise_id: exerciseId,
            display_order: displayOrder,
            default_sets: defaultSets
        )

        do {
            try await supabase
                .from("template_exercises")
                .insert(row)
                .execute()
            invalidateTemplateDetailCache(templateId: templateId)
        } catch {
            AppLogger.data.error("[ExerciseService] addExerciseToTemplate failed: \(error)")
        }
    }

    // MARK: - Save a Described Template

    /// Saves a described template with all its exercises, or nothing. Missing exercises join the library first.
    /// Pass the same `id` when trying again, so a save whose answer got lost isn't repeated as a second template.
    @discardableResult
    func saveTemplate(_ parsed: ParsedWorkout, id: UUID = UUID(), userId: UUID) async throws -> WorkoutTemplate {
        struct Row: Encodable {
            let id: UUID
            let user_id: String
            let name: String
            let workout_type: String
            let workout_subtype: String?
        }
        var names = Set<String>(), used = Set<UUID>()
        let named = parsed.exercises.filter { !$0.name.trimmed.isEmpty && names.insert(ExerciseLibrary.key($0.name)).inserted }
        let found = try await ExerciseLibrary(account: userId, client: supabase).exercises(for: named.map {
            .init(name: $0.name, muscle: $0.muscleGroup, category: inferredCategory(for: $0.name, muscleGroup: MuscleGroup.stored($0.muscleGroup)))
        })
        let rows = zip(named, found).filter { used.insert($1.id).inserted }.enumerated().map { index, entry in
            let sets = max(1, min(6, max(entry.0.sets.map(\.setNumber).max() ?? 0, entry.0.sets.count, 3)))
            return TemplateExercise(id: SharedItems.id(id.atlasId, userId, "\(index)"), template_id: id, exercise_id: entry.1.id,
                                    display_order: index + 1, default_sets: sets)
        }
        let title = parsed.title.trimmed
        let template: WorkoutTemplate = try await supabase.from("workout_templates").upsert(
            Row(id: id, user_id: userId.atlasId, name: title.isEmpty ? "New routine" : title,
                workout_type: parsed.workoutType, workout_subtype: parsed.workoutSubtype), onConflict: "id"
        ).select().single().execute().value
        do {
            try await supabase.from("template_exercises").delete().eq("template_id", value: id).execute()
            if !rows.isEmpty { try await supabase.from("template_exercises").upsert(rows, onConflict: "id").execute() }
        } catch {
            _ = try? await supabase.from("workout_templates").delete().eq("id", value: id).execute()
            throw error
        }
        templates.removeAll { $0.id == id }
        templates.insert(template, at: 0)
        templateCounts[id] = rows.count
        invalidateTemplateDetailCache(templateId: id)
        await adopt(found)
        return template
    }

    /// Shows exercises that another save has just created, without loading the library again.
    func adopt(_ found: [Exercise]) async {
        // An empty list hasn't loaded yet, and one entry would make it look complete.
        let new = exercises.isEmpty ? [] : found.filter { item in !exercises.contains { $0.id == item.id } }
        guard !new.isEmpty else { return }
        exercises = (exercises + new).sorted { $0.name < $1.name }
        for exercise in new { await AtlasSpotlightIndexer.shared.indexExercise(exercise) }
        AtlasShortcuts.updateAppShortcutParameters()
    }

    func createLiftTemplateFromParsed(_ parsed: ParsedWorkout, userId: UUID) async -> WorkoutTemplate? {
        do {
            return try await saveTemplate(parsed, userId: userId)
        } catch {
            AppLogger.data.error("[ExerciseService] saveTemplate failed: \(error)")
            return nil
        }
    }

    // MARK: - Remove Exercise from Template

    /// Removes a template_exercise row by its own ID.
    func removeExerciseFromTemplate(templateExerciseId: UUID) async {
        do {
            try await supabase
                .from("template_exercises")
                .delete()
                .eq("id", value: templateExerciseId.uuidString)
                .execute()
        } catch {
            AppLogger.data.error("[ExerciseService] removeExerciseFromTemplate failed: \(error)")
        }
    }

    // MARK: - Delete Template

    /// Deletes a template (cascade will remove template_exercises if configured in DB).
    func deleteTemplate(templateId: UUID) async {
        do {
            try await supabase
                .from("workout_templates")
                .delete()
                .eq("id", value: templateId.uuidString)
                .execute()
            templates.removeAll { $0.id == templateId }
            templateDetailCache.removeValue(forKey: templateId)
        } catch {
            AppLogger.data.error("[ExerciseService] deleteTemplate failed: \(error)")
        }
    }

    // MARK: - Helpers

    private func inferredCategory(for exerciseName: String, muscleGroup: String) -> String {
        let lower = exerciseName.lowercased()
        if lower.contains("row")
            || lower.contains("press")
            || lower.contains("squat")
            || lower.contains("deadlift")
            || lower.contains("pull up")
            || lower.contains("chin up")
            || lower.contains("clean")
            || lower.contains("snatch")
            || lower.contains("lunge") {
            return "compound"
        }
        if muscleGroup == "full_body" { return "compound" }
        return "isolation"
    }

    // MARK: - Update Template Name

    /// Updates a template's name in both Supabase and the local cache.
    func updateTemplateName(templateId: UUID, name: String) async {
        struct NamePatch: Encodable {
            let name: String
        }

        do {
            try await supabase
                .from("workout_templates")
                .update(NamePatch(name: name))
                .eq("id", value: templateId.uuidString)
                .execute()

            if let idx = templates.firstIndex(where: { $0.id == templateId }) {
                let old = templates[idx]
                templates[idx] = WorkoutTemplate(
                    id: old.id,
                    user_id: old.user_id,
                    name: name,
                    workout_type: old.workout_type,
                    workout_subtype: old.workout_subtype,
                    created_at: old.created_at,
                    updated_at: Date().formatted(.iso8601)
                )
            }
            invalidateTemplateDetailCache(templateId: templateId)
        } catch {
            AppLogger.data.error("[ExerciseService] updateTemplateName failed: \(error)")
        }
    }

    // MARK: - Last Workout Memory

    /// Returns the best "memory" for a given workout subtype.
    ///
    /// Priority:
    ///   1. If the user has a template whose workout_subtype matches → return that template's detail.
    ///   2. Otherwise, find the most recent workout with that subtype → reconstruct a pseudo-TemplateDetail
    ///      from the workout_sets (joined with exercises) logged during that session.
    func lastWorkoutMemory(userId: UUID, workoutSubtype: String) async -> TemplateDetail? {
        let userIdValue = userId.atlasId
        SupabaseService.shared.logUserScopedQuery(table: "workout_templates", userId: userIdValue)
        // --- 1. Check for a matching template first ---
        do {
            let matchingTemplates: [WorkoutTemplate] = try await supabase
                .from("workout_templates")
                .select()
                .eq("user_id", value: userIdValue)
                .eq("workout_subtype", value: workoutSubtype)
                .order("created_at", ascending: false)
                .limit(1)
                .execute()
                .value

            if let template = matchingTemplates.first {
                return await loadTemplateDetail(templateId: template.id)
            }
        } catch {
            AppLogger.data.error("[ExerciseService] lastWorkoutMemory template lookup failed: \(error)")
        }

        // --- 2. Fall back: find most recent workout with this subtype ---
        struct WorkoutLookup: Decodable {
            let id: UUID
            let user_id: UUID
            let workout_type: String
            let workout_subtype: String?
            let started_at: String
            let ended_at: String?
        }

        do {
            let workouts: [WorkoutLookup] = try await supabase
                .from("workouts")
                .select("id, user_id, workout_type, workout_subtype, started_at, ended_at")
                .eq("user_id", value: userIdValue)
                .eq("workout_subtype", value: workoutSubtype)
                .order("started_at", ascending: false)
                .limit(1)
                .execute()
                .value

            guard let recentWorkout = workouts.first else { return nil }

            // --- 3. Fetch workout_sets for that workout, joined with exercise info ---
            struct WorkoutSetRow: Decodable {
                let id: UUID
                let workout_id: UUID
                let exercise_id: UUID
                let set_number: Int
                let reps: Int?
                let weight_kg: Double?
            }

            let sets: [WorkoutSetRow] = try await supabase
                .from("workout_sets")
                .select("id, workout_id, exercise_id, set_number, reps, weight_kg")
                .eq("workout_id", value: recentWorkout.id.uuidString)
                .order("set_number", ascending: true)
                .execute()
                .value

            guard !sets.isEmpty else { return nil }

            // Deduplicate exercise IDs while preserving first-seen order
            var seenExerciseIds = Set<UUID>()
            let orderedExerciseIds: [UUID] = sets.compactMap { set in
                guard !seenExerciseIds.contains(set.exercise_id) else { return nil }
                seenExerciseIds.insert(set.exercise_id)
                return set.exercise_id
            }

            // --- 4. Fetch exercise details ---
            let exerciseRows: [Exercise] = try await supabase
                .from("exercises")
                .select()
                .in("id", values: orderedExerciseIds.map { $0.uuidString })
                .execute()
                .value

            let exerciseMap = Dictionary(exerciseRows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

            // --- 5. Build a synthetic WorkoutTemplate + TemplateExercise list ---
            let syntheticTemplate = WorkoutTemplate(
                id: recentWorkout.id,
                user_id: recentWorkout.user_id,
                name: workoutSubtype
                    .split(separator: "_")
                    .map { $0.prefix(1).uppercased() + $0.dropFirst() }
                    .joined(separator: " "),
                workout_type: recentWorkout.workout_type,
                workout_subtype: recentWorkout.workout_subtype,
                created_at: recentWorkout.started_at,
                updated_at: recentWorkout.started_at
            )

            // Count sets per exercise to compute default_sets
            var setCountPerExercise: [UUID: Int] = [:]
            for set in sets {
                setCountPerExercise[set.exercise_id, default: 0] += 1
            }

            let pairs: [(templateExercise: TemplateExercise, exercise: Exercise)] = orderedExerciseIds
                .enumerated()
                .compactMap { (index, exerciseId) in
                    guard let exercise = exerciseMap[exerciseId] else { return nil }
                    let syntheticTE = TemplateExercise(
                        id: UUID(),
                        template_id: recentWorkout.id,
                        exercise_id: exerciseId,
                        display_order: index,
                        default_sets: setCountPerExercise[exerciseId] ?? 3
                    )
                    return (templateExercise: syntheticTE, exercise: exercise)
                }

            return TemplateDetail(template: syntheticTemplate, exercises: pairs)

        } catch {
            AppLogger.data.error("[ExerciseService] lastWorkoutMemory fallback failed: \(error)")
            return nil
        }
    }
}
