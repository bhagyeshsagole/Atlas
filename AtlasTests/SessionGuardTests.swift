import Foundation
import Supabase
import Testing
@testable import Atlas

@Suite("F-016 requests without a usable session")
struct SessionGuardTests {
    private final class SignedIn: SessionGuard {
        override class var account: UUID? { UUID() }
        override class var publicKey: String { "local-simulator-only" }
    }

    private final class SignedOut: SessionGuard {
        override class var account: UUID? { nil }
        override class var publicKey: String { "local-simulator-only" }
    }

    private struct Row: Decodable { let id: String }

    private func rows(_ server: StubServer, _ guarding: SessionGuard.Type) async throws -> [Row] {
        try await server.client(session: StubServer.session([guarding])).from("workouts").select("id").execute().value
    }

    @Test("An expired session that can't refresh is an error, not an empty account")
    func expired() async throws {
        let server = StubServer()
        defer { server.close() }
        server.on("/rest/v1/workouts") { _ in .json(200, "[]") }
        server.on("/auth/v1/token") { _ in .json(503, "{}") }
        server.signIn(UUID(), expired: true)
        await #expect(throws: (any Error).self) { try await rows(server, SignedIn.self) }
        #expect(server.calls(to: "/rest/v1/workouts").isEmpty)
    }

    @Test("A good session and a request before sign-in both pass")
    func passes() async throws {
        let server = StubServer()
        defer { server.close() }
        server.on("/rest/v1/workouts") { _ in .json(200, #"[{"id":"1"}]"#) }
        #expect(try await rows(server, SignedOut.self).count == 1)
        server.signIn(UUID())
        #expect(try await rows(server, SignedIn.self).count == 1)
    }
}
