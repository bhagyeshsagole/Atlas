import Foundation
import Supabase
import Testing
@testable import Atlas

struct CloudParityTests {
    @Test func confirmationCannotGrantAccess() {
        let user = UUID()
        #expect(Cloud.registration(user: user, session: nil) == .verifyEmail)
        #expect(Cloud.registration(user: user, session: UUID()) == .invalidSession)
        #expect(Cloud.registration(user: user, session: user) == .authenticated(user))
    }

    @Test func staleRestoresCannotReopenAccount() {
        var state = Cloud()
        let user = UUID()
        let first = state.revision
        #expect(state.accepts(first, expected: user, current: user))
        #expect(!state.accepts(first, expected: user, current: UUID()))
        #expect(!state.accepts(first, expected: user, current: nil))
        state.invalidate()
        #expect(!state.accepts(first, expected: user, current: user))
        #expect(state.accepts(state.revision, expected: user, current: user))
        #expect(Cloud.identifier(user) == user.uuidString.lowercased())
        #expect(Cloud.identifier(nil).isEmpty)
    }

    @Test func onlyAServerAnswerEndsASession() throws {
        func answer(_ status: Int, _ code: String) throws -> AuthError {
            let url = try #require(URL(string: "http://atlas.invalid"))
            let response = try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
            return .api(message: "", errorCode: .init(code), underlyingData: Data(), underlyingResponse: response)
        }
        #expect(Cloud.refused(AuthError.sessionMissing))
        #expect(Cloud.refused(try answer(400, "bad_jwt")))
        #expect(Cloud.refused(try answer(403, "user_banned")))
        #expect(!Cloud.refused(try answer(403, "unexpected_failure")))
        #expect(!Cloud.refused(try answer(429, "over_request_rate_limit")))
        #expect(!Cloud.refused(try answer(503, "unknown")))
        #expect(!Cloud.refused(URLError(.notConnectedToInternet)))
        #expect(!Cloud.refused(CancellationError()))
    }

    @Test func sessionReplacementSurvivesReopeningStorage() throws {
        let key = "atlas-test-" + UUID().uuidString
        let storage = SecureSessionStorage()
        defer { try? storage.remove(key: key) }
        #expect(try storage.retrieve(key: key) == nil)
        try storage.store(key: key, value: Data([1]))
        #expect(try SecureSessionStorage().retrieve(key: key) == Data([1]))
        try storage.store(key: key, value: Data([2]))
        #expect(try SecureSessionStorage().retrieve(key: key) == Data([2]))
        try storage.remove(key: key)
        try storage.remove(key: key)
        #expect(try storage.retrieve(key: key) == nil)
    }
}
