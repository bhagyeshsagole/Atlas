import Foundation
import Testing
@testable import Atlas

@Suite("Nutrition estimate scaling")
struct NutritionEstimateScalingTests {
    @Test("doubling grams doubles calories and macros")
    func doublesValues() {
        let scaled = NutritionEstimateItem.fixture().scaled(toGrams: 200)
        #expect(scaled.grams == 200)
        #expect(scaled.quantity == "200 g")
        #expect(scaled.calories == 400)
        #expect(scaled.protein_g == 60)
        #expect(scaled.sodium_mg == 600)
    }

    @Test("halving grams halves every tracked nutrient")
    func halvesEveryNutrient() {
        let scaled = NutritionEstimateItem.fixture().scaled(toGrams: 50)
        #expect(scaled.calories == 100)
        #expect(scaled.protein_g == 15)
        #expect(scaled.carbs_g == 5)
        #expect(scaled.fat_g == 2.5)
        #expect(scaled.fiber_g == 1)
        #expect(scaled.sugar_g == 0.5)
        #expect(scaled.saturated_fat_g == 0.8)
        #expect(scaled.sodium_mg == 150)
    }

    @Test("scaling to zero clears nutrients")
    func scalesToZero() {
        let scaled = NutritionEstimateItem.fixture().scaled(toGrams: 0)
        #expect(scaled.grams == 0)
        #expect(scaled.calories == 0)
        #expect(scaled.protein_g == 0)
        #expect(scaled.quantity == "0 g")
    }

    @Test("negative target grams leave item unchanged")
    func rejectsNegativeTarget() {
        let original = NutritionEstimateItem.fixture()
        let scaled = original.scaled(toGrams: -10)
        #expect(scaled.grams == original.grams)
        #expect(scaled.calories == original.calories)
        #expect(scaled.quantity == original.quantity)
    }

    @Test("an item without source grams cannot be rescaled")
    func rejectsMissingSourceWeight() {
        let original = NutritionEstimateItem.fixture(grams: 0)
        let scaled = original.scaled(toGrams: 80)
        #expect(!original.isRescalable)
        #expect(scaled.grams == 0)
        #expect(scaled.calories == original.calories)
    }

    @Test("fractional results follow calorie and one-decimal macro rounding")
    func roundsPredictably() {
        let original = NutritionEstimateItem.fixture(
            grams: 60,
            calories: 101,
            proteinG: 7.3,
            sodiumMg: 101
        )
        let scaled = original.scaled(toGrams: 80)
        #expect(scaled.quantity == "80 g")
        #expect(scaled.calories == 135)
        #expect(scaled.protein_g == 9.7)
        #expect(scaled.sodium_mg == 135)
    }
}

@MainActor
@Suite("Claude nutrition response parsing", .serialized)
struct NutritionEstimateParsingTests {
    private let service = NutritionService.shared

