import Foundation
import Testing
import UserNotifications
@testable import Atlas

struct AstraContractTests {
    @Test("F-016…018: only the active onboarded account can open private surfaces")
    func entry() {
        let user = UUID()
        for state in [EntryPolicy(restoring: true, account: user, onboarded: true),
                      EntryPolicy(restoring: true, account: user, onboarded: true, reachable: false),
                      EntryPolicy(restoring: false, account: nil, onboarded: true),
                      EntryPolicy(restoring: false, account: user, onboarded: false)] {
            #expect(!state.permits(user))
        }
        let ready = EntryPolicy(restoring: false, account: user, onboarded: true)
        #expect(ready.permits(user))
        #expect(!ready.permits(UUID()))
    }

    @MainActor
    @Test("F-306…323: canonical routes, URL namespace and rejected targets")
    func deepLinks() throws {
        let id = UUID()
        let router = AppDeepLinkRouter.shared
        let old = (router.pendingAction, router.pendingHealthMetric)
        defer { (router.pendingAction, router.pendingHealthMetric) = old }
        var cases: [(String, AppDeepLinkRouter.Action)] = [
            ("home", .openTab(0)), ("stats", .openTab(4)), ("nutrition", .openTab(2)),
            ("profile", .openProfile), ("nutrition/log", .logMeal),
            ("history?type=climb", .openHistory(type: "climb")),
            ("history/workout?id=\(id)", .openHistory(type: nil)),
            ("search?term=bench%20press", .search(term: "bench press")),
            ("workout/group?id=\(id)", .openWorkoutGroup(id: id)),
            ("workout/start-template?id=\(id)", .startTemplate(id: id))
        ]
        for sport in ["lift", "stretch", "climb", "run"] {
            cases.append(("workout/start?type="+sport, .startWorkout(type: sport)))
        }
        for metric in ["hrv", "sleep", "rhr"] { cases.append(("stats/"+metric, .openTab(0))) }
        for (path, action) in cases {
            for host in ["bhagyeshsagole.com", "www.bhagyeshsagole.com"] {
                let web = try #require(URL(string: "https://\(host)/atlas/\(path)#discard"))
                let normalized = try #require(AppDeepLinkRouter.normalizeUniversalLink(web))
                #expect(normalized.scheme == "atlas")
                #expect(normalized.fragment == nil)
                #expect(router.route(normalized))
                #expect(router.pendingAction == action)
                if path.hasPrefix("stats/") {
                    #expect(router.pendingHealthMetric == String(path.dropFirst(6)))
                }
                router.pendingAction = nil
            }
        }
        for path in ["workout/start?type=invalid", "workout/group?id=1", "workout/start-template", "other"] {
            let url = try #require(URL(string: "atlas://"+path))
            #expect(!router.route(url))
            #expect(router.pendingAction == nil)
        }
        for path in ["example.org/atlas/home", "bhagyeshsagole.com/home", "bhagyeshsagole.com/atlas"] {
            let url = try #require(URL(string: "https://"+path))
            #expect(AppDeepLinkRouter.normalizeUniversalLink(url) == nil)
        }
    }

