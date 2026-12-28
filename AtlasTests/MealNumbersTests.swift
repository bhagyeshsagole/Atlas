import Foundation
import Testing
@testable import Atlas

struct MealNumbersTests {
    @Test func decimalCommaRoundTripAndBlank() throws {
        let locale = Locale(identifier: "fr_FR")
        let value = MealNumbers.text(32.5, locale: locale)
        #expect(value == "32,5")
        let fields = try #require(MealNumbers(calories: "", protein: value, carbs: "", fat: "", fiber: "", locale: locale))
        #expect(fields.macros.proteinG == 32.5)
        #expect(fields.macros.calories == nil && fields.macros.fatG == nil)
        #expect(!fields.unusual)
    }

    @Test func malformedInputCannotClearASavedValue() {
        for value in ["-", "12a", "-1", "inf", "nan"] {
            #expect(MealNumbers(calories: "", protein: "", carbs: "", fat: value, fiber: "") == nil)
        }
        #expect(MealNumbers(calories: "1.5", protein: "", carbs: "", fat: "", fiber: "") == nil)
        #expect(MealNumbers(calories: "4001", protein: "", carbs: "", fat: "", fiber: "")?.unusual == true)
    }
}
