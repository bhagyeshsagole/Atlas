import Foundation
import Supabase
import Testing
@testable import Atlas

/// Every rebuilt screen needs to tell "nothing here" from "this didn't load".
@MainActor
@Suite("F-030, F-208, F-227 and F-245 failed loads", .serialized)
struct LoadFailureTests {
    private let account = UUID()

    /// One list, how it loads, how many entries it shows and whether it says that loading failed.
    struct Loader: CustomTestStringConvertible {
        let testDescription: String
        let path: String
        let reply: @Sendable (UUID) -> String
        let start: @MainActor (SupabaseClient, UUID) -> (load: () async -> Void, shown: () -> Int, failed: () -> Bool)
    }

    static let loaders: [Loader] = [
        Loader(testDescription: "Username", path: "/rest/v1/usernames", reply: {
            #"[{"user_id":"\#($0)","username":"runner","set_at":"2026-12-01T10:00:00Z"}]"#
        }) { client, account in
            let service = SocialService(db: client)
            return ({ await service.fetchUsername(userId: account.atlasId) }, { service.myUsername == nil ? 0 : 1 }, { service.failed.contains(.username) })
        },
        Loader(testDescription: "Friends", path: "/rest/v1/friendships", reply: {
            #"[{"id":"1","from_user":"\#($0)","to_user":"\#(UUID())","status":"accepted","created_at":"2026-12-01T10:00:00Z"}]"#
        }) { client, account in
            let service = SocialService(db: client)
            return ({ await service.fetchFriendships(userId: account.atlasId) }, { service.friends.count }, { service.failed.contains(.friends) })
        },
        Loader(testDescription: "Shares", path: "/rest/v1/social_shares", reply: {
            #"[{"id":"1","from_user_id":"\#(UUID())","to_user_id":"\#($0)","share_type":"template","status":"pending","created_at":"2026-12-01T10:00:00Z","payload":{"name":"Legs","workout_type":"lift","exercises":[]}}]"#
        }) { client, account in
            let service = SocialService(db: client)
            return ({ await service.fetchPendingShares(userId: account.atlasId) }, { service.pendingShares.count }, { service.failed.contains(.shares) })
        },
        Loader(testDescription: "Coach messages", path: "/rest/v1/coach_messages", reply: {
            #"[{"id":"1","sender_id":"\#(UUID())","recipient_id":"\#($0.atlasId)","content":"Hi","created_at":"2026-12-01T10:00:00Z"}]"#
        }) { client, account in
            let service = MessagesService(supabase: client)
            return ({ await service.fetchMessages(userId: account.atlasId) }, { service.messages.count }, { service.loadFailed })
        },
        Loader(testDescription: "Exercises", path: "/rest/v1/exercises", reply: { _ in
            #"[{"id":"\#(UUID())","name":"Squat","muscle_group":"quads","category":"compound","is_default":true}]"#
        }) { client, account in
            let service = ExerciseService(supabase: client)
            return ({ await service.loadExercises(userId: account) }, { Set(service.exercises.map(\.name)).count }, { service.failed.contains(.exercises) })
        },
        Loader(testDescription: "Templates", path: "/rest/v1/workout_templates", reply: {
            #"[{"id":"\#(UUID())","user_id":"\#($0)","name":"Push","workout_type":"lift","created_at":"2026-12-01T10:00:00Z","updated_at":"2026-12-01T10:00:00Z","template_exercises":[{"count":5}]}]"#
        }) { client, account in
            let service = ExerciseService(supabase: client)
            return ({ await service.loadTemplates(userId: account) }, { service.templates.count }, { service.failed.contains(.templates) })
        },
        Loader(testDescription: "Meals", path: "/rest/v1/food_logs", reply: {
            #"[{"id":"\#(UUID())","user_id":"\#($0)","meal_type":"lunch","description":"Rice","calories":400,"logged_at":"\#(Date.now.formatted(.iso8601))"}]"#
        }) { client, account in
            let service = NutritionService(supabase: client, health: nil)
            return ({ await service.loadTodayIfNeeded(userId: account) }, { service.todaySummary.logs.count }, { service.failed.contains(.meals) })
        },
        Loader(testDescription: "History", path: "/rest/v1/workouts", reply: { _ in
            #"[{"id":"\#(UUID())","workout_type":"lift","started_at":"2026-12-01T10:00:00Z","run_details":null,"workout_sets":[]}]"#
        }) { client, account in
            let service = WorkoutFeedService(supabase: client)
            return ({ await service.loadFeedIfNeeded(userId: account) }, { service.feedItems.count }, { service.loadFailed })
        },
        Loader(testDescription: "This week", path: "/rest/v1/workouts", reply: {
            #"[{"id":"\#(UUID())","user_id":"\#($0)","workout_type":"lift","started_at":"\#(Date.now.formatted(.iso8601))"}]"#
        }) { client, account in
            let home = HomeViewModel(supabase: client)
            return ({ await home.loadWeeklyWorkouts(userId: account) }, { home.completedLifts }, { home.failed.contains(.week) })
        }
    ]

