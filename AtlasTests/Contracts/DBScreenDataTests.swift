import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-111 to F-170 template, workout and goal screens", .localDatabase)
struct DBScreenDataTests {
    private func library(_ person: LocalDatabase.Person, _ count: Int) async throws -> [Exercise] {
        try await person.client.from("exercises").select().eq("is_default", value: true).order("name").limit(count).execute().value
    }

    @Test("Template changes are complete, ordered and visible at once")
    func templates() async throws {
        let athlete = try await LocalDatabase.person()
        let service = ExerciseService(supabase: athlete.client), exercises = try await library(athlete, 4)
        let row = try await athlete.client.add("workout_templates", ["user_id": athlete.key, "name": "Push", "workout_type": "lift"])
        let id = try #require(row["id"]?.stringValue.flatMap(UUID.init(uuidString:)))
        func names() async throws -> [String] { try await service.template(id)?.exercises.map(\.exercise.name) ?? [] }

        for exercise in exercises.prefix(3) { try await service.add(exercise.id, to: id) }
        try await service.remove(#require(try await service.template(id)).exercises[0].templateExercise)
        try await service.add(exercises[3].id, to: id, sets: 5)
        #expect(try await names() == [1, 2, 3].map { exercises[$0].name })
        let before = try #require(try await service.template(id))
        #expect(before.exercises.map(\.templateExercise.display_order) == [2, 3, 4] && before.exercises[2].templateExercise.default_sets == 5)

        try await service.reorder(before.exercises.map(\.templateExercise).reversed(), in: id)
        #expect(try await names() == [3, 2, 1].map { exercises[$0].name })
        await service.loadTemplates(userId: athlete.id)
        try await service.rename(id, to: "  Push day ")
        #expect(try await service.template(id)?.template.name == "Push day")
        #expect(service.templates.map(\.name) == ["Push day"])
        try await service.add(exercises[1].id, to: id)
        try await service.remove(exercise: exercises[1].id, from: id)
        #expect(try await names() == [3, 2].map { exercises[$0].name })
        try await service.delete(id)
        #expect(try await service.template(id) == nil)
        await #expect(throws: ExerciseService.TemplateFailure.self) { try await service.rename(id, to: "Gone") }
    }

    @Test("A workout opens with everything it holds, for its owner only")
    func workout() async throws {
        let circle = try await Circle(), athlete = circle.athlete
        let details = WorkoutDetails(account: athlete.id, client: athlete.client)
        let run = try await athlete.client.add("workouts", ["user_id": athlete.key, "workout_type": "run", "started_at": "2026-12-01T10:00:00Z"])
        let id = try #require(run["id"]?.stringValue.flatMap(UUID.init(uuidString:)))
        try await athlete.client.add("run_details", ["workout_id": run["id"]!, "distance_km": 5.2, "avg_heart_rate": 151])
        #expect(try await details.workout(id)?.run?.avgHeartRate == 151)
        #expect(try await WorkoutDetails(account: circle.friend.id, client: circle.friend.client).workout(id) == nil)
        try await details.rename(id, to: " Easy run ")
        #expect(try await details.workout(id)?.title == "Easy run")
        await #expect(throws: WorkoutDetails.Failure.self) {
            try await WorkoutDetails(account: circle.friend.id, client: circle.friend.client).rename(id, to: "Mine now")
        }
        let day = try #require(try await details.workout(id)?.startedAt)
        #expect(try await details.day(day).map(\.id) == [id])
        #expect(try await details.day(day + 3 * 86_400).isEmpty)
    }

    @Test("A Health workout has one saved workout, whatever case its ID was stored in")
    func health() async throws {
        let athlete = try await LocalDatabase.person()
        let details = WorkoutDetails(account: athlete.id, client: athlete.client)
        let item = WorkoutFeedItem(id: UUID(), workoutType: "lift", workoutSubtype: nil, title: "Strength", startedAt: .now - 3_600,
                                   endedAt: nil, durationSeconds: 1_800, caloriesBurned: nil, source: .healthKit,
                                   runStats: nil, liftStats: nil, notes: nil, appleHealthId: nil)
        async let first = details.saved(for: item)
        async let second = details.saved(for: item)
        let ids = try await [first, second, details.saved(for: item)]
        #expect(Set(ids).count == 1)
        #expect(try await details.workout(ids[0])?.duration_seconds == 1_800)
        try await athlete.client.from("workouts").update(["apple_health_id": item.id.uuidString]).eq("id", value: ids[0]).execute()
        #expect(try await details.saved(for: item) == ids[0])
    }

