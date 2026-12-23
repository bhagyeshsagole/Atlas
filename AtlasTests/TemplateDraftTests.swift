import Foundation
import Testing
@testable import Atlas

@Suite("F-137 to F-143 unfinished templates")
struct TemplateDraftTests {
    @Test("A draft belongs to one account and disappears when it is empty or the account is deleted")
    func owner() {
        let account = UUID(), other = UUID()
        defer { Drafts.erase(account) }
        let draft = TemplateDraft(name: "Push", usesAI: true, prompt: "Chest", exercises: [ParsedExercise(name: "Bench", muscleGroup: "chest", sets: [])])
        draft.save(for: account)
        #expect(TemplateDraft.load(for: account) == draft && TemplateDraft.load(for: other) == nil)
        TemplateDraft().save(for: account)
        #expect(TemplateDraft.load(for: account) == nil)
        draft.save(for: account)
        Drafts.erase(account)
        #expect(TemplateDraft.load(for: account) == nil)
    }

    @Test("Punctuation, case and spaces don't make another exercise, and other alphabets stay apart")
    func names() {
        #expect(Set([" Pull-Ups", "pull  ups", "PULL_UPS"].map(ExerciseLibrary.key)).count == 1)
        #expect(ExerciseLibrary.key("스쿼트") != ExerciseLibrary.key("데드리프트") && ExerciseLibrary.key("Élan") == "élan")
        #expect(ExerciseLibrary.key("+") != ExerciseLibrary.key("-"))
    }

    @Test("A template whose exercises can't be saved is removed and reported")
    @MainActor
    func partial() async throws {
        let server = StubServer(), account = UUID()
        defer { server.close() }
        server.signIn(account)
        let draft = TemplateDraft(name: "Push", exercises: [ParsedExercise(name: "Bench", muscleGroup: "chest", sets: [])])
        let saved = #"{"id":"\#(draft.id)","user_id":"\#(account)","name":"Push","workout_type":"lift","created_at":"","updated_at":""}"#
        server.on("/rest/v1/exercises") { $0.method == "GET" ? .json(200, "[]") : .json(201, "") }
        server.on("/rest/v1/workout_templates") { $0.method == "POST" ? .json(201, saved) : .json(204, "") }
        server.on("/rest/v1/template_exercises") { $0.method == "POST" ? .json(500, "{}") : .json(204, "") }
        let service = ExerciseService(supabase: server.client())
        let parsed = ParsedWorkout(title: draft.name, workoutType: "lift", workoutSubtype: nil, exercises: draft.exercises)
        await #expect(throws: (any Error).self) { try await service.saveTemplate(parsed, id: draft.id, userId: account) }
        #expect(service.templates.isEmpty && service.templateCounts.isEmpty)
        #expect(server.calls(to: "/rest/v1/workout_templates").map(\.method) == ["POST", "DELETE"])
        #expect(await service.createLiftTemplateFromParsed(parsed, userId: account) == nil)
    }

    @Test("Sign-out removes the draft that earlier versions kept for the whole device")
    @MainActor
    func unowned() throws {
        let name = "atlas.test.\(UUID())", defaults = try #require(UserDefaults(suiteName: name))
        defer { UserDefaults.standard.removePersistentDomain(forName: name) }
        let keys = ["name", "type", "show_ai", "prompt", "exercises"].map { "ctv_draft_" + $0 }
        keys.forEach { defaults.set("Push", forKey: $0) }
        TemplateDraft.forgetUnowned(in: defaults)
        #expect(keys.allSatisfy { defaults.object(forKey: $0) == nil })
    }

    @Test("Advice needs three sessions and compares the heaviest working sets")
    func advice() throws {
        func session(_ pounds: Double, _ reps: Int) throws -> SetHistory.Session {
            let row = #"{"id":"\#(UUID())","workout_id":"\#(UUID())","exercise_id":"\#(UUID())","set_number":1,"weight_lb":\#(pounds),"reps":\#(reps),"workouts":{"workout_type":"lift","started_at":"2026-12-01T10:00:00Z"}}"#
            return .init(id: UUID(), startedAt: .now, sets: [try JSONDecoder().decode(SetHistory.Entry.self, from: Data(row.utf8))])
        }
        #expect(try LoadAdvice([session(200, 5), session(200, 5), session(200, 6)]) == .lighter(pounds: 180))
        #expect(try LoadAdvice([session(200, 8), session(200, 8), session(200, 8)]) == nil)
        #expect(try LoadAdvice([session(205, 5), session(200, 5), session(200, 5)]) == .heavier(from: 205))
        #expect(try LoadAdvice([session(190, 5), session(200, 5), session(180, 5)]) == nil)
        #expect(try LoadAdvice([session(205, 5), session(200, 5)]) == nil)
    }
}
