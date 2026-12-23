import OSLog
import Foundation
import Supabase

// MARK: - AIService
// Calls Claude via Supabase Edge Function (claude-proxy).
// One daily_mini per day — cached in Supabase ai_insights table.

@MainActor
final class AIService {

    static let shared = AIService()

    private let claudeProxy: ClaudeProxyClient
    private let saved: SavedInsights
    /// A second tap joins the request that is already running.
    private var running: [String: Task<String?, Never>] = [:]

    init(supabase: SupabaseClient = SupabaseService.shared.client, claudeProxy: ClaudeProxyClient = .shared) {
        self.claudeProxy = claudeProxy
        saved = SavedInsights(supabase: supabase)
    }

    // Read-only after one-time creation on the service's main-actor domain.
    fileprivate static let sessionDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d"
        return f
    }()
    // MARK: - Daily Mini Insight

    /// Returns cached today's insight if available, otherwise generates a new one.
    /// Pass `forceRefresh: true` after a new workout is logged.
    func dailyMiniInsight(
        userId: UUID,
        context: InsightContext,
        forceRefresh: Bool = false
    ) async -> String? {
        if !forceRefresh, let cached = await cachedDailyInsight(userId: userId) { return cached }
        return await once("daily-\(userId.atlasId)") {
            guard let generated = await self.generateInsight(context: context) else { return nil }
            do {
                try await self.saved.saveDaily(generated, context: context.snapshot, for: userId)
            } catch {
                AppLogger.ai.error("[AI] Could not save the daily insight: \(error)")
                ErrorMonitoring.capture(error, feature: "ai", operation: "save_daily_insight")
            }
            return generated
        }
    }

    /// Reads today's saved insight. It never sends anything to the AI.
    func cachedDailyInsight(userId: UUID) async -> String? {
        do {
            return try await saved.daily(for: userId)
        } catch {
            AppLogger.ai.error("[AI] Could not read the daily insight: \(error)")
            ErrorMonitoring.capture(error, feature: "ai", operation: "fetch_cached_insight")
            return nil
        }
    }

    private func once(_ key: String, _ work: @escaping @MainActor () async -> String?) async -> String? {
        if let task = running[key] { return await task.value }
        let task = Task { await work() }
        running[key] = task
        defer { running[key] = nil }
        return await task.value
    }

    // MARK: - Generate

    private func generateInsight(context: InsightContext) async -> String? {
        let prompt = context.buildPrompt()
        let request = ClaudeProxyTextRequest(
            model: ClaudeModel.coach,
            max_tokens: 1_300,
            system: InsightContext.systemPrompt,
            messages: [ClaudeProxyMessage(role: "user", content: prompt)]
        )

        do {
            return try AssistantReply.text(in: await claudeProxy.invoke(request))
        } catch {
            AppLogger.ai.error("[AI] Daily insight failed: \(ClaudeProxyError.summary(of: error), privacy: .public)")
            ErrorMonitoring.capture(error, feature: "ai", operation: "generate_daily_insight")
            return nil
        }
    }

    // MARK: - Exercise Analysis

    /// Generates an analysis when the athlete asks for one, then saves it for
    /// `fetchCachedExerciseInsight`, which is what the screens show first.
    func exerciseAnalysis(
        userId: UUID,
        exerciseId: UUID,
        exerciseName: String,
        sessions: [(date: Date, sets: [(weightLb: Double, reps: Int)])],
        lastSetDate: Date?
    ) async -> String? {
        guard sessions.count >= 3 else { return nil }

        // Build prompt
        let sessionLines = sessions.suffix(5).enumerated().map { idx, s -> String in
            let setsStr = s.sets.map { "S\($0.reps > 0 ? "" : "?"): \(String(format: "%.0f", $0.weightLb))lb × \($0.reps)" }.joined(separator: ", ")
            return "Session \(idx + 1) (\(AIService.sessionDateFormatter.string(from: s.date))): \(setsStr)"
        }.joined(separator: "\n")

        let userPrompt = "Exercise: \(exerciseName)\n\(sessionLines)"

        let systemPrompt = """
        You are Atlas, a concise strength coach. Analyze the user's recent sets for a specific exercise. \
        Look for: plateau (same weight, stalling reps), progression (weight or reps going up), regression (weight or reps dropping). \
        Give ONE specific, actionable suggestion in 2-3 sentences. Be direct. Use the actual numbers. \
        Do NOT use any markdown formatting — no bold, no asterisks, no headers. Plain text only. \
        Examples of good advice: 'You've hit 135 lb x 4 for three straight sessions — drop to 125 lb and build to 8 reps before attempting 135 again.' \
        or 'Lat pulldown jumped from 200 to 230 lb in two weeks with solid reps — try 240 next session.' \
        Never be generic.
        """

        let request = ClaudeProxyTextRequest(
            model: ClaudeModel.coach,
            max_tokens: 1_300,
            system: systemPrompt,
            messages: [ClaudeProxyMessage(role: "user", content: userPrompt)]
        )

        return await once("exercise-\(userId.atlasId)-\(exerciseId.atlasId)") {
            let text: String
            do {
                guard let reply = try AssistantReply.text(in: await self.claudeProxy.invoke(request)) else { return nil }
                text = reply
            } catch {
                AppLogger.ai.error("[AI] Exercise analysis failed: \(ClaudeProxyError.summary(of: error), privacy: .public)")
                ErrorMonitoring.capture(error, feature: "ai", operation: "generate_exercise_analysis")
                return nil
            }
            do {
                try await self.saved.saveAnalysis(.init(content: text, date: .now), of: exerciseId, for: userId)
            } catch {
                // This device already has it. Only other devices miss out.
                AppLogger.ai.error("[AI] Could not sync the exercise analysis: \(error)")
            }
            return text
        }
    }

    /// Public: load cached exercise insight (content + date) without generating a new one.
    func fetchCachedExerciseInsight(exerciseId: UUID, userId: UUID) async -> (content: String, date: Date)? {
        do {
            return try await saved.analysis(of: exerciseId, for: userId).map { ($0.content, $0.date) }
        } catch {
            ErrorMonitoring.capture(error, feature: "ai", operation: "fetch_cached_exercise_insight")
            return nil
        }
    }

    // MARK: - Markdown stripping

    static func stripMarkdown(_ text: String) -> String {
        var s = text
        // Bold/italic markers
        s = s.replacingOccurrences(of: "**", with: "")
        s = s.replacingOccurrences(of: "__", with: "")
        s = s.replacingOccurrences(of: "* ", with: "")  // bullet list items
        // Single asterisk/underscore italic (only when surrounding a word)
        s = s.replacingOccurrences(of: #"\*([^*]+)\*"#, with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: #"_([^_]+)_"#,   with: "$1", options: .regularExpression)
        // Headers — strip lines starting with #
        s = s.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                let str = String(line)
                if str.hasPrefix("#") {
                    return str.drop(while: { $0 == "#" || $0 == " " }).description
                }
                return str
            }
            .joined(separator: "\n")
        // Backtick code
        s = s.replacingOccurrences(of: "`", with: "")
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Free-Form Analysis (for Progress tab Analyze sheet)

    /// Send any prompt through the Claude proxy and return the response.
    func freeFormAnalysis(prompt: String) async -> String? { try? await analysis(prompt) }

    /// Plain text. It throws when there is no answer, so a failure can't be shown as advice.
    func analysis(_ prompt: String) async throws -> String {
        let request = ClaudeProxyTextRequest(
            model: ClaudeModel.coach,
            max_tokens: 1_800,
            system: "You are an expert fitness coach. Be specific, use actual numbers from the data provided, and give actionable recommendations. Keep under 250 words. Use plain text — no markdown, no asterisks.",
            messages: [ClaudeProxyMessage(role: "user", content: prompt)]
        )
        do {
            guard let text = try AssistantReply.text(in: await claudeProxy.invoke(request)) else { throw ClaudeProxyError.invalidResponse }
            return Self.stripMarkdown(text)
        } catch {
            AppLogger.ai.error("[AI] Analysis failed: \(ClaudeProxyError.summary(of: error), privacy: .public)")
            ErrorMonitoring.capture(error, feature: "ai", operation: "free_form_analysis")
            throw error
        }
    }

}