    @Test("F-330…350: local IDs, categories, legacy payloads and foreground actions")
    func notifications() throws {
        let friend = UUID(), workout = UUID()
        let cases: [(String, String, String, NotificationRoute.Destination)] = [
            ("morning-checkin", "", "", .today),
            ("evening-nutrition", "nutrition-reminder", "LOG_MEAL", .mealEntry),
            ("post-workout", "post-workout", "ADD_DETAILS", .workout(Date(timeIntervalSince1970: 123))),
            ("active_workout_reminder", "", "", .resume),
            ("friend_workout", "friend-workout", "VIEW_ACTIVITY", .friendSession(friend, workout: workout)),
            ("friend_meal", "friend-meal", "VIEW_ACTIVITY", .friendMeals(friend)),
            ("friend_nudge", "friend-nudge", "VIEW_ACTIVITY", .feature(.friend(friend))),
            ("friend_request", "friend-request", "VIEW_REQUESTS", .requests),
            ("friend_request_accepted", "friend-request", "VIEW_REQUESTS", .requests),
            ("coach_message", "coach-message", "VIEW_MESSAGES", .messages)
        ]
        #expect(Set(AtlasNotificationCategory.allCases.map(\.rawValue)) == Set(cases.map(\.1).filter { !$0.isEmpty }))
        for (type, category, button, expected) in cases {
            for alias in [type, type.replacingOccurrences(of: "_", with: "-")] {
                let data: [AnyHashable: Any] = ["type": alias, "friendId": friend.uuidString,
                    "workoutId": workout.uuidString, "workoutStartDate": 123]
                let action = button.isEmpty ? UNNotificationDefaultActionIdentifier : button
                let route = try #require(NotificationRoute(requestID: "push", payload: data,
                                                           category: category, action: action))
                #expect(route.destination == expected)
                #expect(route.authorizedDestination(for: .welcome) == nil)
                #expect(NotificationRoute(requestID: "push", payload: data, action: "WRONG") == nil)
                #expect(NotificationRoute(requestID: "push", payload: data, action: UNNotificationDismissActionIdentifier) == nil)
            }
        }
        #expect(NotificationRoute(requestID: "post-workout-1", payload: [:])?.destination == .workout(nil))
        #expect(NotificationRoute(requestID: "morning-checkin", payload: [:])?.destination == .today)
        #expect(NotificationRoute(requestID: "evening-nutrition-20261221", payload: [:])?.destination == .mealEntry)
        #expect(NotificationRoute(requestID: "active-workout-backstop-reminder", payload: [:])?.destination == .resume)
    }

    @Test("Cross-account, malformed and future payloads fail closed")
    func isolation() throws {
        let id = UUID()
        let valid: [AnyHashable: Any] = ["version": 1, "accountID": id.uuidString,
                                          "eventID": "abc", "type": "coach_message"]
        let route = try #require(NotificationRoute(requestID: "a", payload: valid))
        #expect(route.authorizedDestination(for: .signedIn(id)) == .messages)
        #expect(route.authorizedDestination(for: .signedIn(UUID())) == nil)
        #expect(NotificationRoute(requestID: "morning-checkin", payload: valid) == nil)
        for bad: [AnyHashable: Any] in [
            ["version": 2], ["version": true], ["type": "unsupported"], ["accountID": ""],
            ["type": "friend_workout"], ["type": "friend_meal", "friendId": "wrong"],
            ["type": "post_workout", "workoutStartDate": Double.infinity], ["eventID": ""]
        ] {
            let data = valid.merging(bad) { _, new in new }
            #expect(NotificationRoute(requestID: "a", payload: data) == nil)
        }
    }

    @Test("F-351…355: older ISO8601 snapshot remains decodable")
    func snapshot() throws {
        let input = Data("""
        {"generatedAt":"2026-01-01T00:00:00Z","weeklyStreak":3,"last7Days":[],"monthDays":[],
         "templates":[],"nutrition7d":[],"nutrition30d":[]}
        """.utf8)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let snapshot = try decoder.decode(WidgetSnapshot.self, from: input)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let result = try decoder.decode(WidgetSnapshot.self, from: encoder.encode(snapshot))
        #expect(result.generatedAt == snapshot.generatedAt)
        #expect(result.weeklyStreak == 3)
        #expect(result.socialActivities == nil)
        #expect(throws: DecodingError.self) { try decoder.decode(WidgetSnapshot.self, from: Data("{}".utf8)) }
    }

    @Test("Local rollover handles both DST boundaries")
    func timeline() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        let policy = TimelinePolicy(calendar: calendar)
        for (month, day, hours) in [(3, 8, 23), (11, 1, 25)] {
            let start = try #require(calendar.date(from: DateComponents(year: 2026, month: month, day: day)))
            let midnight = start.addingTimeInterval(Double(hours * 3600))
            #expect(policy.dates(from: start) == [start, midnight])
            #expect(!policy.shouldShowToday(generated: start, now: midnight))
            #expect(!policy.shouldShowToday(generated: midnight, now: start))
            #expect(policy.shouldShowToday(generated: start, now: midnight.addingTimeInterval(-1)))
        }
    }
}
