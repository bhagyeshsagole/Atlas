import Foundation
import Combine
import SwiftData

@MainActor
final class ExerciseNotesStore: ObservableObject {
    @Published private(set) var refreshToken = UUID()

    private let modelContext: ModelContext
    private weak var syncService: SyncService?
    private let userIdProvider: () -> UUID?

    init(
        modelContext: ModelContext,
        syncService: SyncService?,
        userIdProvider: @escaping () -> UUID?
    ) {
        self.modelContext = modelContext
        self.syncService = syncService
        self.userIdProvider = userIdProvider
    }

    func note(for exerciseName: String) -> ExerciseNote? {
        guard let userId = userIdProvider() else { return nil }
        let key = ExerciseKeyNormalizer.normalize(exerciseName)
        let notesByKey = notesIndexedByKey(for: userId)
        if let note = notesByKey[key], note.deletedAt == nil {
            return note
        }
        return nil
    }

    func allNotes() -> [ExerciseNote] {
        guard let userId = userIdProvider() else { return [] }
        let map = notesIndexedByKey(for: userId)
        return map.values
            .filter { $0.deletedAt == nil }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    @discardableResult
    func upsertNote(exerciseName: String, text: String) -> ExerciseNote? {
        guard let userId = userIdProvider() else { return nil }
        let key = ExerciseKeyNormalizer.normalize(exerciseName)
        let displayName = exerciseName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let now = Date()

        var notesByKey = notesIndexedByKey(for: userId)

        if let existing = notesByKey[key] {
            existing.displayName = displayName.isEmpty ? exerciseName : displayName
            existing.exerciseKey = key
            existing.noteText = trimmedText
            existing.deletedAt = nil
            existing.updatedAt = now
            save(note: existing)
            enqueue(note: existing)
            return existing
        } else {
            let note = ExerciseNote(
                userId: userId,
                localId: nil,
                exerciseKey: key,
                displayName: displayName.isEmpty ? exerciseName : displayName,
                noteText: trimmedText,
                createdAt: now,
                updatedAt: now,
                deletedAt: nil
            )
            modelContext.insert(note)
            save(note: note)
            enqueue(note: note)
            return note
        }
    }

    func deleteNote(for exerciseName: String) {
        guard let userId = userIdProvider() else { return }
        let key = ExerciseKeyNormalizer.normalize(exerciseName)
        let notesByKey = notesIndexedByKey(for: userId)
        guard let existing = notesByKey[key] else { return }
        existing.deletedAt = Date()
        existing.updatedAt = Date()
        save(note: existing)
        enqueue(note: existing)
    }

    // MARK: - Helpers

    private func fetchNotes() -> [ExerciseNote] {
        (try? modelContext.fetch(FetchDescriptor<ExerciseNote>())) ?? []
    }

    private func notesIndexedByKey(for userId: UUID) -> [String: ExerciseNote] {
        var map: [String: ExerciseNote] = [:]
        for note in fetchNotes() where note.userId == userId {
            let key = note.exerciseKey
            if let existing = map[key] {
                if note.updatedAt > existing.updatedAt {
                    map[key] = note
                }
            } else {
                map[key] = note
            }
        }
        return map
    }

    private func save(note: ExerciseNote) {
        try? modelContext.save()
        notifyChange()
    }

    private func enqueue(note: ExerciseNote) {
        syncService?.enqueueExerciseNote(note)
    }

    func notifyChange() {
        refreshToken = UUID()
        objectWillChange.send()
    }
}
