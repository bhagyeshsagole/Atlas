import Foundation
import SwiftData

@Model
final class ExerciseNote {
    var id: UUID
    var userId: UUID
    var localId: String
    var exerciseKey: String
    var displayName: String
    var noteText: String
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?

    init(
        id: UUID = UUID(),
        userId: UUID,
        localId: String? = nil,
        exerciseKey: String,
        displayName: String,
        noteText: String = "",
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        deletedAt: Date? = nil
    ) {
        self.id = id
        self.userId = userId
        self.localId = localId ?? id.uuidString
        self.exerciseKey = exerciseKey
        self.displayName = displayName
        self.noteText = noteText
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }
}