    private func responseData(_ text: String) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "content": [["text": text]]
        ])
    }

    @Test("decodes total and item happy path")
    func decodesHappyPath() throws {
        let data = try responseData(#"{"items":[{"name":"Rice","quantity":"150 g","grams":150,"calories":200,"protein_g":4,"carbs_g":45,"fat_g":1}],"total":{"calories":200,"protein_g":4,"carbs_g":45,"fat_g":1},"brief_note":"Balanced base."}"#)
        let estimate = try #require(service.decodeEstimate(from: data))
        #expect(estimate.calories == 200)
        #expect(estimate.items.count == 1)
        #expect(estimate.items[0].grams == 150)
        #expect(estimate.brief_note == "Balanced base.")
    }

    @Test("extracts JSON surrounded by Claude prose and fences")
    func extractsEmbeddedJSON() throws {
        let data = try responseData("Here is the estimate:\n```json\n{\"calories\":420,\"protein_g\":30}\n```\nHope this helps.")
        let estimate = try #require(service.decodeEstimate(from: data))
        #expect(estimate.calories == 420)
        #expect(estimate.protein_g == 30)
    }

    @Test("accepts alternate keys and numeric strings")
    func acceptsAlternateKeys() throws {
        let data = try responseData(#"{"items":[{"name":"Dal","quantity":"1 bowl","weight_g":"240","kcal":"360","protein":"18","carbohydrates":"52","fat":"9","fiber":"11","sodium":"480","satFat":"2"}]}"#)
        let estimate = try #require(service.decodeEstimate(from: data))
        let item = try #require(estimate.items.first)
        #expect(item.grams == 240)
        #expect(item.calories == 360)
        #expect(item.protein_g == 18)
        #expect(item.carbs_g == 52)
        #expect(item.saturated_fat_g == 2)
    }

    @Test("derives missing grams from a simple quantity string")
    func derivesGramsFromSimpleQuantity() throws {
        let data = try responseData(#"{"items":[{"name":"Potato","quantity":"200g cooked","calories":170,"carbs_g":39}]}"#)
        let estimate = try #require(service.decodeEstimate(from: data))
        #expect(estimate.items.first?.grams == 200)
        #expect(estimate.items.first?.isRescalable == true)
    }

    @Test("derives missing grams from grams embedded in quantity text")
    func derivesEmbeddedGrams() throws {
        let data = try responseData(#"{"items":[{"name":"Yogurt","quantity":"1 cup (about 240 g)","calories":150,"protein_g":12}]}"#)
        let estimate = try #require(service.decodeEstimate(from: data))
        #expect(estimate.items.first?.grams == 240)
    }

    @Test("sums items when total block is missing")
    func sumsItemsWithoutTotal() throws {
        let data = try responseData(#"{"items":[{"name":"A","quantity":"100 g","calories":100,"protein_g":10},{"name":"B","quantity":"100 g","calories":250,"protein_g":20}]}"#)
        let estimate = try #require(service.decodeEstimate(from: data))
        #expect(estimate.calories == 350)
        #expect(estimate.protein_g == 30)
    }

    @Test("reconciles a materially divergent total in favor of item sums")
    func reconcilesDivergentTotal() throws {
        let data = try responseData(#"{"items":[{"name":"A","calories":200,"protein_g":10},{"name":"B","calories":250,"protein_g":15}],"total":{"calories":900,"protein_g":80}}"#)
        let estimate = try #require(service.decodeEstimate(from: data))
        #expect(estimate.calories == 450)
        #expect(estimate.protein_g == 25)
    }

    @Test("keeps a close explicit total instead of introducing rounding drift")
    func preservesCloseTotal() throws {
        let data = try responseData(#"{"items":[{"name":"A","calories":200},{"name":"B","calories":250}],"total":{"calories":480,"protein_g":22}}"#)
        let estimate = try #require(service.decodeEstimate(from: data))
        #expect(estimate.calories == 480)
        #expect(estimate.protein_g == 22)
    }

    @Test("decodes legacy flat response")
    func decodesFlatResponse() throws {
        let data = try responseData(#"{"calories":510,"protein":"35","carbohydrates_g":60,"fat":14,"analysis":"  Useful note.  "}"#)
        let estimate = try #require(service.decodeEstimate(from: data))
        #expect(estimate.calories == 510)
        #expect(estimate.protein_g == 35)
        #expect(estimate.carbs_g == 60)
        #expect(estimate.brief_note == "Useful note.")
    }

    @Test("garbage proxy envelope returns nil and a readable error")
    func rejectsGarbageEnvelope() {
        service.lastEstimateError = nil
        let estimate = service.decodeEstimate(from: Data("not json".utf8))
        #expect(estimate == nil)
        #expect(service.lastEstimateError == "Couldn't read the AI response. Please try again.")
    }

    @Test("content without a JSON object returns nil")
    func rejectsContentWithoutJSON() throws {
        service.lastEstimateError = nil
        let estimate = service.decodeEstimate(from: try responseData("No estimate available"))
        #expect(estimate == nil)
        #expect(service.lastEstimateError == "Couldn't read the AI response. Please try again.")
    }

    @Test("zero-calorie parsed response returns estimation-specific error")
    func rejectsZeroCalories() throws {
        service.lastEstimateError = nil
        let estimate = service.decodeEstimate(from: try responseData(#"{"protein_g":20}"#))
        #expect(estimate == nil)
        #expect(service.lastEstimateError?.contains("couldn't estimate nutrition") == true)
    }
}

@MainActor
@Suite("Nutrition score", .serialized)
struct NutritionScoreTests {
    private let service = NutritionService.shared
    private let goals = NutritionGoals.fixture()

    @Test("empty logs have no score")
    func emptyLogsHaveNoScore() {
        let result = service.nutritionScore(logs: [], goals: goals)
        #expect(result.score == 0)
        #expect(result.details.isEmpty)
    }

    @Test("missing goals have no score")
    func missingGoalsHaveNoScore() {
        let result = service.nutritionScore(logs: [.fixture()], goals: nil)
        #expect(result.score == 0)
    }

    @Test("meeting calories protein and three meal windows earns ten")
    func perfectDayScoresTen() {
        let logs = FoodLog.fixtures(
            calories: [700, 700, 700],
            proteinG: [55, 55, 55],
            mealTypes: ["breakfast", "lunch", "dinner"]
        )
        let result = service.nutritionScore(logs: logs, goals: goals)
        #expect(result.score == 10)
        #expect(result.details.count == 3)
    }

    @Test("duplicate aliases count as one normalized meal window")
    func normalizesMealWindows() {
        let logs = [
            FoodLog.fixture(mealType: "pre-workout", calories: 1_050, proteinG: 80),
            FoodLog.fixture(mealType: "pre workout", calories: 1_050, proteinG: 80)
        ]
        let result = service.nutritionScore(logs: logs, goals: goals)
        #expect(result.details.last?.contains("1 distinct windows") == true)
    }

    @Test("calorie shortfall lowers an otherwise strong day")
    func calorieShortfallLowersScore() {
        let logs = FoodLog.fixtures(
            calories: [300, 300, 300],
            proteinG: [60, 60, 60],
            mealTypes: ["breakfast", "lunch", "dinner"]
        )
        #expect(service.nutritionScore(logs: logs, goals: goals).score < 9)
    }

    @Test("calorie excess lowers an otherwise strong day")
    func calorieExcessLowersScore() {
        let logs = FoodLog.fixtures(
            calories: [1_000, 1_000, 1_000],
            proteinG: [60, 60, 60],
            mealTypes: ["breakfast", "lunch", "dinner"]
        )
        #expect(service.nutritionScore(logs: logs, goals: goals).score < 10)
    }

    @Test("protein contribution caps at ten")
    func proteinScoreCapsAtTen() {
        let logs = FoodLog.fixtures(
            calories: [700, 700, 700],
            proteinG: [200, 200, 200],
            mealTypes: ["breakfast", "lunch", "dinner"]
        )
        let result = service.nutritionScore(logs: logs, goals: goals)
        #expect(result.score == 10)
        #expect(result.details[1].contains("Protein: 10.0 / 10"))
    }
}
