import Foundation
import Supabase

/// Finds the athlete's exercise for a name that someone else, or the assistant, wrote.
struct ExerciseLibrary {
    let account: UUID
    let client: SupabaseClient

    struct Wanted {
        let name: String
        var muscle: String?
        var category: String?
    }

    private static let categories: Set = ["compound", "isolation", "bodyweight", "machine", "cable"]

    /// "Pull-ups" and "pull ups" are one exercise.
    static func key(_ name: String) -> String {
        let words = name.lowercased().split { !$0.isLetter && !$0.isNumber }
        return words.isEmpty ? name.trimmed.lowercased() : words.joined(separator: " ")
    }

    /// The same ID on every device of the person, so an exercise that was made without a connection isn't made twice.
    static func id(_ name: String, _ account: UUID) -> UUID { SharedItems.id("exercise", account, ExerciseName.key(name)) }

    /// One ID for each name, in the same order. An exercise that is missing is created once.
    /// Throws when the list can't be read, because every name would then look new.
    func ids(for wanted: [Wanted]) async throws -> [UUID] { try await exercises(for: wanted).map(\.id) }

    func exercises(for wanted: [Wanted]) async throws -> [Exercise] {
        guard !wanted.isEmpty else { return [] }
        let known: [Exercise] = try await Pages.all(of: 1_000) { first, last in
            try await client.from("exercises").select()
                .or("is_default.eq.true,created_by.eq.\(account.atlasId)")
                .order("is_default", ascending: false).order("id")
                .range(from: first, to: last)
                .execute().value
        }
        var found = Dictionary(known.map { (Self.key($0.name), $0) }, uniquingKeysWith: { first, _ in first })
        var missing: [Exercise] = []
        for item in wanted where found[Self.key(item.name)] == nil {
            // The library knows better than a writer who says "flexibility".
            let named = MuscleGroup.stored(item.muscle ?? ""), muscle = named == MuscleGroup.fullBody.rawValue ? ExerciseCatalog[item.name]?.muscle ?? named : named
            let exercise = Exercise(
                id: Self.id(item.name, account), name: item.name.trimmed,
                // The table accepts only these values, and the writer can use others.
                muscle_group: muscle,
                category: item.category.flatMap { Self.categories.contains($0) ? $0 : nil } ?? ExerciseCatalog[item.name]?.category ?? "compound",
                is_default: false, created_by: account
            )
            found[Self.key(item.name)] = exercise
            missing.append(exercise)
        }
        if !missing.isEmpty { try await client.from("exercises").upsert(missing, onConflict: "id").execute() }
        return wanted.compactMap { found[Self.key($0.name)] }
    }
}

extension MuscleGroup {
    /// The group the database accepts for a name from the assistant or another athlete.
    static func stored(_ name: String) -> String {
        let name = name.trimmed.lowercased().replacingOccurrences(of: "-", with: "_").replacingOccurrences(of: " ", with: "_")
        return switch name {
        case "abs", "abdominals": core.rawValue
        case "upper_back", "lats", "lat": back.rawValue
        case "legs": quads.rawValue
        default: (MuscleGroup(rawValue: name) ?? fullBody).rawValue
        }
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
