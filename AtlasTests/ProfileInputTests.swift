import Foundation
import Testing
@testable import Atlas

@Suite("F-264…F-275 typed measurements and goals")
struct ProfileInputTests {
    private let us = Locale(identifier: "en_US"), germany = Locale(identifier: "de_DE")

    @Test("Text that still shows the saved weight keeps it exactly", arguments: [70.0, 80.0, 81.25, 99.9])
    func unchangedWeight(kg: Double) {
        for unit in ["lb", "kg"] {
            let shown = ProfileInput.weight(kg, unit: unit, locale: us)
            #expect(ProfileInput.weightKg(shown, unit: unit, current: kg, locale: us) == kg)
        }
    }

    @Test("Numbers use the separator of the region, and impossible ones are refused")
    func measurements() throws {
        #expect(ProfileInput.heightCm("172,5", locale: germany) == 172.5)
        #expect(ProfileInput.weight(80.5, unit: "kg", locale: germany) == "80,5")
        #expect(ProfileInput.weightKg("80,5", unit: "kg", locale: germany) == 80.5)
        #expect(abs(try #require(ProfileInput.weightKg("176", unit: "lb", current: 90, locale: us)) - 79.83) < 0.01)
        for bad in ["", "tall", "0", "-170", "1720", "inf"] { #expect(ProfileInput.heightCm(bad, locale: us) == nil, "\(bad)") }
        for bad in ["", "0", "-80", "9999"] { #expect(ProfileInput.weightKg(bad, unit: "kg", locale: us) == nil, "\(bad)") }
    }

    @Test("An empty fiber goal clears it, and a mistyped one is an error")
    func goals() throws {
        let typed = try #require(NutritionGoalInput(calories: "2,200", protein: " 160 ", fiber: "").goals(locale: us))
        #expect(typed.calories == 2_200 && typed.protein == 160 && typed.fiber == nil)
        #expect(NutritionGoalInput(calories: "2.200", protein: "160", fiber: "30").goals(locale: germany)?.calories == 2_200)
        #expect(NutritionGoalInput(calories: "2200", protein: "160", fiber: "3o").invalid(locale: us) == [.fiber])
        #expect(NutritionGoalInput(calories: "2,2", protein: "0", fiber: "").invalid(locale: us) == [.calories, .protein])
        #expect(NutritionGoalInput().goals(locale: us) == nil)
    }
}
