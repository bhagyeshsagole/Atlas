import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-084, F-231, F-391 to F-397 a long history", .localDatabase)
struct DBLongHistoryTests {
    /// 70 workouts with 20 sets each. The server returns at most 1,000 rows for one request.
    private func train(_ person: LocalDatabase.Person, exercise: String, weight: Int = 100) async throws {
        let ids = (0..<70).map { _ in UUID().atlasId }
        let start = Date.now
        try await person.client.from("workouts").insert(ids.enumerated().map { index, id -> Row in
            ["id": .string(id), "user_id": person.key, "workout_type": "lift",
             "started_at": .string(start.addingTimeInterval(TimeInterval(-index - 1) * 86_400).formatted(.iso8601))]
        }).execute()
        for half in [ids.prefix(35), ids.suffix(35)] {
            try await person.client.from("workout_sets").insert(half.flatMap { id in
                (1...20).map { set -> Row in
                    ["workout_id": .string(id), "exercise_id": .string(exercise), "set_number": .integer(set),
                     "weight_lb": .integer(id == ids[69] && set == 7 ? weight + 100 : weight), "reps": 5, "is_warmup": .bool(set == 1)]
                }
            }).execute()
        }
    }

    @Test("Progress, the feed and Siri read every set, and a friend's sets stay out")
    func everything() async throws {
        let circle = try await Circle(), athlete = circle.athlete
        let exercise = try await athlete.client.defaultExercise()
        try await train(athlete, exercise: exercise)
        try await circle.friend.client.add("workouts", ["user_id": circle.friend.key, "workout_type": "lift", "started_at": .string(Date.now.formatted(.iso8601))])
        try await train(circle.friend, exercise: exercise, weight: 400)

        let feed = WorkoutFeedService(supabase: athlete.client)
        await feed.loadFeed(userId: athlete.id)
        let saved = feed.feedItems.filter { $0.source == .atlas }
        #expect(saved.count == 70 && saved.allSatisfy { $0.liftStats?.totalSets == 20 })

        let progress = ProgressViewModel(supabase: athlete.client)
        await progress.load(userId: athlete.id)
        #expect(!progress.loadFailed && progress.savedSetCount == 1_400)

        let id = try #require(UUID(uuidString: exercise))
        let entity = ExerciseEntity(id: id, name: "Lift", muscleGroup: "", category: "")
        func ask(_ best: Bool, _ time: DateInterval? = nil) async throws -> ExerciseIntentResult? {
            try await ExerciseIntentDataService.load(exercise: entity, userId: athlete.id, interval: time, chooseBest: best, in: athlete.client)
        }
        // The heaviest set is in the oldest workout.
        let best = try #require(try await ask(true))
        #expect(best.sets[best.bestSetIndex].weightLb == 200 && best.sets.count == 19)
        let latest = try #require(try await ask(false))
        #expect(latest.sets.count == 19 && latest.workoutDate > .now - 2 * 86_400)
        let week = DateInterval(start: .now - 7 * 86_400, duration: 7 * 86_400)
        #expect(try await ask(true, week)?.sets.first?.weightLb == 100)
        #expect(try await ask(false, DateInterval(start: .now - 900 * 86_400, duration: 86_400)) == nil)

        let used = try await AtlasEntityStore.fetchExercises(ids: [id], in: athlete.client)
        #expect(used.first?.usageCount == 1_000)
        #expect(try await AtlasEntityStore.fetchExercises(ids: [id], in: circle.stranger.client).first?.usageCount == 0)

        let entities = try await AtlasEntityStore.fetchWorkouts(limit: 500, in: athlete.client)
        #expect(entities.count == 70 && entities.allSatisfy { $0.totalSets == 19 && $0.exerciseNames.count == 1 })
        #expect(try await AtlasEntityStore.fetchWorkouts(ids: entities.map(\.id), in: athlete.client).count == 70)
        #expect(try await AtlasEntityStore.fetchWorkouts(ids: entities.map(\.id), in: circle.stranger.client).isEmpty)
    }

    @Test("Runs, climbs and the last workout arrive with their details")
    func details() async throws {
        let athlete = try await LocalDatabase.person()
        let run = try await athlete.client.add("workouts", ["user_id": athlete.key, "workout_type": "run", "started_at": "2026-12-01T10:00:00Z"])
        try await athlete.client.add("run_details", ["workout_id": run["id"]!, "distance_km": 5.2, "avg_pace_sec_per_km": 370])
        let climb = ClimbingLoggerService(startedAt: .now - 3600, supabase: athlete.client)
        climb.logClimb(grade: "V4", color: "Blue", attempts: 1, result: .flash)
        climb.logClimb(grade: "V2", attempts: 1, result: .send)
        _ = try await climb.saveSession(userId: athlete.id)

        let entities = try await AtlasEntityStore.fetchWorkouts(in: athlete.client)
        #expect(entities.first?.hardestSendGrade == "V4" && entities.first?.climbSummaries.count == 2)
        #expect(entities.last?.runSummary?.contains("5.20 km") == true)
        #expect(try await ClimbingIntentDataService.load(interval: nil, userId: athlete.id, in: athlete.client).count == 2)
        #expect(try await WidgetSnapshotBuilder(supabase: athlete.client).loadLastWorkout(userId: athlete.id)?.workoutType == "climb")
        #expect(try await WidgetSnapshotBuilder(supabase: athlete.client).loadLastWorkout(userId: UUID()) == nil)
    }
}
