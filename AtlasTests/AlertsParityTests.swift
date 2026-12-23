import Foundation
import Testing
import UserNotifications
@testable import Atlas

@Suite("F-330 to F-350 alerts")
struct AlertsParityTests {
    private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
        let name = "atlas.test." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        try body(defaults)
    }

    @Test("Seven categories are registered, and each action opens Atlas")
    @MainActor
    func registration() async {
        AtlasNotificationCategory.registerAll()
        let categories = await UNUserNotificationCenter.current().notificationCategories()
        let expected = ["nutrition-reminder": "LOG_MEAL", "post-workout": "ADD_DETAILS", "coach-message": "VIEW_MESSAGES",
                        "friend-workout": "VIEW_ACTIVITY", "friend-meal": "VIEW_ACTIVITY", "friend-request": "VIEW_REQUESTS", "friend-nudge": "VIEW_ACTIVITY"]
        #expect(Dictionary(uniqueKeysWithValues: categories.map { ($0.identifier, $0.actions.map(\.identifier).joined()) }) == expected)
        #expect(categories.flatMap(\.actions).allSatisfy { $0.options.contains(.foreground) })
    }

    @Test("The morning reminder keeps its local hour when the clocks change")
    func morning() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Chicago"))
        let time = DailyReminder.morning(hour: 7, minute: 0)
        for (month, day) in [(3, 8), (11, 1)] {
            let eve = try #require(calendar.date(from: DateComponents(year: 2026, month: month, day: day - 1, hour: 12)))
            let next = try #require(calendar.nextDate(after: eve, matching: time, matchingPolicy: .nextTime))
            #expect(calendar.dateComponents([.day, .hour, .minute], from: next) == DateComponents(day: day, hour: 7, minute: 0))
        }
    }

    @Test("The evening reminder is for tonight only")
    func evening() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Chicago"))
        func at(_ hour: Int, _ minute: Int) throws -> DateComponents? {
            let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: hour, minute: minute)))
            return DailyReminder.evening(hour: 22, minute: 0, now: now, calendar: calendar)
        }
        #expect(try at(21, 59) == DateComponents(year: 2026, month: 12, day: 22, hour: 22, minute: 0))
        #expect(try at(22, 0) == nil)
        #expect(try at(23, 30) == nil)
    }

    @Test("A finished Health workout asks once, and only while it is recent")
    func healthPrompt() throws {
        try withDefaults { defaults in
            let prompt = HealthPrompt(defaults: defaults), now = Date(), id = UUID()
            #expect(prompt.isDue(id, ended: now.addingTimeInterval(-60), now: now))
            #expect(!prompt.isDue(id, ended: now.addingTimeInterval(-7200), now: now))
            #expect(!prompt.isDue(id, ended: now.addingTimeInterval(60), now: now))
            prompt.record(id)
            #expect(!prompt.isDue(id, ended: now.addingTimeInterval(-60), now: now))
            for _ in 0..<30 { prompt.record(UUID()) }
            #expect(defaults.stringArray(forKey: "notif.promptedWorkouts")?.count == 20)
        }
    }

    @Test("A session gets its reminder an hour in, and a restart doesn't repeat it")
    func activeReminder() throws {
        let now = Date()
        #expect(ActiveReminder.wait(startedAt: now, restored: false, now: now) == 3600)
        #expect(ActiveReminder.wait(startedAt: now.addingTimeInterval(-3 * 3600), restored: false, now: now) == 3600)
        #expect(ActiveReminder.wait(startedAt: now.addingTimeInterval(-1800), restored: true, now: now) == 1800)
        #expect(ActiveReminder.wait(startedAt: now.addingTimeInterval(-3601), restored: true, now: now) == nil)
        try withDefaults { defaults in
            let reminder = ActiveReminder(defaults: defaults), start = now.addingTimeInterval(-5000)
            #expect(!reminder.takeBackstop(startedAt: now.addingTimeInterval(-3000), now: now))
            #expect(reminder.takeBackstop(startedAt: start, now: now))
            #expect(!reminder.takeBackstop(startedAt: start, now: now.addingTimeInterval(1800)))
            #expect(!reminder.takeBackstop(startedAt: now.addingTimeInterval(-9 * 3600), now: now))
            #expect(reminder.takeBackstop(startedAt: start.addingTimeInterval(60), now: now))
        }
    }

    @Test("A live alert and its push show once")
    func echo() {
        var echo = AlertEcho()
        let now = Date(), sender = UUID()
        let live = AlertEcho.key(id: "friend-req-1", payload: ["type": "friend_request", "fromUserId": sender.atlasId])
        let push = AlertEcho.key(id: "ABC", payload: ["type": "friend_request", "fromUserId": sender.uuidString])
        let workout = AlertEcho.key(id: "friend-workout-1", payload: ["type": "friend_workout"])
        let other = AlertEcho.key(id: "friend-workout-2", payload: [:])
        let shown = [(live, 0), (push, 5), (workout, 10), (workout, 40), (other, 41), (workout, 3600)].map { key, seconds in
            echo.isNew(key, at: now.addingTimeInterval(TimeInterval(seconds)))
        }
        #expect(shown == [true, false, true, false, true, true])
    }

    @Test("Old workouts and meals from a friend are not news", arguments: [
        ("2026-12-22T11:00:00+00:00", true), ("2026-12-22T11:00:00.123456+00:00", true), ("2026-12-22T06:30:00Z", true),
        ("2026-12-22T05:30:00+00:00", false), ("2026-11-22T11:00:00.5+00:00", false), ("not a date", false), (nil, true)
    ] as [(String?, Bool)])
    func news(_ happened: String?, _ expected: Bool) throws {
        let now = try Date("2026-12-22T12:00:00Z", strategy: .iso8601)
        #expect(FriendAlert.isNews(happened, now: now) == expected)
    }

    @Test("The badge follows unread coach messages and clears at sign-out")
    @MainActor
    func badge() async throws {
        let server = StubServer()
        defer { server.close() }
        let account = UUID()
        server.signIn(account)
        var badges: [Int] = []
        let service = MessagesService(supabase: server.client()) { badges.append($0) }
        let row = #"{"id":"1","sender_id":"c","recipient_id":"\#(account.atlasId)","content":"Hi","read_at":null,"created_at":"2026-12-22T00:00:00Z"}"#
        server.on("/rest/v1/coach_messages") { _ in .json(200, "[\(row)]") }
        service.follow(account.atlasId)
        await service.fetchMessages(userId: account.atlasId)
        server.on("/rest/v1/coach_messages") { _ in .json(204, "") }
        await service.markAllRead(userId: account.atlasId)
        #expect(badges == [1, 0])
        await service.stop()
        #expect(badges.last == 0 && !service.isLive)
    }
}
