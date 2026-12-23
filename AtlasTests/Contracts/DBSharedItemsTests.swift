import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-209 to F-230 saving and sending shared items", .localDatabase)
struct DBSharedItemsTests {
    private func set(_ number: Int, _ pounds: Double?, _ reps: Int?) -> WorkoutSharePayload.ShareExercise.ShareSet {
        .init(set_number: number, weight_lb: pounds, weight_kg: nil, reps: reps, is_warmup: number == 1, is_each_hand: false)
    }

    private struct New<Payload: Encodable>: Encodable {
        let from_user_id: UUID
        let to_user_id: UUID
        let share_type: String
        let payload: Payload
    }

    private func offered(by circle: Circle, _ type: String, _ payload: some Encodable) async throws -> SocialShare {
        try await circle.friend.client.from("social_shares")
            .insert(New(from_user_id: circle.friend.id, to_user_id: circle.athlete.id, share_type: type, payload: payload)).execute()
        let social = SocialService(db: circle.athlete.client)
        await social.fetchPendingShares(userId: circle.athlete.key.stringValue ?? "")
        return try #require(social.pendingShares.first)
    }

    @Test("A shared workout is saved once, however often it is accepted, and only from known values")
    func workout() async throws {
        let circle = try await Circle(), athlete = circle.athlete
        let workout = WorkoutSharePayload(
            title: "Push", workout_type: "lift", started_at: "2026-12-01T10:00:00Z", duration_seconds: 3_600,
            exercises: [
                .init(name: " bench press ", muscle_group: nil, sets: [set(1, 135, 10), set(1, 185, 5)]),
                .init(name: "100% Row_", muscle_group: "wings", sets: [set(1, 90, 8)]),
                .init(name: "  ", muscle_group: nil, sets: [set(1, 5, 5)])
            ]
        )
        let share = try await offered(by: circle, "workout", workout)
        let items = SharedItems(account: athlete.id, client: athlete.client)
        let id = try await items.save(workout, from: share.id)
        // The first try saved everything but never reached the share. The athlete then removed a set.
        var edited = workout
        edited.exercises[0].sets.removeFirst()
        try await SocialService(db: athlete.client).accept(share, as: .workout(edited), userId: athlete.id)

        let saved: [Row] = try await athlete.client.from("workouts").select().eq("user_id", value: athlete.id).execute().value
        #expect(saved.count == 1 && saved[0]["id"]?.stringValue == id.atlasId && saved[0]["title"]?.stringValue == "Push")
        let detail = try #require(try await WorkoutDetails(account: athlete.id, client: athlete.client).workout(id))
        #expect(detail.exercises.map(\.name) == ["Bench Press", "100% Row_"])
        #expect(detail.exercises.map(\.sets.count) == [1, 1] && detail.exercises[0].sets[0].weight_lb == 185)
        #expect(abs((detail.exercises[0].sets[0].weight_kg ?? 0) - 83.9) < 0.1)
        let own: [Row] = try await athlete.client.from("exercises").select().eq("created_by", value: athlete.id).execute().value
        #expect(own.count == 1 && own[0]["muscle_group"]?.stringValue == "full_body")
        let answered: [Row] = try await athlete.client.from("social_shares").select().eq("id", value: share.id).execute().value
        #expect(answered.first?["status"]?.stringValue == "accepted")
    }

    @Test("A share whose ID names the athlete's own workout doesn't replace it")
    func chosenID() async throws {
        let athlete = try await LocalDatabase.person()
        let own = try await athlete.client.add("workouts", ["user_id": athlete.key, "workout_type": "run", "title": "Mine", "started_at": "2026-12-01T10:00:00Z"])
        let id = try #require(own["id"]?.stringValue)
        try await SharedItems(account: athlete.id, client: athlete.client)
            .save(WorkoutSharePayload(title: "Theirs", workout_type: "lift", started_at: "not a date", duration_seconds: -4, exercises: []), from: id)
        let rows: [Row] = try await athlete.client.from("workouts").select().eq("user_id", value: athlete.id).order("title").execute().value
        #expect(rows.compactMap { $0["title"]?.stringValue } == ["Mine", "Theirs"])
        #expect(rows[1]["duration_seconds"]?.intValue == 0)
    }