    @Test("A described workout replaces the sets of its Health workout, in order, and creates an exercise once")
    func described() async throws {
        let athlete = try await LocalDatabase.person()
        let parser = WorkoutParserService(supabase: athlete.client)
        let item = WorkoutFeedItem(id: UUID(), workoutType: "other", workoutSubtype: nil, title: "Strength", startedAt: .now - 3_600,
                                   endedAt: nil, durationSeconds: 1_800, caloriesBurned: nil, source: .healthKit,
                                   runStats: nil, liftStats: nil, notes: nil, appleHealthId: nil)
        var parsed = ParsedWorkout(title: "Pull", workoutType: "lift", workoutSubtype: nil, exercises: [
            ParsedExercise(name: "Zercher Shrug", muscleGroup: "back", sets: [ParsedSet(setNumber: 1, weightLb: 95, reps: 10), ParsedSet(setNumber: 2, weightKg: 60, reps: 8)]),
            ParsedExercise(name: "bench press", muscleGroup: "chest", sets: [ParsedSet(setNumber: 1, weightLb: 135, reps: 5)])
        ])
        parsed.exercises[0].sets[0].isWarmup = true
        try await parser.saveParsedWorkout(parsed, userId: athlete.id, hkWorkout: item)
        let context = try #require(await parser.fetchContext(forHKId: item.id, userId: athlete.id))
        #expect(context.exercises.map(\.name) == ["Zercher Shrug", "Bench Press"] && context.title == "Pull")
        #expect(context.exercises[0].sets.map(\.isWarmup) == [true, false] && abs((context.exercises[0].sets[1].weightLb ?? 0) - 132.3) < 0.1)

        parsed.exercises = context.exercises
        parsed.exercises[1].sets[0].reps = 6
        try await parser.saveParsedWorkout(parsed, userId: athlete.id, hkWorkout: item)
        let again = try #require(await parser.fetchContext(forHKId: item.id, userId: athlete.id))
        #expect(again.workoutId == context.workoutId && again.exercises.map(\.sets.count) == [2, 1])
        #expect(again.exercises[1].sets[0].reps == 6 && again.exercises[0].sets[0].isWarmup == true)
        let own: [Row] = try await athlete.client.from("exercises").select().eq("created_by", value: athlete.id).execute().value
        #expect(own.count == 1)
    }

    @Test("Deleting a workout removes what it holds, and a friend can't delete it")
    func delete() async throws {
        let circle = try await Circle(), athlete = circle.athlete
        let workout = try await athlete.client.add("workouts", ["user_id": athlete.key, "workout_type": "lift", "started_at": "2026-12-01T10:00:00Z"])
        let id = try #require(workout["id"]?.stringValue.flatMap(UUID.init(uuidString:)))
        try await athlete.client.add("workout_sets", ["workout_id": workout["id"]!, "exercise_id": .string(try await athlete.client.defaultExercise()), "set_number": 1, "reps": 5])
        func sets() async throws -> [Row] { try await athlete.client.from("workout_sets").select().eq("workout_id", value: id).execute().value }
        try await WorkoutFeedService(supabase: circle.friend.client).deleteWorkout(workoutId: id, userId: circle.friend.id)
        #expect(try await sets().count == 1)
        try await WorkoutFeedService(supabase: athlete.client).deleteWorkout(workoutId: id, userId: athlete.id)
        #expect(try await sets().isEmpty)
    }

