import Foundation
import Supabase
import Testing
@testable import Atlas

/// The handlers live in the website's project. These check only what the app sends.
@MainActor
@Suite("F-432 and F-433 website alerts")
struct CoachAPITests {
    private func withAPI(_ body: (StubServer, CoachAPI) async throws -> Void) async throws {
        let server = StubServer()
        defer { server.close() }
        try await body(server, CoachAPI(base: "http://atlas.invalid/\(server.id)", session: StubServer.urlSession))
    }

    @Test("Each alert has its path, the sender's token and the recipient", arguments: [
        (CoachAPI.Alert.friendRequest, "/api/notify-friend-request", nil),
        (.share("workout"), "/api/notify-share", "workout"),
        (.share("nutrition"), "/api/notify-share", "nutrition")
    ] as [(CoachAPI.Alert, String, String?)])
    func requests(_ alert: CoachAPI.Alert, _ path: String, _ type: String?) throws {
        let recipient = UUID().atlasId
        let request = try #require(CoachAPI(base: "http://atlas.invalid").request(alert, to: recipient, from: "runner", token: "a.b.c"))
        #expect(request.httpMethod == "POST" && request.url?.absoluteString == "http://atlas.invalid" + path)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer a.b.c")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let data = try #require(request.httpBody)
        let body = try JSONDecoder().decode([String: String].self, from: data)
        #expect(body == ["toUserId": recipient, "fromUsername": "runner"].merging(type.map { ["shareType": $0] } ?? [:]) { $1 })
    }

    @Test("Nothing is sent without a token or an address")
    func missing() {
        #expect(CoachAPI(base: "http://atlas.invalid").request(.friendRequest, to: "x", from: "runner", token: "") == nil)
        #expect(CoachAPI(base: "").request(.friendRequest, to: "x", from: "runner", token: "a.b.c") == nil)
    }

    @Test("Only a 200 counts as delivered, and a failure is quiet")
    func outcomes() async throws {
        try await withAPI { server, api in
            for (reply, delivered) in [(Reply.json(200, "{}"), true), (.json(401, "{}"), false), (.json(500, "{}"), false), (.failure(.notConnectedToInternet), false)] {
                server.on("/api/notify-share") { _ in reply }
                #expect(await api.send(.share("workout"), to: "x", from: "runner", token: "a.b.c") == delivered, "\(reply)")
            }
            #expect(server.calls(to: "/api/notify-share").count == 4)
        }
    }

    @Test("A saved share alerts its recipient once, and a refused share alerts nobody")
    func share() async throws {
        try await withAPI { server, api in
            let account = UUID(), friend = UUID().atlasId
            server.signIn(account)
            let service = SocialService(db: server.client(), coachAPI: api)
            service.myUsername = "runner"
            server.on("/rest/v1/social_shares") { _ in .json(403, #"{"message":"denied"}"#) }
            let payload = SharePayload.nutrition(NutritionSharePayload(description: "Rice", meal_type: "lunch", date: "2026-12-01", calories: 600))
            await #expect(throws: PostgrestError.self) {
                try await service.sendShare(toUserId: friend, fromUserId: account.atlasId, payload: payload, shareType: .nutrition, message: nil)
            }
            #expect(server.calls(to: "/api/notify-share").isEmpty)
            server.on("/rest/v1/social_shares") { _ in .json(201, "") }
            try await service.sendShare(toUserId: friend, fromUserId: account.atlasId, payload: payload, shareType: .nutrition, message: nil)
            for _ in 0..<100 where server.calls(to: "/api/notify-share").isEmpty { try await Task.sleep(for: .milliseconds(20)) }
            let calls = server.calls(to: "/api/notify-share")
            #expect(calls.count == 1 && calls.first?.json["toUserId"] as? String == friend)
        }
    }
}
