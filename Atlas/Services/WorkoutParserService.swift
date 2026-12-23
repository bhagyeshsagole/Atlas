import OSLog
import Foundation
import Supabase

// MARK: - Parsed Workout Models

struct ParsedSet: Identifiable, Codable, Equatable {
    let id: UUID
    var setNumber: Int
    var weightKg: Double?
    var weightLb: Double?
    var reps: Int?
    var isBodyweight: Bool
    var holdDurationSeconds: Int?
    /// From a saved set. Editing a workout keeps them.
    var isWarmup: Bool?
    var isEachHand: Bool?

    init(id: UUID = UUID(), setNumber: Int, weightKg: Double? = nil, weightLb: Double? = nil,
         reps: Int? = nil, isBodyweight: Bool = false, holdDurationSeconds: Int? = nil) {
        self.id = id
        self.setNumber = setNumber
        self.weightKg = weightKg
        self.weightLb = weightLb
        self.reps = reps
        self.isBodyweight = isBodyweight
        self.holdDurationSeconds = holdDurationSeconds
    }

    var displayWeight: String {
        if isBodyweight { return "BW" }
        if let lb = weightLb { return lb.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(lb)) lb" : "\(String(format: "%.1f", lb)) lb" }
        if let kg = weightKg { return kg.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(kg)) kg" : "\(String(format: "%.1f", kg)) kg" }
        return ""
    }

    var displayDuration: String {
        guard let secs = holdDurationSeconds else { return "" }
        return secs >= 60 ? "\(secs / 60)m \(secs % 60)s" : "\(secs)s"
    }
}

struct ParsedExercise: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    var muscleGroup: String
    var sets: [ParsedSet]

    init(id: UUID = UUID(), name: String, muscleGroup: String, sets: [ParsedSet]) {
        self.id = id
        self.name = name
        self.muscleGroup = muscleGroup
        self.sets = sets
    }
}

struct ParsedWorkout {
    var title: String
    var workoutType: String
    var workoutSubtype: String?
    var exercises: [ParsedExercise]
}

// MARK: - WorkoutParserService

@MainActor
@Observable
final class WorkoutParserService {

    static let shared = WorkoutParserService()

    init(supabase: SupabaseClient = SupabaseService.shared.client, claudeProxy: ClaudeProxyClient = .shared) {
        self.supabase = supabase
        self.claudeProxy = claudeProxy
    }

    var isParsing: Bool = false
    var isSaving: Bool = false

    private let supabase: SupabaseClient
    private let claudeProxy: ClaudeProxyClient

    // MARK: - Parse via Claude API

    func parseWorkoutText(_ text: String) async -> ParsedWorkout? {
        isParsing = true
        defer { isParsing = false }

        let systemPrompt = """
        You are a workout data parser. The user will paste workout notes in various formats. \
        Parse them into structured JSON. Handle formats like 'S1: 100kg × 8', 'BW × 10' (bodyweight), \
        '50 lb × 12', '104.3 kg | 230 lb × 8', etc. 'S1:', 'S2:' etc indicate set numbers. \
        Exercise names can be anything — infer the muscle_group (chest/back/shoulders/biceps/triceps/quads/hamstrings/glutes/calves/core/full_body). \
        Return ONLY valid JSON, no markdown backticks, no preamble:
        {"title":"Workout Title","workout_type":"lift","workout_subtype":"pull","exercises":[{"name":"Pull-ups","muscle_group":"back","sets":[{"set_number":1,"weight_kg":0,"weight_lb":0,"reps":8,"is_bodyweight":true}]}]}
        """

        let request = ClaudeProxyTextRequest(
            model: ClaudeModel.coach,
            max_tokens: 4_096,
            system: systemPrompt,
            messages: [ClaudeProxyMessage(role: "user", content: text)]
        )

        do {
            guard let text = try AssistantReply.text(in: await claudeProxy.invoke(request)) else { return nil }
            return AssistantReply.workout(in: text)
        } catch {
            AppLogger.ai.error("[Parser] Request failed: \(ClaudeProxyError.summary(of: error), privacy: .public)")
            ErrorMonitoring.capture(error, feature: "ai", operation: "parse_workout")
            return nil
        }
    }

