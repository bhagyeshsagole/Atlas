import Foundation
import Supabase
import Testing
@testable import Atlas

/// `supabase/tests/astra_realtime.sql` checks which tables the database publishes.
@MainActor
@Suite("F-563 live updates")
struct RealtimeTests {
    private let account = UUID()

    private func message(_ id: String, to account: UUID, read: Bool = false) -> CoachMessage {
        CoachMessage(id: id, sender_id: UUID().atlasId, recipient_id: account.atlasId, content: "Easy run today",
                     read_at: read ? "2026-12-01T10:00:00Z" : nil, created_at: "2026-12-01T10:00:00Z")
    }

    private func withMessages(_ body: (MessagesService, StubServer) async throws -> Void) async throws {
        let server = StubServer()
        defer { server.close() }
        server.signIn(account)
        let service = MessagesService(supabase: server.client())
        // The stub has no socket, so only the account and the first load are set up here.
        server.on("/rest/v1/coach_messages") { _ in .json(200, "[]") }
        service.follow(account.atlasId)
        try await body(service, server)
    }

    @Test("A repeated event counts once, and the newest message comes first")
    func repeats() async throws {
        try await withMessages { service, _ in
            for id in ["1", "2", "2", "1"] { service.receive(message(id, to: account), for: account.atlasId) }
            service.receive(message("3", to: account, read: true), for: account.atlasId)
            #expect(service.messages.map(\.id) == ["3", "2", "1"])
            #expect(service.unreadCount == 2)
            #expect(service.banner?.content == "Easy run today")
        }
    }

    @Test("An event from the previous account is ignored")
    func previousAccount() async throws {
        try await withMessages { service, _ in
            let next = UUID()
            await service.stop()
            #expect(service.banner == nil)
            service.receive(message("1", to: account), for: account.atlasId)
            service.follow(next.atlasId)
            service.receive(message("2", to: account), for: account.atlasId)
            service.receive(message("3", to: account), for: next.atlasId)
            #expect(service.messages.isEmpty && service.unreadCount == 0)
            service.receive(message("4", to: next), for: next.atlasId)
            #expect(service.messages.map(\.id) == ["4"])
        }
    }

    @Test("A failed read receipt stays unread")
    func readReceipt() async throws {
        try await withMessages { service, server in
            service.receive(message("1", to: account), for: account.atlasId)
            server.on("/rest/v1/coach_messages") { _ in .json(500, "{}") }
            await service.markAllRead(userId: account.atlasId)
            #expect(service.unreadCount == 1)
            server.on("/rest/v1/coach_messages") { _ in .json(204, "") }
            await service.markAllRead(userId: account.atlasId)
            #expect(service.unreadCount == 0)
            #expect(service.messages.allSatisfy { $0.read_at != nil })
        }
    }

    @Test("Missed messages load once each time the connection returns")
    func reconnect() {
        var connection = Reconnection()
        let events = [true, true, false, false, true, true, false, true]
        #expect(events.map { connection.returned(connected: $0) } == [false, false, false, false, true, false, false, true])
    }
}
