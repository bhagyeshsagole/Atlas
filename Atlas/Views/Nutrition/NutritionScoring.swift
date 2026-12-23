import SwiftUI

// MARK: - NutritionScoring
// Shared deterministic score/analysis logic for the Nutrition tab.

enum NutritionScoring {

    struct MealScore {
        let value: Int        // 0-100
        let label: String
        let suggestion: String
        let color: Color
    }

    enum CheckStatus { case good, watch, high, low }

    struct NutritionCheck {
        let label: String
        let status: CheckStatus
        let detail: String
    }

    private struct Targets {
        let calories: Int
        let calorieFloor: Int
        let protein: Int
        let fiber: Double
        let carbs: Int
        let fat: Int
        let sodiumCap: Double
        let sugarCap: Double
        let saturatedFatCap: Double
    }

    private struct Driver {
        let severity: Double
        let text: String
    }

    static func mealScore(summary: DailyNutritionSummary, goals: NutritionGoals?) -> MealScore {
        let targets = makeTargets(goals: goals)
        let cals = summary.totalCalories

        if cals == 0 {
            return MealScore(
                value: 0,
                label: "Not started",
                suggestion: "Log your first meal so Atlas can judge calories, protein, fiber, and quality.",
                color: Theme.textSecondary
            )
        }

        let calorieScore = calorieAdherenceScore(
            calories: cals,
            floor: targets.calorieFloor,
            target: targets.calories
        ) * 30.0
        let proteinScore = min(summary.totalProteinG / Double(max(targets.protein, 1)), 1.0) * 25.0
        let fiberScore = fiberQualityScore(summary: summary, target: targets.fiber) * 15.0
        let qualityScore = nutrientQualityScore(summary: summary, targets: targets) * 20.0
        let mealScore = mealWindowScore(summary.logs) * 10.0

        let rawScore = calorieScore + proteinScore + fiberScore + qualityScore + mealScore
        let clamped = min(100, max(0, Int(rawScore.rounded())))

        let label: String
        let color: Color
        switch clamped {
        case 85...: label = "Excellent"; color = Theme.readinessGreen
        case 70...: label = "Strong";    color = Theme.readinessGreen.opacity(0.9)
        case 55...: label = "Fair";      color = Theme.readinessYellow
        default:    label = "Needs work"; color = Theme.readinessRed
        }

        return MealScore(
            value: clamped,
            label: label,
            suggestion: primarySuggestion(summary: summary, targets: targets, score: clamped),
            color: color
        )
    }

    // MARK: - Nutrition Checks

