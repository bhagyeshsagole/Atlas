import Foundation
import SwiftUI

// MARK: - NutritionGoals

struct NutritionGoals: Codable {
    let id: UUID
    let user_id: UUID
    let daily_calorie_target: Int
    let daily_protein_target_g: Int
    let daily_fiber_target_g: Int?
    let daily_calorie_floor: Int?
    let is_active: Bool

    /// Lower bound for "in range" calorie check.
    /// If not explicitly set, defaults to 200 below the daily target so the range
    /// always tracks whatever goal the user has configured.
    var calorieFloor: Int { daily_calorie_floor ?? max(0, daily_calorie_target - 200) }
}

// MARK: - NutritionDayStatus

enum NutritionDayStatus: Equatable {
    case noData        // nothing logged — no penalty
    case green         // calories in range AND protein >= target
    case yellow        // one target met, one missed
    case red           // both targets missed
    case inProgress    // today, partial data

    /// One rule for the seven-day card and the calendar. A day counts with 150 kcal over the target or 85% of the protein.
    init(meals: [FoodLog], goals: NutritionGoals?, isToday: Bool) {
        if meals.isEmpty { self = .noData; return }
        if isToday { self = .inProgress; return }
        let calories = meals.compactMap(\.calories).reduce(0, +)
        let protein = meals.compactMap(\.protein_g).reduce(0, +)
        let target = goals?.daily_calorie_target ?? 2_200
        let hasCalories = (goals?.calorieFloor ?? target - 200)...(target + 150) ~= calories
        let hasProtein = protein >= Double(goals?.daily_protein_target_g ?? 160) * 0.85
        self = hasCalories && hasProtein ? .green : hasCalories || hasProtein ? .yellow : .red
    }

    var color: Color {
        switch self {
        case .noData:      return Color.gray.opacity(0.3)
        case .green:       return Theme.readinessGreen
        case .yellow:      return Theme.readinessYellow
        case .red:         return Theme.readinessRed
        case .inProgress:  return Theme.accent.opacity(0.7)
        }
    }

    var isFilled: Bool {
        switch self {
        case .noData: return false
        default:      return true
        }
    }
}

// MARK: - FoodLog

struct FoodLog: Identifiable, Codable {
    let id: UUID
    let user_id: UUID
    let meal_type: String
    let description: String
    let calories: Int?
    let protein_g: Double?
    let carbs_g: Double?
    let fat_g: Double?
    let fiber_g: Double?
    let sugar_g: Double?
    let sodium_mg: Double?
    let saturated_fat_g: Double?
    let logged_at: String   // ISO8601 string from Supabase
    let ai_analysis: String?

    /// Parsed logged_at for display
    var loggedAtDate: Date? {
        let full = ISO8601DateFormatter()
        full.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = full.date(from: logged_at) { return d }
        let basic = ISO8601DateFormatter()
        basic.formatOptions = [.withInternetDateTime]
        return basic.date(from: logged_at)
    }

    var mealTypeLabel: String {
        switch meal_type {
        case "breakfast":    return "Breakfast"
        case "lunch":        return "Lunch"
        case "dinner":       return "Dinner"
        case "snack":        return "Snack"
        case "pre_workout":  return "Pre-Workout"
        case "post_workout": return "Post-Workout"
        default:             return meal_type.capitalized
        }
    }
}

// MARK: - AI Nutrition Estimate

struct NutritionEstimateItem {
    var name: String
    var quantity: String
    /// Estimated edible weight in grams. Drives on-device rescaling when the user
    /// edits the amount — the macros below are held at whatever value corresponds
    /// to this weight, and `scaled(toGrams:)` recomputes them locally (no re-parse).
    var grams: Double
    var calories: Int
    var protein_g: Double
    var carbs_g: Double
    var fat_g: Double
    var fiber_g: Double
    var sugar_g: Double
    var saturated_fat_g: Double
    var sodium_mg: Double
    /// How sure the assistant said it was. Nil when it didn't say.
    var confidence: Confidence? = nil

    /// True when the item carries a usable weight, so its amount can be edited
    /// and rescaled entirely on-device.
    var isRescalable: Bool { grams > 0 }

    /// Returns a copy scaled to `newGrams`, recomputing every macro from the
    /// current per-gram density. This is the crux of the "change 60g → 80g and
    /// it just updates" behaviour: the model is called once for the photo, and
    /// every later amount tweak is pure arithmetic on the device.
    func scaled(toGrams newGrams: Double) -> NutritionEstimateItem {
        guard grams > 0, newGrams >= 0 else { return self }
        let factor = newGrams / grams
        var copy = self
        copy.grams = newGrams
        copy.quantity = "\(Int(newGrams.rounded())) g"
        copy.calories = Int((Double(calories) * factor).rounded())
        copy.protein_g = ((protein_g * factor) * 10).rounded() / 10
        copy.carbs_g = ((carbs_g * factor) * 10).rounded() / 10
        copy.fat_g = ((fat_g * factor) * 10).rounded() / 10
        copy.fiber_g = ((fiber_g * factor) * 10).rounded() / 10
        copy.sugar_g = ((sugar_g * factor) * 10).rounded() / 10
        copy.saturated_fat_g = ((saturated_fat_g * factor) * 10).rounded() / 10
        copy.sodium_mg = (sodium_mg * factor).rounded()
        return copy
    }
}

struct NutritionEstimate {
    var calories: Int
    var protein_g: Double
    var carbs_g: Double
    var fat_g: Double
    var fiber_g: Double
    var sugar_g: Double
    var sodium_mg: Double
    var saturated_fat_g: Double
    var brief_note: String
    var items: [NutritionEstimateItem]
}

// MARK: - Daily Nutrition Summary

struct DailyNutritionSummary {
    let totalCalories: Int
    let totalProteinG: Double
    let totalCarbsG: Double
    let totalFatG: Double
    let totalFiberG: Double
    let totalSugarG: Double
    let totalSodiumMg: Double
    let totalSaturatedFatG: Double
    let logs: [FoodLog]

    static let empty = DailyNutritionSummary(
        totalCalories: 0,
        totalProteinG: 0,
        totalCarbsG: 0,
        totalFatG: 0,
        totalFiberG: 0,
        totalSugarG: 0,
        totalSodiumMg: 0,
        totalSaturatedFatG: 0,
        logs: []
    )
}