    @Test("A described template is saved once with all its exercises, however often it is tried")
    func describedTemplate() async throws {
        let athlete = try await LocalDatabase.person(), id = UUID()
        let service = ExerciseService(supabase: athlete.client)
        await service.loadExercises(userId: athlete.id)
        let before = service.exercises.count
        func exercise(_ name: String, _ muscle: String, sets: Int) -> ParsedExercise {
            .init(name: name, muscleGroup: muscle, sets: (0..<sets).map { .init(setNumber: $0 + 1) })
        }
        let parsed = ParsedWorkout(title: " Pull ", workoutType: "lift", workoutSubtype: nil, exercises: [
            exercise("bench-press", "chest", sets: 5), exercise("Zercher Row", "lats", sets: 0), exercise("zercher  row", "lats", sets: 4), exercise(" ", "", sets: 1)
        ])
        for _ in 0..<2 { try await service.saveTemplate(parsed, id: id, userId: athlete.id) }
        #expect(service.templates.map(\.id) == [id] && service.templates[0].name == "Pull" && service.templateCounts[id] == 2)
        #expect(service.exercises.count == before + 1)
        let rows: [TemplateExercise] = try await athlete.client.from("template_exercises").select().eq("template_id", value: id)
            .order("display_order").execute().value
        #expect(rows.map(\.default_sets) == [5, 3] && rows.map(\.display_order) == [1, 2])
        let own: [Exercise] = try await athlete.client.from("exercises").select().eq("created_by", value: athlete.id).execute().value
        #expect(own.map(\.name) == ["Zercher Row"] && own[0].muscle_group == "back" && own[0].category == "compound")
        #expect(service.exercises.first { $0.id == rows[0].exercise_id }?.name == "Bench Press")
    }

    @Test("A shared template and meal are saved once, and a template goes out as it came in")
    func templateAndMeal() async throws {
        let circle = try await Circle(), athlete = circle.athlete
        let template = TemplateSharePayload(name: "Legs", workout_type: "lift", exercises: [
            .init(exercise_name: "Squat", muscle_group: "quads", category: "compound", default_sets: 4),
            .init(exercise_name: "Sled Pull", muscle_group: "quads", category: "sled", default_sets: 0)
        ])
        let service = ExerciseService(supabase: athlete.client)
        let share = try await offered(by: circle, "template", template)
        let id = try await SharedItems(account: athlete.id, client: athlete.client).save(template, from: share.id)
        try await SocialService(db: athlete.client).accept(share, userId: athlete.id)
        let detail = try #require(try await service.template(id))
        #expect(detail.exercises.map(\.exercise.name) == ["Squat", "Sled Pull"])
        #expect(detail.exercises.map(\.templateExercise.default_sets) == [4, 1])
        #expect(TemplateSharePayload(detail).exercises.map(\.category) == ["compound", "compound"])

        let meal = NutritionSharePayload(description: "Rice", meal_type: "lunch", date: "2026-12-01", calories: 500, protein_g: 12)
        let offer = try await offered(by: circle, "nutrition", meal)
        let nutrition = NutritionService(supabase: athlete.client, health: nil)
        for _ in 1...2 {
            try? await SocialService(db: athlete.client).accept(offer, userId: athlete.id, nutrition: nutrition)
        }
        let meals: [Row] = try await athlete.client.from("food_logs").select().eq("user_id", value: athlete.id).execute().value
        #expect(meals.count == 1 && meals[0]["calories"]?.intValue == 500)
    }

    @Test("A workout is sent with its exercises in order, and only by its owner")
    func send() async throws {
        let circle = try await Circle(), athlete = circle.athlete
        let logger = WorkoutLoggerService(name: "Pull", workoutType: "lift", supabase: athlete.client)
        let library: [Exercise] = try await athlete.client.from("exercises").select().eq("is_default", value: true).order("name", ascending: false).limit(4).execute().value
        logger.exercises = library.map {
            LoggedExercise(exercise: $0, prefillSets: [LoggedSet(id: UUID(), weightText: "100", repsText: "5", isWarmup: false, isEachHand: false)])
        }
        let id = try await logger.saveWorkout(userId: athlete.id)
        // An edit moves the row in the table, which must not move the exercise in the workout.
        try await athlete.client.from("workout_sets").update(["reps": 6]).eq("workout_id", value: id).eq("exercise_id", value: library[0].id).execute()
        let sent = try #require(try await SharedItems(account: athlete.id, client: athlete.client).workout(id))
        #expect(sent.exercises.map(\.name) == library.map(\.name) && sent.title == "Pull")
        #expect(try await SharedItems(account: circle.friend.id, client: circle.friend.client).workout(id) == nil)
    }
}
