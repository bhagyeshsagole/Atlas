import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-530 legacy workout exercises", .localDatabase)
struct DBWorkoutExercisesTests {
    @Test("The table is not part of this schema, so nothing can be read from it")
    func absent() async throws {
        let athlete = try await LocalDatabase.person()
        await #expect(throws: PostgrestError.self) { let _: [Row] = try await athlete.client.from("workout_exercises").select().execute().value }
    }
}