// MARK: - InsightContext

struct InsightContext {

    let readinessScore: String?       // "green" / "yellow" / "red"
    let rhr: Double?
    let hrv: Double?
    let sleepHours: Double?
    let steps: Int?
    let todayWorkouts: [WorkoutRow]
    let weeklyLifts: Int
    let weeklyRuns: Int

    // Nutrition context
    let todayFoodLogs: [FoodLog]
    let nutritionGoals: NutritionGoals?

    static let systemPrompt = """
    You are Atlas, a concise hybrid training coach. \
    Respond in 2-3 sentences max. Be factual, specific to the data, \
    and include one actionable nudge. No fluff, no generic motivation. \
    Use actual numbers. Consider both training and nutrition data when available. \
    Treat HRV as a morning or overnight baseline trend; do not overreact to random daytime HRV drops. \
    Do NOT use any markdown formatting — no bold, no asterisks, no headers, no bullet points. Plain text only. \
    Example tone: 'Push day done — bench held at 145 lb for week 3, but incline DB jumped 5 lb. \
    You're at 1,450/2,200 kcal today with dinner still to go — hit your protein with a high-protein dinner.'
    """

    func buildPrompt() -> String {
        var parts: [String] = []

        // Readiness
        if let score = readinessScore {
            var line = "Readiness: \(score.capitalized)"
            var metrics: [String] = []
            if let v = rhr        { metrics.append("RHR \(Int(v)) bpm") }
            if let v = hrv        { metrics.append("HRV \(String(format: "%.0f", v)) ms") }
            if let v = sleepHours { metrics.append("sleep \(String(format: "%.1f", v)) hrs") }
            if !metrics.isEmpty { line += " (\(metrics.joined(separator: ", ")))" }
            parts.append(line)
        }

        // Today's workouts
        if todayWorkouts.isEmpty {
            parts.append("No workouts logged today.")
        } else {
            let types = todayWorkouts.map { w -> String in
                if let sub = w.workout_subtype { return "\(w.workout_type)/\(sub)" }
                return w.workout_type
            }.joined(separator: ", ")
            parts.append("Today's workouts: \(types)")
        }

        // Weekly progress
        parts.append("Weekly training logged: \(weeklyLifts) lifts, \(weeklyRuns) runs.")

        // Nutrition
        if !todayFoodLogs.isEmpty {
            let totalCal = todayFoodLogs.compactMap(\.calories).reduce(0, +)
            let totalPro = todayFoodLogs.compactMap(\.protein_g).reduce(0, +)
            let calTarget = nutritionGoals?.daily_calorie_target ?? 2200
            let proTarget = nutritionGoals?.daily_protein_target_g ?? 160

            let mealLines = todayFoodLogs.map { log -> String in
                let time = log.loggedAtDate.map {
                    DateFormatter.localizedString(from: $0, dateStyle: .none, timeStyle: .short)
                } ?? ""
                let cal  = log.calories.map { " (\($0) kcal)" } ?? ""
                return "  • \(log.mealTypeLabel) \(time): \(log.description)\(cal)"
            }.joined(separator: "\n")

            parts.append("Nutrition today (\(totalCal)/\(calTarget) kcal, \(Int(totalPro))/\(proTarget)g protein):\n\(mealLines)")
        } else if nutritionGoals != nil {
            parts.append("No meals logged yet today.")
        }

        return parts.joined(separator: "\n")
    }

    /// The numbers behind the insight, without meal descriptions.
    var snapshot: AnyJSON {
        var d: [String: AnyJSON] = [:]
        if let v = readinessScore { d["readiness"] = .string(v) }
        if let v = rhr        { d["rhr"] = .double(v) }
        if let v = hrv        { d["hrv"] = .double(v) }
        if let v = sleepHours { d["sleep_hours"] = .double(v) }
        if let v = steps      { d["steps"] = .integer(v) }
        d["weekly_lifts"] = .integer(weeklyLifts)
        d["weekly_runs"]  = .integer(weeklyRuns)
        let totalCal = todayFoodLogs.compactMap(\.calories).reduce(0, +)
        if totalCal > 0 { d["calories_today"] = .integer(totalCal) }
        return .object(d)
    }
}
