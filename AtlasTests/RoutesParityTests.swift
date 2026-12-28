import Foundation
import Testing
@testable import Atlas

@MainActor
@Suite("F-306 to F-329 links", .serialized)
struct RoutesParityTests {
    private let id = UUID()
    private func url(_ path: String) throws -> URL { try #require(URL(string: path)) }

    @Test("A web link becomes the same route as the app's own link")
    func universal() throws {
        for scheme in ["http", "https"] {
            for host in ["bhagyeshsagole.com", "www.bhagyeshsagole.com", "BHAGYESHSAGOLE.com"] {
                let link = try #require(AppDeepLinkRouter.normalizeUniversalLink(url("\(scheme)://\(host)/atlas/workout/start?type=run&type=lift#x")))
                #expect(Route(link) == .open(.startWorkout(type: "run")))
                #expect(link.fragment == nil)
            }
        }
        let port = try #require(AppDeepLinkRouter.normalizeUniversalLink(url("https://a:b@bhagyeshsagole.com:8443/atlas/home")))
        #expect(port.absoluteString == "atlas://home")
        for path in ["https://example.org/atlas/home", "https://bhagyeshsagole.com.example.org/atlas/home", "https://bhagyeshsagole.com/atlas",
                     "https://bhagyeshsagole.com/atlasx/home", "ftp://bhagyeshsagole.com/atlas/home", "atlas://home"] {
            #expect(AppDeepLinkRouter.normalizeUniversalLink(try url(path)) == nil, "\(path)")
        }
    }

    @Test("A sign-in callback is left for the sign-in code")
    func callback() throws {
        let router = AppDeepLinkRouter()
        #expect(!router.route(try url("atlas://auth-callback?code=1")))
        #expect(router.pendingAction == nil)
    }

    @Test("A repeated, missing or malformed value never crashes and never opens the wrong thing")
    func malformed() throws {
        let friend = UUID()
        for path in ["workout/start", "workout/start?type=", "workout/start?type=row", "workout/start-template?id=1", "workout/group",
                     "social/friend-workout", "social/friend-workout?friendId=1", "social/friend-workout?friendId=\(friend)&workoutId=1",
                     "social/friend-meal?friendId=", "social", "social/other", "workout", "history/other", ""] {
            #expect(Route(try url("atlas://" + path)) == nil, "\(path)")
        }
        #expect(Route(try url("atlas://social/friend-meal?friendId=\(friend)&friendId=\(UUID())")) == .social(.friendNutrition(friendId: friend.atlasId)))
        #expect(Route(try url("ATLAS://Home/")) == .open(.openTab(0)))
    }

    @Test("A workout link keeps the workout it points at")
    func workout() throws {
        let router = AppDeepLinkRouter()
        #expect(router.route(try url("atlas://history/workout?id=\(id)")))
        #expect(router.pendingWorkoutID == id && router.pendingAction == .openHistory(type: nil))
        #expect(Route(try url("atlas://history/workout?type=run")) == .open(.openHistory(type: "run")))
    }

    /// The links in a source file, with a sport or an ID in place of each interpolated value. The shared widgets write only what follows `atlas://`.
    private func links(in source: String) -> [String] {
        source.components(separatedBy: "\"atlas://").dropFirst().filter { !$0.hasPrefix("\\(text)") }.map { "atlas://" + text($0).value }
            + source.components(separatedBy: "GlanceLink.url(").dropFirst().flatMap { rest -> [String] in
                var found: [String] = [], depth = 1, left = Substring(rest)
                while depth > 0, let next = left.first {
                    left = left.dropFirst()
                    if next == "(" { depth += 1 } else if next == ")" { depth -= 1 } else if next == "\"" {
                        let literal = text(String(left))
                        found.append("atlas://" + literal.value)
                        left = left.dropFirst(literal.length)
                    }
                }
                return found
            }
    }

    /// Reads up to the closing quotation mark, and how far that was.
    private func text(_ rest: String) -> (value: String, length: Int) {
        var value = "", depth = 0, last: Character = " ", length = 0
        for character in rest {
            length += 1
            if depth == 0, character == "\"" { break }
            if character == "(", depth > 0 || last == "\\" {
                if depth == 0 {
                    value.removeLast()
                    value += value.hasSuffix("type=") ? "lift" : UUID().uuidString
                }
                depth += 1
            } else if character == ")", depth > 0 {
                depth -= 1
            } else if depth == 0 {
                value.append(character)
            }
            last = character
        }
        return (value, length)
    }

    @Test("Every link in the widgets opens something")
    func widgets() throws {
        let project = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let files = try ["AtlasWidgetExtension", "Atlas/WidgetsV2"].flatMap { folder in
            try #require(FileManager.default.enumerator(at: project.appending(path: folder), includingPropertiesForKeys: nil)).compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        }
        let found = try files.flatMap { links(in: try String(contentsOf: $0, encoding: .utf8)) }
            + [GlanceLink.workout(id), GlanceLink.template(id)].map(\.absoluteString)
        #expect(found.count >= 40)
        for link in found { #expect(Route(try url(link)) != nil, "\(link)") }
    }

    @Test("A friend's link waits for the friend list, and opens Socials")
    func friends() async throws {
        let server = StubServer()
        defer { server.close() }
        let account = UUID(), friend = UUID()
        server.signIn(account)
        let social = SocialService(db: server.client())
        let router = AppDeepLinkRouter(social: social)
        let link = SocialDeepLink.friendWorkout(friendId: friend.atlasId, workoutId: id.atlasId)

        #expect(router.route(try url("atlas://social/friend-workout?friendId=\(friend)&workoutId=\(id)")))
        #expect(router.pendingAction == .openTab(3) && social.pendingDeepLink == nil)

        server.on("/rest/v1/friendships") { _ in .failure(.notConnectedToInternet) }
        await social.fetchFriendships(userId: account.atlasId)
        #expect(social.pendingDeepLink == nil)

        server.on("/rest/v1/friendships") { _ in .json(200, "[]") }
        await social.fetchFriendships(userId: account.atlasId)
        #expect(social.pendingDeepLink == link)

        social.pendingDeepLink = nil
        await social.fetchFriendships(userId: account.atlasId)
        #expect(social.pendingDeepLink == nil, "A link opens once")
        #expect(router.route(try url("atlas://social/coach-messages")) && social.pendingDeepLink == .coachMessages)
        social.forget()
        #expect(router.route(try url("atlas://social/friend-meal?friendId=\(friend)")) && social.pendingDeepLink == nil)
    }

    @Test("A link tapped before sign-in survives it, and never reaches another account")
    func accounts() throws {
        let router = AppDeepLinkRouter(social: SocialService(db: StubServer().client()))
        let first = UUID(), second = UUID()
        #expect(router.route(try url("atlas://nutrition/log")))
        router.forget()
        router.open(first)
        #expect(router.pendingAction == .logMeal)
        router.pendingMealDescription = "Rice"
        router.pendingWorkoutID = id
        router.forget()
        router.open(second)
        #expect(router.pendingAction == nil && router.pendingMealDescription == nil && router.pendingWorkoutID == nil)
    }

    @Test("A notification for one account opens only for that account, even when tapped before launch finishes")
    func notifications() throws {
        let router = AppDeepLinkRouter(social: SocialService(db: StubServer().client()))
        let owner = UUID()
        let payload: [AnyHashable: Any] = ["version": 1, "accountID": owner.uuidString, "eventID": "e", "type": "morning_checkin"]
        let route = try #require(NotificationRoute(requestID: "a", payload: payload))
        router.receive(route)
        #expect(router.pendingAction == nil)
        router.open(owner)
        #expect(router.pendingAction == .openTab(0))
        router.pendingAction = nil
        router.forget()
        router.open(UUID())
        router.receive(route)
        #expect(router.pendingAction == nil)

        let start = Date(timeIntervalSince1970: 1_796_000_000)
        router.receive(try #require(NotificationRoute(requestID: "post-workout-1", payload: ["workoutStartDate": start.timeIntervalSince1970])))
        #expect(router.pendingWorkoutStart == start && router.pendingAction == .openTab(1))
        router.receive(try #require(NotificationRoute(requestID: "x", payload: ["type": "social_share", "shareType": "workout"])))
        #expect(router.pendingAction == .openTab(3))
    }
}
