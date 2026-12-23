import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-437 coach messages", .localDatabase)
struct DBCoachMessagesTests {
    @Test("Only the sender writes, and only between an athlete and their active coach")
    func access() async throws {
        let circle = try await Circle()
        func send(_ sender: LocalDatabase.Person, as name: LocalDatabase.Person, to recipient: LocalDatabase.Person) async -> Row? {
            try? await sender.client.add("coach_messages", ["sender_id": name.key, "recipient_id": recipient.key, "content": "Hi"])
        }
        let sent = try #require(await send(circle.coach, as: circle.coach, to: circle.athlete))
        let match = ["id": try #require(sent["id"]?.stringValue)]
        #expect(await send(circle.athlete, as: circle.athlete, to: circle.coach) != nil)
        #expect(await send(circle.athlete, as: circle.coach, to: circle.athlete) == nil, "forged sender")
        for person in [circle.formerCoach, circle.pendingCoach, circle.stranger, circle.friend] {
            #expect(await send(person, as: person, to: circle.athlete) == nil)
            #expect(await person.client.visible("coach_messages", match).isEmpty)
        }
        #expect(await circle.anonymous.visible("coach_messages", match).isEmpty)
        #expect(await circle.athlete.client.changed("coach_messages", match, set: ["content": "Changed"]) == 0)
        #expect(await circle.athlete.client.removed("coach_messages", match) == 0)
        #expect(await circle.coach.client.changed("coach_messages", match, set: ["read_at": "2026-12-01T10:00:00Z"]) == 0)
        #expect(await circle.athlete.client.changed("coach_messages", match, set: ["read_at": "2026-12-01T10:00:00Z"]) == 1)
        #expect(await circle.coach.client.removed("coach_messages", match) == 1)
    }

    @Test("The app loads messages and marks them read")
    func app() async throws {
        let circle = try await Circle()
        for text in ["First", "Second"] {
            try await circle.coach.client.add("coach_messages", ["sender_id": circle.coach.key, "recipient_id": circle.athlete.key, "content": .string(text)])
        }
        let service = MessagesService(supabase: circle.athlete.client)
        await service.fetchMessages(userId: circle.athlete.id.atlasId)
        #expect(Set(service.messages.map(\.content)) == ["First", "Second"] && service.unreadCount == 2)
        await service.markAllRead(userId: circle.athlete.id.atlasId)
        #expect(service.unreadCount == 0)
        await service.fetchMessages(userId: circle.athlete.id.atlasId)
        #expect(service.unreadCount == 0)
    }
}
