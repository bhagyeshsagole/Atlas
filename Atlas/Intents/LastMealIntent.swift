import AppIntents
import Supabase

struct LastMealIntent: AppIntent {
    static let title: LocalizedStringResource = "Last Meal"
    static let description = IntentDescription("Shows the most recent meal logged in Atlas.")

    static var parameterSummary: some ParameterSummary {
        Summary("Show my last meal")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let userId = UUID(uuidString: SupabaseService.shared.currentUserId) else {
            return .result(dialog: "Open Atlas to sign in first.")
        }
        let last = try await EntityLookup.load { try await Self.lastMeal(of: userId) }
        guard let meal = last else {
            return .result(dialog: "I couldn't find a recent meal in Atlas.")
        }

        let calories = meal.calories ?? 0
        let protein = Int((meal.protein_g ?? 0).rounded())
        let relative = meal.loggedAtDate?.formatted(.relative(presentation: .named)) ?? "recently"
        let dialog = "You last ate \(meal.description) \(relative): \(calories.formatted()) kcal and \(protein.formatted()) grams protein."
        return .result(dialog: IntentDialog(stringLiteral: dialog))
    }

    static func lastMeal(of account: UUID, in client: SupabaseClient = SupabaseService.shared.client) async throws -> FoodLog? {
        let rows: [FoodLog] = try await client
            .from("food_logs")
            .select()
            .eq("user_id", value: account.atlasId)
            .order("logged_at", ascending: false)
            .limit(1)
            .execute()
            .value
        return rows.first
    }
}
