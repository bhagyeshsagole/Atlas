import Foundation
import OSLog

/// Transport errors can carry objects that cannot cross the App Intents XPC boundary, so a system
/// query gets either results or one plain error.
enum EntityLookup {
    enum Failure: LocalizedError {
        case unavailable
        var errorDescription: String? {
            String(localized: "Atlas couldn’t load your data. Check your connection and try again.")
        }
    }

    static func load<Result>(_ fetch: () async throws -> Result) async throws -> Result {
        do {
            try Task.checkCancellation()
            let result = try await fetch()
            try Task.checkCancellation()
            return result
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            AppLogger.intents.error("[Intent] Lookup failed: \(error)")
            throw Failure.unavailable
        }
    }

    /// The system asks for suggestions at launch, before an authenticated session is guaranteed.
    /// The list is temporary, so a failed read isn't kept as an empty history.
    static func suggest<Entity>(_ fetch: () async throws -> [Entity]) async -> [Entity] {
        (try? await load(fetch)) ?? []
    }
}

/// The exercises to offer first.
enum ExerciseSuggestions {
    static func ranked(fetch: () async throws -> [ExerciseEntity]) async -> [ExerciseEntity] {
        Array(AtlasEntityStore.rankedExercises(await EntityLookup.suggest(fetch)).prefix(10))
    }
}
