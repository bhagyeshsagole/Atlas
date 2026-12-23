import AppIntents
import Supabase

struct NutritionTodayIntent: AppIntent {
    static let title: LocalizedStringResource = "Nutrition Today"
    static let description = IntentDescription("Shows today's calories, protein, and fiber in Atlas.")

    static var parameterSummary: some ParameterSummary {
        Summary("Show today's remaining nutrition")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let userId = UUID(uuidString: SupabaseService.shared.currentUserId) else {
            return .result(dialog: "Open Atlas to sign in first.")
        }
        guard let nutrition = await Self.today(for: userId) else {
            return .result(dialog: "I couldn't load today's Atlas nutrition yet. Open Atlas once, then try again.")
        }

        let dialog = "So far today: \(nutrition.calories.formatted()) kcal, \(Int(nutrition.proteinG.rounded()).formatted()) grams protein, and \(Int(nutrition.fiberG.rounded()).formatted()) grams fiber. \(Self.remainingDescription(for: nutrition))"
        return .result(dialog: IntentDialog(stringLiteral: dialog))
    }

    static func remainingDescription(for nutrition: NutritionDay) -> String {
        let calories = remainingPhrase(
            goal: Double(nutrition.calorieGoal),
            consumed: Double(nutrition.calories),
            unit: "kcal"
        )
        let protein = remainingPhrase(
            goal: Double(nutrition.proteinGoalG),
            consumed: nutrition.proteinG,
            unit: "grams protein"
        )
        let fiber = remainingPhrase(
            goal: Double(nutrition.fiberGoalG ?? 30),
            consumed: nutrition.fiberG,
            unit: "grams fiber"
        )
        return "You have \(calories), \(protein), and \(fiber) today."
    }

    private static func remainingPhrase(goal: Double, consumed: Double, unit: String) -> String {
        let difference = Int((goal - consumed).rounded())
        return difference >= 0
            ? "\(difference.formatted()) \(unit) left"
            : "\((-difference).formatted()) \(unit) over"
    }

    /// The server's answer, or what the widgets last saved today. Yesterday's totals and another account's never count.
    static func today(
        for account: UUID, now: Date = .now, in client: SupabaseClient = SupabaseService.shared.client,
        saved: WidgetSnapshot? = WidgetSnapshotStore.load()
    ) async -> NutritionDay? {
        if let live = try? await load(for: account, now: now, in: client) { return live }
        guard saved?.accountID == account, let day = saved?.nutritionToday,
              Calendar.current.isDate(day.date, inSameDayAs: now) else { return nil }
        return day
    }

    private static func load(for account: UUID, now: Date, in client: SupabaseClient) async throws -> NutritionDay {
        let start = Calendar.current.startOfDay(for: now)
        let end = Calendar.current.date(byAdding: .day, value: 1, to: start) ?? now
        async let meals: [FoodLog] = client.from("food_logs").select()
            .eq("user_id", value: account.atlasId)
            .gte("logged_at", value: start.formatted(.iso8601)).lt("logged_at", value: end.formatted(.iso8601))
            .execute().value
        async let active: [NutritionGoals] = client.from("nutrition_goals").select()
            .eq("user_id", value: account.atlasId).eq("is_active", value: true)
            .order("created_at", ascending: false).limit(1)
            .execute().value
        // Without saved goals, Atlas shows the same starting goals on every screen.
        let (logs, goals) = try await (meals, active.first)
        return NutritionDay(
            date: start,
            calories: logs.compactMap(\.calories).reduce(0, +),
            proteinG: logs.compactMap(\.protein_g).reduce(0, +),
            carbsG: logs.compactMap(\.carbs_g).reduce(0, +),
            fatG: logs.compactMap(\.fat_g).reduce(0, +),
            fiberG: logs.compactMap(\.fiber_g).reduce(0, +),
            calorieGoal: goals?.daily_calorie_target ?? 2_200,
            proteinGoalG: goals?.daily_protein_target_g ?? 160,
            fiberGoalG: goals?.daily_fiber_target_g,
            status: logs.isEmpty ? "noData" : "inProgress"
        )
    }
}
