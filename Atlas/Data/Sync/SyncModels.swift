import Foundation
import SwiftData

@Model
final class SyncOutboxItem {
    @Attribute(.unique) var id: UUID
    var entityType: String // e.g., "session", "routine", "routine_group", "settings", "friend_request"
    var entityLocalId: String
    var operation: String // "upsert" | "delete" | "rpc"
    var payloadJSON: String
    var createdAt: Date
    var updatedAt: Date
    var retryCount: Int
    var nextAttemptAt: Date?
    var lastError: String?
    var dedupeKey: String

    init(
        id: UUID = UUID(),
        entityType: String,
        entityLocalId: String,
        operation: String,
        payloadJSON: String,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        retryCount: Int = 0,
        nextAttemptAt: Date? = nil,
        lastError: String? = nil,
        dedupeKey: String? = nil
    ) {
        self.id = id
        self.entityType = entityType
        self.entityLocalId = entityLocalId
        self.operation = operation
        self.payloadJSON = payloadJSON
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.retryCount = retryCount
        self.nextAttemptAt = nextAttemptAt
        self.lastError = lastError
        self.dedupeKey = dedupeKey ?? "\(entityType)::\(entityLocalId)"
    }
}