    static func nutritionChecks(summary: DailyNutritionSummary, goals: NutritionGoals?) -> [NutritionCheck] {
        guard summary.totalCalories > 0 else { return [] }

        var checks: [NutritionCheck] = []
        let targets = makeTargets(goals: goals)

        let proteinRemaining = max(0, targets.protein - Int(summary.totalProteinG.rounded()))
        let proFraction = summary.totalProteinG / Double(max(targets.protein, 1))
        if proFraction >= 0.95 {
            checks.append(.init(
                label: "Protein",
                status: .good,
                detail: "\(Int(summary.totalProteinG))g - target covered"
            ))
        } else if proFraction >= 0.70 {
            checks.append(.init(
                label: "Protein",
                status: .watch,
                detail: "\(Int(summary.totalProteinG))g - add ~\(proteinRemaining)g lean protein"
            ))
        } else {
            checks.append(.init(
                label: "Protein",
                status: .low,
                detail: "\(Int(summary.totalProteinG))g - build the next meal around protein"
            ))
        }

        if summary.totalCalories > targets.calories + 250 {
            checks.append(.init(
                label: "Calories",
                status: .high,
                detail: "\(summary.totalCalories) kcal - \(summary.totalCalories - targets.calories) over target"
            ))
        } else if summary.totalCalories < targets.calorieFloor - 250 {
            checks.append(.init(
                label: "Calories",
                status: .low,
                detail: "\(summary.totalCalories) kcal - add a real meal, not just a snack"
            ))
        } else if summary.totalCalories < targets.calorieFloor {
            checks.append(.init(
                label: "Calories",
                status: .watch,
                detail: "\(summary.totalCalories) kcal - \(targets.calorieFloor - summary.totalCalories) to floor"
            ))
        } else {
            checks.append(.init(
                label: "Calories",
                status: .good,
                detail: "\(summary.totalCalories) kcal - inside your target range"
            ))
        }

        if summary.totalFiberG > 0 {
            let fiberRemaining = max(0, Int((targets.fiber - summary.totalFiberG).rounded()))
            if summary.totalFiberG >= targets.fiber {
                checks.append(.init(
                    label: "Fiber",
                    status: .good,
                    detail: "\(Int(summary.totalFiberG))g - plants and carbs are doing their job"
                ))
            } else if summary.totalFiberG >= targets.fiber * 0.70 {
                checks.append(.init(
                    label: "Fiber",
                    status: .watch,
                    detail: "\(Int(summary.totalFiberG))g - add ~\(fiberRemaining)g from fruit, beans, or veg"
                ))
            } else {
                checks.append(.init(
                    label: "Fiber",
                    status: .low,
                    detail: "\(Int(summary.totalFiberG))g - use beans, oats, berries, or leafy greens"
                ))
            }
        }

        if summary.totalCalories >= 600 {
            checks.append(macroBalanceCheck(summary: summary, targets: targets))
        }

        if summary.totalSugarG > 0 {
            if summary.totalSugarG <= targets.sugarCap {
                checks.append(.init(
                    label: "Sugar",
                    status: .good,
                    detail: "\(Int(summary.totalSugarG))g - reasonable for the day"
                ))
            } else if summary.totalSugarG <= targets.sugarCap * 1.5 {
                checks.append(.init(
                    label: "Sugar",
                    status: .watch,
                    detail: "\(Int(summary.totalSugarG))g - keep the next meal unsweetened"
                ))
            } else {
                checks.append(.init(
                    label: "Sugar",
                    status: .high,
                    detail: "\(Int(summary.totalSugarG))g - cut sweet drinks and desserts next"
                ))
            }
        }

        if summary.totalSodiumMg > 0 {
            if summary.totalSodiumMg <= targets.sodiumCap {
                checks.append(.init(
                    label: "Sodium",
                    status: .good,
                    detail: "\(Int(summary.totalSodiumMg))mg - within the daily cap"
                ))
            } else if summary.totalSodiumMg <= targets.sodiumCap + 700 {
                checks.append(.init(
                    label: "Sodium",
                    status: .watch,
                    detail: "\(Int(summary.totalSodiumMg))mg - go lower sodium from here"
                ))
            } else {
                checks.append(.init(
                    label: "Sodium",
                    status: .high,
                    detail: "\(Int(summary.totalSodiumMg))mg - avoid salty packaged foods next"
                ))
            }
        }

        if summary.totalSaturatedFatG > 0 {
            if summary.totalSaturatedFatG <= targets.saturatedFatCap {
                checks.append(.init(
                    label: "Saturated fat",
                    status: .good,
                    detail: "\(Int(summary.totalSaturatedFatG))g - within the daily limit"
                ))
            } else if summary.totalSaturatedFatG <= targets.saturatedFatCap * 1.25 {
                checks.append(.init(
                    label: "Saturated fat",
                    status: .watch,
                    detail: "\(Int(summary.totalSaturatedFatG))g - choose leaner fats next"
                ))
            } else {
                checks.append(.init(
                    label: "Saturated fat",
                    status: .high,
                    detail: "\(Int(summary.totalSaturatedFatG))g - swap fried/creamy foods for lean protein"
                ))
            }
        }

        return checks
    }

    // MARK: - Top Offenders