    // MARK: - Parse Lift Template Prompt

    /// Parses a natural-language prompt into a complete lift template structure.
    /// Strict behavior:
    /// - If user says exact/only/no extras, model must only include requested exercises.
    /// - For vague prompts, model should generate a high-quality, practical lift session.
    func parseLiftTemplatePrompt(_ prompt: String) async -> ParsedWorkout? {
        isParsing = true
        defer { isParsing = false }

        let systemPrompt = """
        You generate strength-training workout templates from user text.

        Output ONLY valid JSON (no markdown):
        {
          "title":"Push Day",
          "workout_type":"lift",
          "workout_subtype":"push",
          "strict_mode":false,
          "exercises":[
            {
              "name":"Barbell Bench Press",
              "muscle_group":"chest",
              "sets":[
                {"set_number":1,"reps":8,"is_bodyweight":false},
                {"set_number":2,"reps":8,"is_bodyweight":false},
                {"set_number":3,"reps":6,"is_bodyweight":false}
              ]
            }
          ]
        }

        Rules:
        - workout_type must always be "lift".
        - Keep 3-8 exercises.
        - Every exercise must include at least 2-4 sets with set_number starting at 1.
        - For bodyweight moves, set is_bodyweight=true and leave weights null/omitted.
        - Infer muscle_group using: chest/back/shoulders/biceps/triceps/quads/hamstrings/glutes/calves/core/full_body.
        - If user gives an explicit exact list (or says only/exact/no extras), strict_mode=true and DO NOT add extra exercises.
        - If prompt is vague, strict_mode=false and generate a sensible complete workout.
        """

        let request = ClaudeProxyTextRequest(
            model: ClaudeModel.coach,
            max_tokens: 4_096,
            system: systemPrompt,
            messages: [ClaudeProxyMessage(role: "user", content: prompt)]
        )

        do {
            guard let text = try AssistantReply.text(in: await claudeProxy.invoke(request)) else { return nil }
            guard var parsed = AssistantReply.workout(in: text) else { return nil }
            parsed.workoutType = "lift"
            parsed.exercises = parsed.exercises.filter { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            guard !parsed.exercises.isEmpty else { return nil }

            return enforceStrictExerciseModeIfNeeded(parsed: parsed, prompt: prompt)
        } catch {
            AppLogger.ai.error("[TemplateParser] Request failed: \(ClaudeProxyError.summary(of: error), privacy: .public)")
            ErrorMonitoring.capture(error, feature: "ai", operation: "parse_workout")
            return nil
        }
    }

    // MARK: - Parse Stretch Template Prompt

    func parseStretchTemplatePrompt(_ prompt: String) async -> ParsedWorkout? {
        isParsing = true
        defer { isParsing = false }

        let systemPrompt = """
        You are a mobility and stretching coach. Your job is to generate a complete, well-structured stretching or mobility workout from the user's description — even if it is very brief or vague.

        Output ONLY valid JSON (no markdown):
        {
          "title":"Morning Mobility",
          "workout_type":"stretch",
          "workout_subtype":null,
          "exercises":[
            {
              "name":"Hip Flexor Stretch",
              "muscle_group":"quads",
              "sets":[
                {"set_number":1,"hold_duration_seconds":45,"side":"left"},
                {"set_number":2,"hold_duration_seconds":45,"side":"right"}
              ]
            }
          ]
        }

        Rules:
        - workout_type must always be "stretch".
        - ALWAYS generate a complete routine of 5–8 exercises. Never output fewer than 5.
        - If the user gives specific exercises, include all of them first, then add complementary exercises to reach 5–8 total.
        - If the user gives only a vague theme (e.g. "hip mobility", "morning stretch", "mobility", "yoga", "posture", "recovery"), invent a full, sensible routine of 5–8 exercises appropriate for that theme. Do not refuse or ask for more detail.
        - INCLUDE EVERY exercise mentioned — never skip any, even if no time is given.
        - Parse time cues: "45s", "45 seconds", "1 min", "0:30", "2x30s" → hold_duration_seconds (integer seconds).
        - For rep-based exercises (e.g. "2x12", "1x10 slow") with no time: multiply reps × 3 → seconds (e.g. 12 reps → 36s, round to nearest 5). Minimum 15s.
        - If no duration and no reps given, default hold_duration_seconds to 30.
        - Set count comes from "NxM" notation. Default to 1 set if unspecified.
        - If a stretch is per side, produce separate sets for "left" and "right" sides.
        - If bilateral or unclear, set side to "both".
        - Infer muscle_group from the stretch target area (e.g. hip flexor → "quads", shoulder → "shoulders").
        - Every set must have hold_duration_seconds — never omit it.
        - Give the workout a descriptive, friendly title based on the theme.
        """

        let request = ClaudeProxyTextRequest(
            model: ClaudeModel.coach,
            max_tokens: 4_096,
            system: systemPrompt,
            messages: [ClaudeProxyMessage(role: "user", content: prompt)]
        )

        do {
            guard let text = try AssistantReply.text(in: await claudeProxy.invoke(request)) else { return nil }
            guard var parsed = AssistantReply.workout(in: text) else { return nil }
            parsed.workoutType = "stretch"
            parsed.exercises = parsed.exercises.filter { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            guard !parsed.exercises.isEmpty else { return nil }
            return parsed
        } catch {
            AppLogger.ai.error("[StretchParser] Request failed: \(ClaudeProxyError.summary(of: error), privacy: .public)")
            ErrorMonitoring.capture(error, feature: "ai", operation: "parse_workout")
            return nil
        }
    }

    private func enforceStrictExerciseModeIfNeeded(parsed: ParsedWorkout, prompt: String) -> ParsedWorkout {
        let lowerPrompt = prompt.lowercased()
        let strictHints = [
            "exact", "exactly", "only", "strict",
            "don't add", "do not add", "no extras", "no extra"
        ]
        let isStrictPrompt = strictHints.contains { lowerPrompt.contains($0) }
        guard isStrictPrompt else { return parsed }

        let filteredExercises = parsed.exercises.filter { exercise in
            isExerciseMentioned(exercise.name, inPrompt: lowerPrompt)
        }
        guard !filteredExercises.isEmpty else { return parsed }

        var out = parsed
        out.exercises = filteredExercises
        return out
    }

    private func isExerciseMentioned(_ exerciseName: String, inPrompt prompt: String) -> Bool {
        let normalizedName = exerciseName
            .lowercased()
            .replacingOccurrences(of: "[^a-z0-9 ]", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedName.isEmpty else { return false }

        if prompt.contains(normalizedName) { return true }

        let words = normalizedName.split(separator: " ").map(String.init).filter { $0.count > 2 }
        guard !words.isEmpty else { return false }
        let hitCount = words.reduce(into: 0) { count, word in
            if prompt.contains(word) { count += 1 }
        }
        return hitCount >= max(1, min(2, words.count))
    }

    // MARK: - Save Parsed Workout to Supabase

    /// Creates or finds exercises, inserts a workout record (linked to HK), and inserts all sets.
    func saveParsedWorkout(
        _ parsed: ParsedWorkout,
        userId: UUID,
        hkWorkout: WorkoutFeedItem
    ) async throws {
        isSaving = true
        defer { isSaving = false }

        let library = ExerciseLibrary(account: userId, client: supabase)
        let exercises = try await library.ids(for: parsed.exercises.map {
            .init(name: $0.name, muscle: $0.muscleGroup, category: $0.muscleGroup == "full_body" ? "compound" : "isolation")
        })
        let details = WorkoutDetails(account: userId, client: supabase)
        // A workout logged in Atlas keeps its own row. Only one from Health may need a new row.
        let workoutId = hkWorkout.source == .atlas ? hkWorkout.id : try await details.saved(for: hkWorkout)
        try await update(workoutId, to: parsed, timedBy: hkWorkout, userId: userId)
        let now = Date()
        let rows = zip(exercises, parsed.exercises).flatMap { exercise, parsed in parsed.sets.map { (exercise, $0) } }
            .enumerated().map { position, row in SetRow(row.1, of: row.0, in: workoutId, at: SetTime.at(position, from: now)) }
        try await details.replaceSets(of: workoutId, with: rows)
        AppLogger.ai.info("[Parser] Saved \(rows.count) sets for \(exercises.count) exercises")
    }

    private struct SetRow: Encodable {
        let id = UUID()
        let workout_id: UUID
        let exercise_id: UUID
        let set_number: Int
        let weight_lb: Double?
        let weight_kg: Double?
        let reps: Int?
        let is_warmup: Bool
        let is_each_hand: Bool
        let created_at: Date

        init(_ set: ParsedSet, of exercise: UUID, in workout: UUID, at time: Date) {
            workout_id = workout
            exercise_id = exercise
            set_number = set.setNumber
            weight_lb = set.weightLb ?? set.weightKg.map(WeightConversion.lb(fromKg:))
            weight_kg = set.weightKg ?? set.weightLb.map(WeightConversion.kg(fromLb:))
            reps = set.reps
            is_warmup = set.isWarmup ?? false
            is_each_hand = set.isEachHand ?? false
            created_at = time
        }
    }

    private func update(_ workout: UUID, to parsed: ParsedWorkout, timedBy source: WorkoutFeedItem, userId: UUID) async throws {
        struct Row: Decodable { let id: UUID }
        struct Patch: Encodable {
            let workout_type: String
            let workout_subtype: OrNull<String>
            let title: String
            let started_at: String
            let ended_at: String?
            let duration_seconds: Int?
        }
        let changed: [Row] = try await supabase.from("workouts").update(Patch(
            workout_type: parsed.workoutType, workout_subtype: OrNull(parsed.workoutSubtype), title: parsed.title,
            started_at: source.startedAt.formatted(.iso8601), ended_at: source.endedAt?.formatted(.iso8601),
            duration_seconds: source.durationSeconds
        ))
        .eq("id", value: workout).eq("user_id", value: userId.atlasId)
        .select("id").execute().value
        if changed.isEmpty { throw WorkoutDetails.Failure.notFound }
    }

    // MARK: - Delete Context

    func deleteContext(workoutId: UUID, userId: UUID) async throws {
        let userIdValue = userId.atlasId
        SupabaseService.shared.logUserScopedQuery(table: "workouts", userId: userIdValue)
        // The database removes the sets and the run with it.
        try await supabase
            .from("workouts")
            .delete()
            .eq("id", value: workoutId.uuidString)
            .eq("user_id", value: userIdValue)
            .execute()

        AppLogger.ai.info("[Parser] Deleted context for workout \(workoutId, privacy: .private(mask: .hash))")
    }

    // MARK: - Fetch Atlas context for a HK workout

    /// Nil when nothing is saved for it, and also when loading failed. A list without its sets would be
    /// saved over the real ones.
    func fetchContext(forHKId hkId: UUID, userId: UUID) async -> AtlasWorkoutContext? {
        do {
            guard let workout = try await WorkoutDetails(account: userId, client: supabase).workout(health: hkId) else { return nil }
            return AtlasWorkoutContext(
                workoutId: workout.id,
                title: workout.title ?? "Workout",
                workoutType: workout.workout_type,
                workoutSubtype: workout.workout_subtype,
                exercises: workout.exercises.map { exercise in
                    ParsedExercise(name: exercise.name, muscleGroup: exercise.muscle ?? MuscleGroup.fullBody.rawValue, sets: exercise.sets.map { row in
                        var set = ParsedSet(
                            setNumber: row.set_number, weightKg: row.weight_kg ?? row.weight_lb.map(WeightConversion.kg(fromLb:)),
                            weightLb: row.pounds, reps: row.reps, isBodyweight: row.pounds == nil
                        )
                        set.isWarmup = row.is_warmup
                        set.isEachHand = row.is_each_hand
                        return set
                    })
                }
            )
        } catch {
            AppLogger.ai.error("[Parser] fetchContext failed: \(error)")
            return nil
        }
    }
}

// MARK: - AtlasWorkoutContext
// Represents existing Atlas exercise data attached to a HK workout.

struct AtlasWorkoutContext {
    let workoutId: UUID
    var title: String
    var workoutType: String
    var workoutSubtype: String?
    var exercises: [ParsedExercise]
}