    private func server(_ path: String, _ reply: @escaping StubServer.Handler) -> StubServer {
        let server = StubServer()
        server.signIn(account)
        for table in ["workouts", "food_logs", "workout_templates", "coach_messages", "usernames", "nutrition_goals", "friendships", "exercises",
                      "social_shares", "template_groups", "template_group_items", "rpc/friend_names"] {
            server.on("/rest/v1/" + table) { _ in .json(200, "[]") }
        }
        server.on(path, reply)
        return server
    }

    @Test("A failure is reported, and the next visit loads the data", arguments: loaders)
    func failsFirst(loader: Loader) async {
        let account = account
        let server = server(loader.path) { _ in .json(503, "{}") }
        defer { server.close() }
        let screen = loader.start(server.client(), account)
        await screen.load()
        #expect(screen.failed() && screen.shown() == 0)
        server.on(loader.path) { _ in .json(200, loader.reply(account)) }
        await screen.load()
        #expect(!screen.failed() && screen.shown() == 1)
    }

    @Test("What was loaded stays when a refresh fails, and an empty answer is not a failure",
          arguments: loaders.filter { !["Meals", "History"].contains($0.testDescription) })
    func failsLater(loader: Loader) async {
        let account = account
        let server = server(loader.path) { _ in .json(200, loader.reply(account)) }
        defer { server.close() }
        let screen = loader.start(server.client(), account)
        await screen.load()
        server.on(loader.path) { _ in .json(503, "{}") }
        await screen.load()
        #expect(screen.failed() && screen.shown() == 1)
        server.on(loader.path) { _ in .json(200, "[]") }
        await screen.load()
        #expect(!screen.failed() && screen.shown() == 0)
    }

    @Test("A search that can't be answered doesn't say that nobody has the name")
    func search() async throws {
        let server = server("/rest/v1/usernames") { _ in .json(503, "{}") }
        defer { server.close() }
        let service = SocialService(db: server.client())
        await #expect(throws: (any Error).self) { try await service.searchUser(username: "runner") }
        server.on("/rest/v1/usernames") { _ in .json(200, "[]") }
        #expect(try await service.searchUser(username: "runner") == nil)
    }

    @Test("Home knows about a saved workout, and asks for the week from Monday in local time")
    func home() async throws {
        let id = UUID()
        let server = server("/rest/v1/workouts") { _ in .json(200, #"[{"id":"\#(id)"}]"#) }
        defer { server.close() }
        let home = HomeViewModel(supabase: server.client())
        await home.checkHasWorkoutData(userId: account)
        #expect(home.hasAnyWorkoutData)
        await home.loadWeeklyWorkouts(userId: account)
        let monday = try #require(Calendar.current.mondayWeek(of: .now)?.start)
        #expect(server.calls(to: "/rest/v1/workouts").last?.query["started_at"] == "gte.\(monday.formatted(.iso8601))")
    }

    @Test("Goals that never loaded are updated, not added a second time. Fiber is cleared only after its goal was shown")
    func goals() async throws {
        let account = account
        let row = #"[{"id":"\#(UUID())","user_id":"\#(account)","daily_calorie_target":2200,"daily_protein_target_g":160,"daily_fiber_target_g":30,"is_active":true,"created_at":"2026-12-01T10:00:00Z","updated_at":"2026-12-01T10:00:00Z"}]"#
        let server = server("/rest/v1/nutrition_goals") { _ in .json(200, row) }
        defer { server.close() }
        let service = NutritionService(supabase: server.client(), health: nil)
        try await service.saveGoals(userId: account, calorieTarget: 2_400, proteinTargetG: 170, fiberTargetG: nil)
        await service.loadToday(userId: account)
        try await service.saveGoals(userId: account, calorieTarget: 2_500, proteinTargetG: 170, fiberTargetG: nil)
        let writes = server.calls(to: "/rest/v1/nutrition_goals").filter { $0.method != "GET" }
        #expect(writes.map(\.method) == ["PATCH", "PATCH"])
        #expect(writes.map { $0.json["daily_calorie_target"] as? Int } == [2_400, 2_500])
        #expect(writes.map { $0.json["daily_fiber_target_g"] is NSNull } == [false, true] && writes[0].json["daily_fiber_target_g"] == nil)
    }

    @Test("A cancelled load is not a failure")
    func cancelled() {
        var failed = LoadFailures<Int>()
        failed.record(1, CancellationError())
        failed.record(2, URLError(.cancelled))
        #expect(failed.isEmpty)
        failed.record(3, URLError(.notConnectedToInternet))
        #expect(failed.contains(3) && !failed.contains(1))
        failed.record(3)
        #expect(failed.isEmpty)
    }
}