    static func topOffenders(summary: DailyNutritionSummary, goals: NutritionGoals?) -> [String] {
        guard summary.totalCalories > 0 else { return [] }

        let targets = makeTargets(goals: goals)
        var drivers: [Driver] = []

        if summary.totalCalories > targets.calories + 100 {
            drivers += topLogs(summary.logs, keyPath: \.calories, cap: targets.calories) { log, value in
                "\(trimmed(log.description)) - \(value) kcal"
            }
        }

        if summary.totalSodiumMg > targets.sodiumCap {
            drivers += topLogs(summary.logs, keyPath: \.sodium_mg, cap: targets.sodiumCap) { log, value in
                "\(trimmed(log.description)) - \(Int(value))mg sodium"
            }
        }

        if summary.totalSugarG > targets.sugarCap {
            drivers += topLogs(summary.logs, keyPath: \.sugar_g, cap: targets.sugarCap) { log, value in
                "\(trimmed(log.description)) - \(Int(value))g sugar"
            }
        }

        if summary.totalSaturatedFatG > targets.saturatedFatCap {
            drivers += topLogs(summary.logs, keyPath: \.saturated_fat_g, cap: targets.saturatedFatCap) { log, value in
                "\(trimmed(log.description)) - \(Int(value))g sat fat"
            }
        }

        return Array(
            drivers
                .sorted { $0.severity > $1.severity }
                .map(\.text)
                .prefix(3)
        )
    }

    // MARK: - Next Step Suggestions

    static func nextSteps(summary: DailyNutritionSummary, goals: NutritionGoals?) -> [String] {
        guard summary.totalCalories > 0 else {
            return ["Log a meal with calories and protein so the analysis can give useful food targets."]
        }

        let targets = makeTargets(goals: goals)
        let caloriesLeft = targets.calories - summary.totalCalories
        let proteinLeft = max(0, targets.protein - Int(summary.totalProteinG.rounded()))
        let fiberLeft = max(0, Int((targets.fiber - summary.totalFiberG).rounded()))
        var steps: [String] = []

        if caloriesLeft <= 150, proteinLeft >= 25 {
            steps.append("Use lean protein next: chicken breast, tuna, egg whites, Greek yogurt, tofu, or whey.")
        } else if summary.totalCalories < targets.calorieFloor - 250 {
            steps.append("Add a balanced meal: 30-45g protein, a carb like rice/oats/potatoes, and produce.")
        } else if caloriesLeft > 350, proteinLeft >= 25 {
            steps.append("Next meal target: ~\(min(caloriesLeft, 650)) kcal with \(min(proteinLeft, 45))g protein.")
        } else if proteinLeft >= 20 {
            steps.append("Close the protein gap with ~\(proteinLeft)g from chicken, fish, Greek yogurt, tofu, or eggs.")
        }

        if fiberLeft >= 8 {
            steps.append("Add fiber today: beans, lentils, oats, berries, apples, vegetables, or whole-grain bread.")
        }

        if summary.totalSodiumMg > targets.sodiumCap + 700 {
            steps.append("Keep the rest low sodium: avoid deli meat, instant noodles, chips, and salty sauces.")
        } else if summary.totalSodiumMg > targets.sodiumCap {
            steps.append("Choose whole-food meals from here and drink water; sodium is already above target.")
        }

        if summary.totalSugarG > targets.sugarCap * 1.5 {
            steps.append("Skip sweet drinks and dessert next; use fruit plus protein if you want something sweet.")
        }

        if summary.totalSaturatedFatG > targets.saturatedFatCap {
            steps.append("Make the next fat source unsaturated: olive oil, avocado, nuts, or fatty fish.")
        }

        if summary.totalCalories > targets.calories + 250 {
            steps.append("Tomorrow, return to your normal target and make the first meal protein plus plants.")
        }

        if steps.isEmpty {
            steps.append("Keep the next meal similar: protein anchored, mostly whole foods, and a high-fiber side.")
        }

        return Array(steps.prefix(4))
    }

    // MARK: - Tomorrow Target

    static func tomorrowTarget(summary: DailyNutritionSummary, goals: NutritionGoals?) -> Int? {
        let calTarget = goals?.daily_calorie_target ?? 2200
        guard summary.totalCalories > calTarget else { return nil }
        let overage = summary.totalCalories - calTarget
        return max(1200, calTarget - overage)
    }

    static func tomorrowTargetLabel(summary: DailyNutritionSummary, goals: NutritionGoals?) -> String? {
        guard let kcal = tomorrowTarget(summary: summary, goals: goals) else { return nil }
        let calTarget = goals?.daily_calorie_target ?? 2200
        let overage = summary.totalCalories - calTarget
        return "\(kcal) kcal  (offset for \(overage) kcal over today)"
    }

