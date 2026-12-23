import Foundation
import os

/// A template that isn't saved yet, kept in a protected file for one account.
struct TemplateDraft: Codable, Equatable {
    /// The ID of the template it becomes. Pass it to `ExerciseService.saveTemplate`.
    var id = UUID()
    var name = ""
    var type = "lift"
    var usesAI = false
    var prompt = ""
    var exercises: [ParsedExercise] = []

    var isEmpty: Bool { name.isEmpty && prompt.isEmpty && exercises.isEmpty }

    private struct Envelope: Codable {
        let owner: UUID
        let draft: TemplateDraft
    }

    static func key(for owner: UUID) -> String { "draft-template-\(owner.atlasId).json" }

    func save(for owner: UUID) {
        guard !isEmpty else { return Self.remove(for: owner) }
        do {
            try ProtectedFileStore.write(Envelope(owner: owner, draft: self), key: Self.key(for: owner))
        } catch {
            AppLogger.data.error("[TemplateDraft] Could not save: \(error)")
        }
    }

    static func load(for owner: UUID) -> TemplateDraft? {
        guard let saved = try? ProtectedFileStore.read(Envelope.self, key: key(for: owner)), saved.owner == owner else { return nil }
        return saved.draft
    }

    static func remove(for owner: UUID) { ProtectedFileStore.remove(key: key(for: owner)) }

    /// Earlier versions kept one draft for the whole device. At sign-out it would reach the next account.
    static func forgetUnowned(in defaults: UserDefaults = .standard) {
        ["name", "type", "show_ai", "prompt", "exercises"].forEach { defaults.removeObject(forKey: "ctv_draft_" + $0) }
    }
}
