import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-461, F-543…F-549 workouts", .localDatabase)
struct DBWorkoutsTests {
    @Test func access() async throws {
        let circle = try await Circle()
        let workout = try await circle.athlete.client.add("workouts", ["user_id": circle.athlete.key, "workout_type": "lift", "started_at": "2026-12-01T10:00:00Z"])
        try await Contract(table: "workouts", friendReads: true, coachReads: true, change: ["notes": "Felt strong"])
            .check(circle, row: workout, match: ["id": try #require(workout["id"]?.stringValue)])
    }

    @Test("A Health workout belongs to one row for each account")
    func healthLink() async throws {
        let a = try await LocalDatabase.person(), b = try await LocalDatabase.person()
        let health = UUID()
        func row(_ person: LocalDatabase.Person, _ id: String) -> Row {
            ["user_id": person.key, "workout_type": "run", "started_at": "2026-12-01T10:00:00Z", "apple_health_id": .string(id)]
        }
        try await a.client.add("workouts", row(a, health.atlasId))
        await #expect(throws: PostgrestError.self) { try await a.client.add("workouts", row(a, health.uuidString)) }
        try await b.client.add("workouts", row(b, health.atlasId))
    }

    @Test("Finishing a workout in the app saves it with every set")
    func app() async throws {
        let athlete = try await LocalDatabase.person()
        let library = ExerciseService(supabase: athlete.client)
        await library.loadExercises(userId: athlete.id)
        let bench = try #require(library.exercises.first)
        let logger = WorkoutLoggerService(name: "Push", workoutType: "lift", workoutSubtype: "push", supabase: athlete.client)
        logger.startTimer(at: .now - 1800)
        logger.exercises = [LoggedExercise(exercise: bench, prefillSets: [
            LoggedSet(id: UUID(), weightText: "185", repsText: "5", isWarmup: false, isEachHand: false),
            LoggedSet(id: UUID(), weightText: "40", repsText: "12", isWarmup: true, isEachHand: true),
            .empty()
        ])]
        let id = try await logger.saveWorkout(userId: athlete.id)
        #expect(logger.isSaved)
        let workout = try #require(await athlete.client.visible("workouts", ["id": id.atlasId]).first)
        #expect(workout["workout_type"] == "lift" && workout["workout_subtype"] == "push")
        #expect((workout["duration_seconds"]?.intValue ?? 0) >= 1800)
        let sets = await athlete.client.visible("workout_sets", ["workout_id": id.atlasId])
        #expect(Set(sets.map { $0["reps"]?.intValue }) == [5, 12])
        #expect(sets.first { $0["reps"] == 12 }?["is_each_hand"] == true)
        #expect(sets.first { $0["reps"] == 12 }?["is_warmup"] == true)
    }

    private func bench(_ person: LocalDatabase.Person) async throws -> Exercise {
        let library = ExerciseService(supabase: person.client)
        await library.loadExercises(userId: person.id)
        return try #require(library.exercises.first)
    }

    private func set(_ weight: String, _ reps: String) -> LoggedSet {
        LoggedSet(id: UUID(), weightText: weight, repsText: reps, isWarmup: false, isEachHand: false)
    }

    @Test("Saving again after a lost answer leaves one workout with the current sets")
    func retry() async throws {
        let athlete = try await LocalDatabase.person()
        let bench = try await bench(athlete)
        let session = UUID(), kept = set("185", "5"), removed = set("190", "3")
        func logger(_ sets: [LoggedSet]) -> WorkoutLoggerService {
            let logger = WorkoutLoggerService(name: "Push", workoutType: "lift", sessionEntityId: session, supabase: athlete.client)
            logger.startTimer(at: .now - 1800)
            logger.exercises = [LoggedExercise(exercise: bench, prefillSets: sets)]
            return logger
        }
        // The second logger is the draft restored after the app closed without seeing the first answer.
        #expect(try await logger([kept, removed]).saveWorkout(userId: athlete.id) == session)
        #expect(try await logger([kept, set("200", "1")]).saveWorkout(userId: athlete.id) == session)
        #expect(await athlete.client.visible("workouts", ["user_id": athlete.id.atlasId]).count == 1)
        let sets = await athlete.client.visible("workout_sets", ["workout_id": session.atlasId])
        #expect(Set(sets.map { $0["reps"]?.intValue }) == [5, 1])
    }

    @Test("Adding details to a Health workout keeps the sets it had")
    func attach() async throws {
        let athlete = try await LocalDatabase.person()
        let bench = try await bench(athlete)
        let workout = try await athlete.client.add("workouts", ["user_id": athlete.key, "workout_type": "lift", "started_at": "2026-12-01T10:00:00Z"])
        let id = try #require(workout["id"]?.stringValue.flatMap(UUID.init))
        for sets in [[set("100", "8")], [set("105", "6")]] {
            let logger = WorkoutLoggerService(name: "Push", workoutType: "lift", attachToWorkoutId: id, supabase: athlete.client)
            logger.exercises = [LoggedExercise(exercise: bench, prefillSets: sets)]
            #expect(try await logger.saveWorkout(userId: athlete.id) == id)
        }
        #expect(await athlete.client.visible("workout_sets", ["workout_id": id.atlasId]).count == 2)
    }

    @Test("A friend's sets never set the last weight or hide a record")
    func owner() async throws {
        let circle = try await Circle()
        let bench = try await bench(circle.athlete)
        func save(_ person: LocalDatabase.Person, _ weight: String) async throws -> WorkoutLoggerService {
            let logger = WorkoutLoggerService(name: "Push", workoutType: "lift", supabase: person.client)
            logger.exercises = [LoggedExercise(exercise: bench, prefillSets: [set(weight, "5")])]
            _ = try await logger.saveWorkout(userId: person.id)
            return logger
        }
        _ = try await save(circle.athlete, "135")
        _ = try await save(circle.friend, "315")
        // The athlete can read the friend's heavier and newer set.
        #expect(await circle.athlete.client.visible("workout_sets", ["exercise_id": bench.id.atlasId]).count == 2)
        let last = await WorkoutLoggerService(name: "", workoutType: "lift", supabase: circle.athlete.client)
            .fetchLastSessionWeight(for: bench.id, userId: circle.athlete.id)
        #expect(last?.weightLb == 135)
        #expect(try await save(circle.athlete, "145").prHits == [bench.id: 145])
        #expect(try await save(circle.athlete, "140").prHits.isEmpty)
    }
}