    // MARK: - Day Summary (wins / misses)

    struct DaySummary {
        let wins: [String]
        let misses: [String]
    }

    static func daySummary(summary: DailyNutritionSummary, goals: NutritionGoals?) -> DaySummary {
        guard summary.totalCalories > 0 else {
            return DaySummary(wins: [], misses: ["Nothing logged yet."])
        }
        let targets = makeTargets(goals: goals)
        var wins: [String] = []
        var misses: [String] = []

        // Protein
        let proFraction = summary.totalProteinG / Double(max(targets.protein, 1))
        if proFraction >= 1.0 {
            wins.append("Protein target hit: \(Int(summary.totalProteinG))g of \(targets.protein)g")
        } else if proFraction >= 0.88 {
            wins.append("Close to protein target: \(Int(summary.totalProteinG))g of \(targets.protein)g")
        } else {
            misses.append("Protein short: \(Int(summary.totalProteinG))g of \(targets.protein)g target")
        }

        // Calories
        if summary.totalCalories >= targets.calorieFloor && summary.totalCalories <= targets.calories {
            wins.append("Calories on target: \(summary.totalCalories) kcal in range")
        } else if summary.totalCalories < targets.calorieFloor - 300 {
            misses.append("Under-fueled: \(summary.totalCalories) kcal, \(targets.calorieFloor - summary.totalCalories) below floor")
        } else if summary.totalCalories > targets.calories + 300 {
            misses.append("Over calorie target: \(summary.totalCalories - targets.calories) kcal over")
        } else if summary.totalCalories >= targets.calorieFloor - 100 {
            wins.append("Calories close to target: \(summary.totalCalories) kcal")
        }

        // Fiber
        if summary.totalFiberG > 0 {
            if summary.totalFiberG >= targets.fiber {
                wins.append("Fiber goal hit: \(Int(summary.totalFiberG))g")
            } else if summary.totalFiberG < targets.fiber * 0.5 {
                misses.append("Fiber low: \(Int(summary.totalFiberG))g of \(Int(targets.fiber))g target")
            }
        }

        // Sodium
        if summary.totalSodiumMg > targets.sodiumCap + 700 {
            misses.append("Sodium over limit: \(Int(summary.totalSodiumMg))mg vs \(Int(targets.sodiumCap))mg cap")
        } else if summary.totalSodiumMg > 0 && summary.totalSodiumMg <= targets.sodiumCap {
            wins.append("Sodium in check: \(Int(summary.totalSodiumMg))mg")
        }

        // Sugar
        if summary.totalSugarG > targets.sugarCap * 1.5 {
            misses.append("Added sugar elevated: \(Int(summary.totalSugarG))g vs \(Int(targets.sugarCap))g target")
        }

        // Saturated fat
        if summary.totalSaturatedFatG > targets.saturatedFatCap * 1.25 {
            misses.append("Saturated fat high: \(Int(summary.totalSaturatedFatG))g")
        }

        // Meal spread
        if summary.logs.count >= 3 {
            wins.append("Good meal distribution: \(summary.logs.count) meals logged today")
        }

        return DaySummary(wins: Array(wins.prefix(4)), misses: Array(misses.prefix(4)))
    }

    // MARK: - Next Meal Idea

