import Foundation
import OSLog
import Supabase

extension AskStore {
    /// Sends the rounds of a question through the app's own server, which adds the tools and holds the key.
    func connect(to client: ClaudeProxyClient = .shared, account: UUID, database: SupabaseClient = SupabaseService.shared.client) {
        send = { request in try await Self.reply { try await client.invoke(request) } }
        read = { request in
            let reply = try await Self.reply { try await client.invoke(request) }
            // A cut JSON object can't be read, and half a workout would be worse than none.
            guard reply.stopReason == "end_turn" else { throw reply.stopReason == "refusal" ? Failure.declined : Failure.unavailable }
            return reply.content.compactMap { $0["type"]?.text == "text" ? $0["text"]?.text : nil }.joined()
        }
        removeWorkout = { try await WorkoutFeedService.shared.deleteWorkout(workoutId: $0, userId: account) }
        forgetMeal = { meal in
            try? await HealthKitService.shared.deleteNutrition(foodLogId: meal)
            await AtlasSpotlightIndexer.shared.deleteMeal(id: meal)
            await NutritionService.shared.loadToday(userId: account)
        }
        findExercises = { names in
            do { return try await ExerciseLibrary(account: account, client: database).ids(for: names.map { .init(name: $0.name, muscle: $0.muscle) }) } catch { throw Failure(error) }
        }
    }

    private static func reply(from request: () async throws -> Data) async throws -> AskReply {
        do {
            return try JSONDecoder().decode(AskReply.self, from: await request())
        } catch {
            // The question and its numbers stay out of the log.
            AppLogger.ai.error("[AI] Question failed: \(ClaudeProxyError.summary(of: error), privacy: .public)")
            throw Failure(error)
        }
    }
}

extension AskStore.Failure {
    init(_ error: any Error) {
        self = switch error {
        case let failure as AskStore.Failure: failure
        case ClaudeProxyError.httpError(429, _): ClaudeProxyError.isDailyLimit(error) ? .dailyLimit : .busy
        case ClaudeProxyError.httpError(401, _): .signedOut
        case ClaudeProxyError.httpError(503, _), ClaudeProxyError.httpError(504, _): .busy
        case let error as URLError where error.code == .timedOut: .busy
        case is URLError, Problem.offline: .offline
        default: .unavailable
        }
    }
}
