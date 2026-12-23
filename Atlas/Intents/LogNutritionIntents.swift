import AppIntents
import Foundation

struct LogMealIntent: AppIntent {
    static let title: LocalizedStringResource = "Log Meal"
    static let description = IntentDescription("Opens Atlas with a meal description ready to review and log.")
    // iOS 26 gives ordinary App Intents a short execution window. Meal analysis
    // includes a network request and was being killed before the confirmation
    // dialog appeared, so the reliable path is to hand the text to the app.
    static let openAppWhenRun = true

    @Parameter(
        title: "Meal",
        description: "Describe the food, portions, and any known macros.",
        requestValueDialog: "What did you eat?"
    )
    var mealDescription: String

    static var parameterSummary: some ParameterSummary {
        Summary("Log \(\.$mealDescription)")
    }

    init() {}

    init(mealDescription: String) {
        self.mealDescription = mealDescription
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let text = mealDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw $mealDescription.needsValueError("What did you eat?") }

        if #unavailable(iOS 27) {
            let router = AppDeepLinkRouter.shared
            router.pendingMealDescription = text
            router.pendingAction = .logMeal
            return .result(dialog: "Opening Atlas to review and log \(text).")
        }

        guard let userId = UUID(uuidString: SupabaseService.shared.currentUserId) else {
            throw needsToContinueInForegroundError("Open Atlas to sign in before logging a meal.")
        }

        let service = NutritionService.shared
        guard let estimate = await estimateNutrition(description: text, using: service) else {
            AppDeepLinkRouter.shared.pendingMealDescription = text
            AppDeepLinkRouter.shared.pendingAction = .logMeal
            throw needsToContinueInForegroundError(
                "I couldn't estimate that meal right now. Continue in Atlas to review it."
            )
        }

        let confirmation = "I estimated \(estimate.calories.formatted()) kcal, \(Int(estimate.protein_g.rounded()).formatted()) grams protein, \(Int(estimate.carbs_g.rounded()).formatted()) grams carbs, and \(Int(estimate.fat_g.rounded()).formatted()) grams fat. Save this meal?"
        try await requestConfirmation(
            actionName: .log,
            dialog: IntentDialog(stringLiteral: confirmation)
        )

        do {
            try await service.logMeal(
                userId: userId,
                mealType: Self.mealType(for: Date()),
                description: text,
                calories: estimate.calories,
                proteinG: estimate.protein_g,
                carbsG: estimate.carbs_g,
                fatG: estimate.fat_g,
                fiberG: estimate.fiber_g,
                sugarG: estimate.sugar_g,
                sodiumMg: estimate.sodium_mg,
                saturatedFatG: estimate.saturated_fat_g,
                aiAnalysis: estimate.brief_note
            )
            NotificationService.shared.cancelEveningReminderForToday()
            return .result(
                dialog: "Logged \(text): \(estimate.calories.formatted()) kcal and \(Int(estimate.protein_g.rounded()).formatted()) grams protein."
            )
        } catch {
            AppDeepLinkRouter.shared.pendingMealDescription = text
            AppDeepLinkRouter.shared.pendingAction = .logMeal
            throw needsToContinueInForegroundError("I couldn't save that meal. Continue in Atlas to try again.")
        }
    }

    /// AI estimation is a network round-trip to Claude and routinely outruns Siri's default
    /// budget for an intent. On iOS 27 `performBackgroundTask` buys that time properly instead
    /// of racing the system and falling back to the foreground handoff.
    @MainActor
    private func estimateNutrition(
        description: String,
        using service: NutritionService
    ) async -> NutritionEstimate? {
        guard #available(iOS 27, *) else {
            return await service.estimateNutrition(description: description)
        }
        return try? await performBackgroundTask {
            await service.estimateNutrition(description: description)
        }
    }

    static func mealType(for date: Date, calendar: Calendar = .current) -> String {
        switch calendar.component(.hour, from: date) {
        case ..<11: return "breakfast"
        case 11..<15: return "lunch"
        case 15..<21: return "dinner"
        default: return "snack"
        }
    }
}

@available(iOS 27, *)
extension LogMealIntent: LongRunningIntent {}

struct LogMacrosIntent: AppIntent {
    static let title: LocalizedStringResource = "Log Macros"
    static let description = IntentDescription("Quickly logs calories and macros in Atlas.")

    @Parameter(title: "Calories", requestValueDialog: "How many calories?")
    var calories: Int?

    @Parameter(title: "Protein", requestValueDialog: "How many grams of protein?")
    var proteinG: Int?

    @Parameter(title: "Carbs") var carbsG: Int?
    @Parameter(title: "Fat") var fatG: Int?
    @Parameter(title: "Fiber") var fiberG: Int?

    static var parameterSummary: some ParameterSummary {
        Summary("Log \(\.$calories) calories and \(\.$proteinG) grams protein")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let resolvedCalories: Int
        if let calories { resolvedCalories = calories } else { resolvedCalories = try await $calories.requestValue("How many calories?") }
        let resolvedProtein: Int
        if let proteinG { resolvedProtein = proteinG } else { resolvedProtein = try await $proteinG.requestValue("How many grams of protein?") }
        guard let userId = UUID(uuidString: SupabaseService.shared.currentUserId) else {
            throw needsToContinueInForegroundError("Open Atlas to sign in before logging macros.")
        }

        let entry = MacroEntry(calories: resolvedCalories, proteinG: Double(resolvedProtein),
                               carbsG: carbsG.map(Double.init), fatG: fatG.map(Double.init), fiberG: fiberG.map(Double.init))
        guard entry.isPossible else { throw $calories.needsValueError("Calories and macros can't be below zero. How many calories?") }
        if entry.isUnusual {
            try await requestConfirmation(actionName: .log, dialog: IntentDialog(stringLiteral: Self.unusualDialog(entry)))
        }

        do {
            try await NutritionService.shared.logMeal(
                userId: userId,
                mealType: LogMealIntent.mealType(for: Date()),
                description: "Logged via Siri",
                calories: entry.calories,
                proteinG: entry.proteinG,
                carbsG: entry.carbsG,
                fatG: entry.fatG,
                fiberG: entry.fiberG,
                aiAnalysis: nil
            )
            NotificationService.shared.cancelEveningReminderForToday()
            return .result(
                dialog: "Logged \(resolvedCalories.formatted()) calories and \(resolvedProtein.formatted()) grams protein in Atlas."
            )
        } catch {
            throw needsToContinueInForegroundError("I couldn't save those macros. Continue in Atlas to try again.")
        }
    }

    /// Names every amount, because any of them can be the wrong one.
    static func unusualDialog(_ entry: MacroEntry) -> String {
        let grams = [("protein", entry.proteinG), ("carbs", entry.carbsG), ("fat", entry.fatG), ("fiber", entry.fiberG)]
            .compactMap { name, value in value.map { "\(Int($0.rounded()).formatted()) grams \(name)" } }
        let amounts = ["\(entry.calories.formatted()) calories"] + grams
        return "That's \(amounts.formatted(.list(type: .and))). Log it anyway?"
    }
}