    static func nextMealIdea(summary: DailyNutritionSummary, goals: NutritionGoals?) -> String {
        let targets = makeTargets(goals: goals)
        let caloriesLeft = targets.calories - summary.totalCalories
        let proteinLeft = max(0, targets.protein - Int(summary.totalProteinG.rounded()))

        if caloriesLeft < -100 {
            return "You're over your calorie target. If you eat again, keep it very light: raw vegetables, black coffee, or a few almonds."
        }
        if caloriesLeft <= 200 && proteinLeft >= 20 {
            return "Lean protein only: 150g cottage cheese (~\(min(proteinLeft, 20))g protein, ~130 kcal) or 100g canned tuna (~25g protein, 120 kcal)."
        }
        if caloriesLeft > 600 && proteinLeft >= 30 {
            return "A full balanced meal works: 200g chicken breast + 150g rice + greens. Aim for ~\(min(caloriesLeft, 700)) kcal and \(min(proteinLeft, 45))g protein."
        }
        if proteinLeft >= 25 {
            return "Protein-first: 4 eggs + 1 slice whole-grain toast (~30g protein, 350 kcal), or 200g Greek yogurt + berries (~18g protein, 180 kcal)."
        }
        if caloriesLeft > 300 {
            return "A balanced plate: lean protein + quality carb + vegetables. Roughly \(caloriesLeft) kcal remaining."
        }
        return "Keep it consistent: lean protein, a quality carb, and vegetables."
    }

    // MARK: - Private Scoring Helpers

    private static func makeTargets(goals: NutritionGoals?) -> Targets {
        let calories = goals?.daily_calorie_target ?? 2200
        let fiber = Double(goals?.daily_fiber_target_g ?? 30)
        return Targets(
            calories: calories,
            calorieFloor: goals?.calorieFloor ?? max(0, calories - 200),
            protein: goals?.daily_protein_target_g ?? 160,
            fiber: fiber,
            carbs: Int(Double(calories) * 0.40 / 4.0),
            fat: Int(Double(calories) * 0.30 / 9.0),
            sodiumCap: 2300,
            sugarCap: 36,
            saturatedFatCap: max(10, Double(calories) * 0.10 / 9.0)
        )
    }

    private static func calorieAdherenceScore(calories: Int, floor: Int, target: Int) -> Double {
        if calories >= floor && calories <= target { return 1.0 }

        if calories < floor {
            let shortfall = Double(floor - calories)
            let tolerance = Double(max(floor, 1)) * 0.45
            return max(0, 1.0 - shortfall / tolerance)
        }

        let excess = Double(calories - target)
        let tolerance = Double(max(target, 1)) * 0.35
        return max(0, 1.0 - excess / tolerance)
    }

    private static func fiberQualityScore(summary: DailyNutritionSummary, target: Double) -> Double {
        guard summary.totalFiberG > 0 else { return 0.45 }
        return min(summary.totalFiberG / max(target, 1), 1.0)
    }

    private static func nutrientQualityScore(summary: DailyNutritionSummary, targets: Targets) -> Double {
        var score = 1.0

        if summary.totalSodiumMg > targets.sodiumCap {
            score -= min(0.35, (summary.totalSodiumMg - targets.sodiumCap) / 2500.0)
        }
        if summary.totalSugarG > targets.sugarCap {
            score -= min(0.25, (summary.totalSugarG - targets.sugarCap) / 100.0)
        }
        if summary.totalSaturatedFatG > targets.saturatedFatCap {
            score -= min(0.25, (summary.totalSaturatedFatG - targets.saturatedFatCap) / 45.0)
        }

        return max(0, score)
    }

    private static func mealWindowScore(_ logs: [FoodLog]) -> Double {
        let windows = mealWindowCount(logs)
        switch windows {
        case 0: return 0
        case 1: return 0.45
        case 2: return 0.75
        default: return 1.0
        }
    }

    private static func mealWindowCount(_ logs: [FoodLog]) -> Int {
        let keys = logs.map { log -> String in
            guard let date = log.loggedAtDate else { return log.meal_type }
            let components = Calendar.current.dateComponents([.year, .month, .day, .hour], from: date)
            return "\(log.meal_type)-\(components.year ?? 0)-\(components.month ?? 0)-\(components.day ?? 0)-\(components.hour ?? 0)"
        }
        return Set(keys).count
    }

