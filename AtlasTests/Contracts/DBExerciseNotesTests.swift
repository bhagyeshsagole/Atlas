import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-439, F-467 exercise notes", .localDatabase)
struct DBExerciseNotesTests {
    @Test func access() async throws {
        let circle = try await Circle()
        let exercise = try await circle.athlete.client.defaultExercise()
        let row = try await circle.athlete.client.add("exercise_notes", ["user_id": circle.athlete.key, "exercise_id": .string(exercise), "note_text": "Pause"])
        try await Contract(table: "exercise_notes", change: ["note_text": "Slow"])
            .check(circle, row: row, match: ["user_id": circle.athlete.id.atlasId, "exercise_id": exercise])
    }

    @Test("The app keeps one note for each exercise")
    func app() async throws {
        let athlete = try await LocalDatabase.person()
        let exercise = try #require(UUID(uuidString: try await athlete.client.defaultExercise()))
        let logger = WorkoutLoggerService(name: "Push", workoutType: "lift", supabase: athlete.client)
        #expect(await logger.fetchNote(for: exercise, userId: athlete.id) == nil)
        await logger.saveNote(for: exercise, userId: athlete.id, text: "Elbows in")
        await logger.saveNote(for: exercise, userId: athlete.id, text: "Elbows down")
        #expect(await logger.fetchNote(for: exercise, userId: athlete.id) == "Elbows down")
        #expect(await athlete.client.visible("exercise_notes", ["user_id": athlete.id.atlasId]).count == 1)
    }
}
