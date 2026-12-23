import Foundation
import Testing
@testable import Atlas

@MainActor
@Suite("F-161 to F-168 saving a described workout")
struct DescribedWorkoutTests {
    private let workout = ParsedWorkout(title: "Push", workoutType: "lift", workoutSubtype: nil, exercises: [
        ParsedExercise(name: "Bench Press", muscleGroup: "chest", sets: [ParsedSet(setNumber: 1, weightLb: 135, reps: 5)])
    ])
    private let logged = WorkoutFeedItem(id: UUID(), workoutType: "lift", workoutSubtype: nil, title: "Push", startedAt: .now, endedAt: nil,
                                         durationSeconds: 60, caloriesBurned: nil, source: .atlas, runStats: nil, liftStats: nil,
                                         notes: nil, appleHealthId: nil)

    private func server(exercises: Int, saving: Int) -> StubServer {
        let server = StubServer(), logged = logged
        server.on("/rest/v1/exercises") { _ in
            exercises == 200 ? .json(200, #"[{"id":"\#(UUID())","name":"Bench Press","muscle_group":"chest","category":"compound","is_default":true}]"#)
                : .json(exercises, "{}")
        }
        server.on("/rest/v1/workouts") { _ in .json(200, #"[{"id":"\#(logged.id)"}]"#) }
        server.on("/rest/v1/workout_sets") { request in
            request.method == "GET" ? .json(200, #"[{"id":"\#(UUID())"}]"#) : .json(saving, "{}")
        }
        return server
    }

    @Test("Sets that can't be saved leave the earlier ones in place")
    func keepsOldSets() async {
        let server = server(exercises: 200, saving: 500), account = UUID()
        defer { server.close() }
        let parser = WorkoutParserService(supabase: server.client())
        await #expect(throws: (any Error).self) { try await parser.saveParsedWorkout(workout, userId: account, hkWorkout: logged) }
        #expect(!server.calls(to: "/rest/v1/workout_sets").contains { $0.method == "DELETE" })
        #expect(!parser.isSaving)
    }

    @Test("An exercise list that can't be read doesn't make every exercise new")
    func unreadableLibrary() async {
        let server = server(exercises: 500, saving: 200), account = UUID()
        defer { server.close() }
        let parser = WorkoutParserService(supabase: server.client())
        await #expect(throws: (any Error).self) { try await parser.saveParsedWorkout(workout, userId: account, hkWorkout: logged) }
        #expect(server.calls(to: "/rest/v1/exercises").allSatisfy { $0.method == "GET" })
        #expect(server.calls(to: "/rest/v1/workouts").isEmpty)
    }
}