    private static func primarySuggestion(summary: DailyNutritionSummary, targets: Targets, score: Int) -> String {
        let caloriesLeft = targets.calories - summary.totalCalories
        let proteinLeft = max(0, targets.protein - Int(summary.totalProteinG.rounded()))

        if caloriesLeft <= 150, proteinLeft >= 25 {
            return "Calories are tight but protein is short - choose lean protein only next."
        }
        if summary.totalCalories < targets.calorieFloor - 250 {
            return "You're under-fueled - add a complete meal with protein, carbs, and produce."
        }
        if proteinLeft >= 35 {
            return "Protein is the limiter - add chicken, fish, Greek yogurt, tofu, eggs, or whey."
        }
        if summary.totalFiberG > 0, summary.totalFiberG < targets.fiber * 0.65 {
            return "Fiber is low - add beans, oats, berries, whole grains, or vegetables."
        }
        if summary.totalSodiumMg > targets.sodiumCap + 700 {
            return "Sodium is high - keep the rest of the day whole-food and low-salt."
        }
        if summary.totalSugarG > targets.sugarCap * 1.5 {
            return "Sugar is high - skip sweet drinks and pair fruit with protein."
        }
        if summary.totalSaturatedFatG > targets.saturatedFatCap {
            return "Saturated fat is high - choose lean protein and unsaturated fats next."
        }
        if summary.totalCalories > targets.calories + 250 {
            return "Calories are over - make the next choice lean, high-protein, and vegetable-heavy."
        }
        return score >= 85
            ? "Strong day - keep protein steady and use mostly whole-food carbs and fats."
            : "Good base - tighten the next meal around protein, fiber, and minimally processed foods."
    }

    private static func macroBalanceCheck(summary: DailyNutritionSummary, targets: Targets) -> NutritionCheck {
        let macroCalories = summary.totalProteinG * 4.0 + summary.totalCarbsG * 4.0 + summary.totalFatG * 9.0
        guard macroCalories > 0 else {
            return .init(label: "Macro split", status: .watch, detail: "Add macros for better analysis")
        }

        let proteinPct = (summary.totalProteinG * 4.0) / macroCalories
        let fatPct = (summary.totalFatG * 9.0) / macroCalories
        let carbsPct = (summary.totalCarbsG * 4.0) / macroCalories

        if proteinPct >= 0.22 && fatPct <= 0.40 {
            return .init(
                label: "Macro split",
                status: .good,
                detail: "\(percent(proteinPct)) protein, \(percent(carbsPct)) carbs, \(percent(fatPct)) fat"
            )
        }
        if proteinPct < 0.18 {
            return .init(
                label: "Macro split",
                status: .low,
                detail: "\(percent(proteinPct)) protein - shift the next meal toward lean protein"
            )
        }
        if fatPct > 0.45 {
            return .init(
                label: "Macro split",
                status: .watch,
                detail: "\(percent(fatPct)) fat - use leaner protein and more produce next"
            )
        }
        let carbsGap = max(0, targets.carbs - Int(summary.totalCarbsG.rounded()))
        return .init(
            label: "Macro split",
            status: .watch,
            detail: "Could use steadier carbs - ~\(carbsGap)g left by target"
        )
    }

    private static func topLogs<Value: BinaryInteger>(
        _ logs: [FoodLog],
        keyPath: KeyPath<FoodLog, Value?>,
        cap: Int,
        formatter: (FoodLog, Int) -> String
    ) -> [Driver] {
        logs.compactMap { log -> Driver? in
            guard let raw = log[keyPath: keyPath] else { return nil }
            let value = Int(raw)
            guard value > 0 else { return nil }
            return Driver(severity: Double(value) / Double(max(cap, 1)), text: formatter(log, value))
        }
        .sorted { $0.severity > $1.severity }
        .prefix(2)
        .map { $0 }
    }

    private static func topLogs(
        _ logs: [FoodLog],
        keyPath: KeyPath<FoodLog, Double?>,
        cap: Double,
        formatter: (FoodLog, Double) -> String
    ) -> [Driver] {
        logs.compactMap { log -> Driver? in
            guard let value = log[keyPath: keyPath], value > 0 else { return nil }
            return Driver(severity: value / max(cap, 1), text: formatter(log, value))
        }
        .sorted { $0.severity > $1.severity }
        .prefix(2)
        .map { $0 }
    }

    private static func trimmed(_ text: String) -> String {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count > 42 else { return cleaned }
        return "\(cleaned.prefix(39))..."
    }

    private static func percent(_ value: Double) -> String {
        "\(Int((value * 100).rounded()))%"
    }
}