    @Test("History finds a session behind many others, and a friend's sessions stay out")
    func history() async throws {
        let circle = try await Circle(), athlete = circle.athlete
        let exercises = try await library(athlete, 2), start = Date.now
        func train(_ person: LocalDatabase.Person, _ daysAgo: Int, _ exercise: Exercise, _ sets: [(Int, Int)]) async throws {
            let workout = try await person.client.add("workouts", ["user_id": person.key, "workout_type": "lift", "started_at": .string((start - Double(daysAgo) * 86_400).formatted(.iso8601))])
            try await person.client.from("workout_sets").insert(sets.enumerated().map { index, set -> Row in
                ["workout_id": workout["id"]!, "exercise_id": .string(exercise.id.atlasId), "set_number": .integer(index + 1),
                 "weight_lb": .integer(set.0), "reps": .integer(set.1), "is_warmup": .bool(set.1 > 8)]
            }).execute()
        }
        try await train(athlete, 200, exercises[1], [(95, 5)])
        for day in 1...17 { try await train(athlete, day, exercises[0], [(500, 10), (200 - day * 5, 5), (100, 8)]) }
        try await train(circle.friend, 0, exercises[0], [(900, 5)])

        let history = SetHistory(account: athlete.id, client: athlete.client)
        // Fourteen rows hold four whole sessions of the first exercise and part of the fifth.
        let short = try await history.sessions(of: exercises.map(\.id), limit: 5, page: 14)
        #expect(short[exercises[0].id]?.map(\.sets.count) == [3, 3, 3, 3, 3] && short[exercises[1].id]?.count == 1)
        let found = try await history.sessions(of: exercises.map(\.id) + [UUID()], limit: 5)
        let common = try #require(found[exercises[0].id])
        #expect(found.count == 3 && common.count == 5 && common[0].top?.pounds == 195 && common[0].sets.count == 3)
        #expect(LoadAdvice(common) == .heavier(from: 195))
        #expect(found[exercises[1].id]?.first?.top?.pounds == 95)

        let logger = WorkoutLoggerService(name: "Push", workoutType: "lift", supabase: athlete.client)
        await logger.prefetchExerciseHistory(userId: athlete.id, exerciseIds: exercises.map(\.id))
        #expect(logger.history[exercises[1].id]?.count == 1 && logger.sessionTipCache[exercises[0].id]?.isPositive == true)
    }

    @Test("Goals are read by kind and exercise, for their owner only")
    func goals() async throws {
        let circle = try await Circle(), athlete = circle.athlete
        let exercise = try await athlete.client.defaultExercise()
        try await athlete.client.add("pr_goals", ["user_id": athlete.key, "exercise_id": .string(exercise), "target_weight_lb": 225, "target_reps": 5,
                                                  "starting_weight_lb": 100, "started_at": "2026-06-01T00:00:00Z"])
        try await athlete.client.add("run_goals", ["user_id": athlete.key, "goal_type": "distance", "target_distance_km": 20])
        let goals = Goals(account: athlete.id, client: athlete.client)
        #expect(try await goals.lifting().values.map(\.target_weight_lb) == [225])
        #expect(try await goals.running()[.distance]?.targetDistanceKm == 20)
        #expect(try await Goals(account: circle.friend.id, client: circle.friend.client).lifting().isEmpty)
    }

    @Test("F-077 and F-078: seven local days of meals and workouts, today still open")
    func sevenDays() async throws {
        let circle = try await Circle(), athlete = circle.athlete, calendar = Calendar.current, today = calendar.startOfDay(for: .now)
        func noon(_ daysAgo: Int) throws -> Date {
            try #require(calendar.date(byAdding: .day, value: -daysAgo, to: today)).addingTimeInterval(12 * 3_600)
        }
        for (daysAgo, calories, protein) in [(0, 300, 20.0), (1, 2_300, 140), (2, 2_100, 60), (6, 900, 40), (7, 2_100, 170)] {
            try await athlete.client.add("food_logs", ["user_id": athlete.key, "meal_type": "lunch", "description": "Rice", "calories": .integer(calories),
                                                       "protein_g": .double(protein), "logged_at": .string(try noon(daysAgo).formatted(.iso8601))])
        }
        for daysAgo in [6, 7] {
            try await athlete.client.add("workouts", ["user_id": athlete.key, "workout_type": "run", "started_at": .string(try noon(daysAgo).formatted(.iso8601))])
        }
        try await circle.friend.client.add("workouts", ["user_id": circle.friend.key, "workout_type": "run", "started_at": .string(try noon(1).formatted(.iso8601))])

        let home = HomeViewModel(supabase: athlete.client)
        home.nutritionService = NutritionService(supabase: athlete.client, health: nil)
        let days = try await home.loadLast7DaysNutrition(userId: athlete.id)
        #expect(days.count == 7)
        let shown = try [0, 1, 2, 3, 6].map { days[calendar.startOfDay(for: try noon($0))] }
        #expect(shown == [.inProgress, .green, .yellow, .noData, .red])
        let workouts = try await home.loadLast7DaysWorkouts(userId: athlete.id)
        #expect(workouts.map(\.user_id) == [athlete.id])
        #expect(workouts.first.flatMap { Timestamp.date($0.started_at) } == (try noon(6)))
    }
}
