import Foundation
import Supabase
import Testing
@testable import Atlas

/// What one account loaded must be gone before the next person uses the phone.
@MainActor
@Suite("F-288 and F-351 nothing survives sign-out", .serialized)
struct AccountIsolationTests {
    private let account = UUID()

    /// One service with saved data, how to load it and how to read what it shows.
    struct Loader: CustomTestStringConvertible {
        let testDescription: String
        let path: String
        let reply: @Sendable (UUID) -> String
        let start: @MainActor (SupabaseClient, UUID) -> (load: () async -> Void, forget: () async -> Void, shown: () -> Int)
    }

    static let loaders: [Loader] = [
        Loader(testDescription: "History", path: "/rest/v1/workouts", reply: { _ in
            #"[{"id":"\#(UUID())","workout_type":"lift","started_at":"2026-12-01T10:00:00Z","run_details":null,"workout_sets":[]}]"#
        }) { client, account in
            let service = WorkoutFeedService(supabase: client)
            return ({ await service.loadFeed(userId: account) }, { service.forget() }, { service.feedItems.count })
        },
        Loader(testDescription: "Meals", path: "/rest/v1/food_logs", reply: { account in
            #"[{"id":"\#(UUID())","user_id":"\#(account)","meal_type":"lunch","description":"Rice","calories":400,"logged_at":"\#(ISO8601DateFormatter().string(from: .now))"}]"#
        }) { client, account in
            let service = NutritionService(supabase: client)
            return ({ await service.loadToday(userId: account) }, { service.forget() }, { service.todaySummary.logs.count })
        },
        Loader(testDescription: "Templates", path: "/rest/v1/workout_templates", reply: { account in
            #"[{"id":"\#(UUID())","user_id":"\#(account)","name":"Push","workout_type":"lift","created_at":"2026-12-01T10:00:00Z","updated_at":"2026-12-01T10:00:00Z","template_exercises":[{"count":5}]}]"#
        }) { client, account in
            let service = ExerciseService(supabase: client)
            return ({ await service.loadTemplates(userId: account) }, { service.forget() }, { service.templates.count + service.templateCounts.count })
        },
        Loader(testDescription: "Coach messages", path: "/rest/v1/coach_messages", reply: { account in
            #"[{"id":"1","sender_id":"\#(UUID())","recipient_id":"\#(account.atlasId)","content":"Hi","created_at":"2026-12-01T10:00:00Z"}]"#
        }) { client, account in
            let service = MessagesService(supabase: client)
            return ({ await service.fetchMessages(userId: account.atlasId) }, { await service.stop() }, { service.messages.count + service.unreadCount })
        },
        Loader(testDescription: "Username", path: "/rest/v1/usernames", reply: { account in
            #"[{"user_id":"\#(account)","username":"runner","set_at":"2026-12-01T10:00:00Z"}]"#
        }) { client, account in
            let service = SocialService(db: client)
            return ({ await service.fetchUsername(userId: account.atlasId) }, { service.forget() }, { service.myUsername == nil ? 0 : 1 })
        }
    ]

    private func server(for loader: Loader, _ reply: @escaping StubServer.Handler) -> StubServer {
        let server = StubServer()
        server.signIn(account)
        server.on("/rest/v1/") { _ in .json(200, "[]") }
        for path in ["workouts", "food_logs", "workout_templates", "coach_messages", "usernames", "nutrition_goals",
                     "template_groups", "template_group_items", "workout_sets"] {
            server.on("/rest/v1/" + path) { _ in .json(200, "[]") }
        }
        server.on(loader.path, reply)
        return server
    }

    @Test("Loaded data is shown, and clearing removes it", arguments: loaders)
    func clear(_ loader: Loader) async throws {
        let account = account
        let server = server(for: loader) { _ in .json(200, loader.reply(account)) }
        defer { server.close() }
        let service = loader.start(server.client(), account)
        await service.load()
        #expect(service.shown() > 0)
        await service.forget()
        #expect(service.shown() == 0)
    }

    @Test("A reply that arrives after sign-out is dropped", arguments: loaders)
    func late(_ loader: Loader) async throws {
        let account = account
        let hold = Hold()
        let server = server(for: loader) { _ in
            await hold.wait()
            return .json(200, loader.reply(account))
        }
        defer { server.close() }
        let service = loader.start(server.client(), account)
        let load = Task { await service.load() }
        try await hold.reached()
        server.signIn(UUID())
        await service.forget()
        await hold.open()
        await load.value
        #expect(service.shown() == 0)
    }

    @Test("A failed refresh keeps the workouts already on screen, and an empty reply removes them")
    func history() async throws {
        let account = account
        let server = server(for: Self.loaders[0]) { _ in .json(200, Self.loaders[0].reply(account)) }
        defer { server.close() }
        let service = WorkoutFeedService(supabase: server.client())
        await service.loadFeed(userId: account)
        server.on("/rest/v1/workouts") { _ in .json(500, "{}") }
        await service.refresh(userId: account)
        #expect(service.feedItems.count == 1)
        server.on("/rest/v1/workouts") { _ in .json(200, "[]") }
        await service.refresh(userId: account)
        #expect(service.feedItems.isEmpty)
    }

    @Test("Media links stay with the account that saved them")
    func media() async throws {
        let name = "atlas.test.\(UUID())", defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let owner = UUID(), guest = UUID()
        let old = [MediaSection(name: "Mobility", items: [MediaItem(title: "Hips", urlString: "https://open.spotify.com/x", platform: .spotify, thumbnailURL: nil)])]
        defaults.set(try JSONEncoder().encode(old), forKey: "atlas.mediaLibrary.v1")

        let library = MediaLibraryService(defaults: defaults)
        for _ in 0..<2 {
            library.open(guest, returning: false)
            #expect(library.sections.map(\.name) == ["Workouts"], "A new sign-in must not get the links of someone else")
            library.forget()
        }
        library.open(guest, returning: true)
        #expect(library.sections.map(\.name) == ["Workouts"])
        library.open(owner, returning: true)
        #expect(library.sections.map(\.name) == ["Mobility"] && library.sections[0].items.map(\.title) == ["Hips"])
        #expect(defaults.data(forKey: "atlas.mediaLibrary.v1") == nil)
        library.forget()
        #expect(library.sections.flatMap(\.items).isEmpty)
        library.open(owner, returning: false)
        #expect(library.sections.map(\.name) == ["Mobility"])
        MediaLibraryService.remove(for: owner, defaults: defaults)
        library.open(owner, returning: false)
        #expect(library.sections.map(\.name) == ["Workouts"])
    }

    @Test("Clearing the widget snapshot leaves nothing to show")
    func widgets() throws {
        let saved = WidgetSnapshotStore.load()
        defer { if let saved { try? WidgetSnapshotStore.save(saved) } }
        try WidgetSnapshotStore.save(WidgetSnapshot(generatedAt: .now, weeklyStreak: 3, last7Days: [], monthDays: [],
                                                    templates: [], nutrition7d: [], nutrition30d: []))
        #expect(WidgetSnapshotStore.load()?.weeklyStreak == 3)
        WidgetSnapshotStore.clear()
        #expect(WidgetSnapshotStore.load() == nil)
    }
}
