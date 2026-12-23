import Foundation
import Testing
@testable import Atlas

@Suite struct ExpenditureTests {
    private let now = at(2026, 12, 20, 9)

    /// Eating 2,500 with weight falling 0.05 kg a day means 2,500 + 385.
    private func intake(_ kcal: Double = 2_500, days: ClosedRange<Int> = 1...28) -> [IntakeDay] {
        days.map { IntakeDay(day: now.days(-$0), kcal: kcal + Double($0 % 3 - 1) * 50) }
    }
    private func weights(perDay: Double = -0.05, days: ClosedRange<Int> = 0...27) -> [Weighing] {
        days.map { Weighing(day: now.days(-$0), kg: 80 - perDay * Double($0) + Double($0 % 2) * 0.1) }
    }

    @Test func `Food and weight give the energy used`() {
        guard case .estimated(let result, let estimate) = Expenditure.estimate(intake: intake(), weighings: weights(), asOf: now, calendar: chicago) else { return #expect(Bool(false)) }
        #expect(near(result.kcal, 2_885, 40))
        #expect(result.low < 2_885 && result.high > 2_885 && near(result.weeklyChangeKg, -0.35, 0.02))
        #expect(estimate.low == result.low && estimate.confidence >= .medium)
    }

    @Test func `Unlogged days are unknown and never zero`() {
        let holes = intake().filter { chicago.component(.weekday, from: $0.day) != 7 } + [IntakeDay(day: now.days(-7), kcal: 0)]
        let result = Expenditure.estimate(intake: holes, weighings: weights(), asOf: now, calendar: chicago).value
        #expect(near(result?.kcal, 2_885, 60))
    }

    @Test func `A half-logged day is left out until the athlete answers`() {
        var days = intake()
        days[3] = IntakeDay(day: days[3].day, kcal: 600)
        let asked = Expenditure.estimate(intake: days, weighings: weights(), asOf: now, calendar: chicago).value
        #expect(asked?.partialDays == [days[3].day] && near(asked?.kcal, 2_885, 50))
        days[3].isComplete = true
        let fasted = Expenditure.estimate(intake: days, weighings: weights(), asOf: now, calendar: chicago).value
        #expect(fasted?.partialDays == [] && fasted!.kcal < asked!.kcal)
    }

    @Test func `Too little data says how much is missing`() {
        #expect(Expenditure.estimate(intake: intake(days: 1...4), weighings: weights(), asOf: now, calendar: chicago) == .insufficientData(daysCollected: 4, required: 10))
        #expect(Expenditure.estimate(intake: intake(), weighings: weights(days: 0...2), asOf: now, calendar: chicago) == .insufficientData(daysCollected: 3, required: 6))
        #expect(Expenditure.estimate(intake: [], weighings: [], asOf: now, calendar: chicago) == .empty)
        #expect(Expenditure.estimate(intake: intake(), weighings: weights(days: 0...6), asOf: now, calendar: chicago) == .insufficientData(daysCollected: 7, required: 14))
    }

    @Test func `The weight trend smooths one heavy day`() {
        let trend = WeightTrend([Weighing(day: now.days(-3), kg: 80), Weighing(day: now.days(-1), kg: 80), Weighing(day: now, kg: 82), Weighing(day: now, kg: 900)], calendar: chicago)
        #expect(trend.days.count == 4 && near(trend.latest, 80.2, 0.001))
        #expect(WeightTrend([], calendar: chicago).latest == nil)
    }

    @Test func `Targets move carbohydrate and keep protein`() {
        let base = MacroTargets(kcal: 2_600, proteinG: 150, carbsG: 300, fatG: 80)
        #expect(MacroTargets.forDay(base, demand: .normal).proteinG == 150)
        let rest = MacroTargets.forDay(base, demand: .rest), long = MacroTargets.forDay(base, demand: .longEndurance, trainingKcal: 1_600)
        #expect(rest.kcal == 2_392 && rest.carbsG < long.carbsG && rest.fatG == 80)
        #expect(long.kcal == 3_400 && long.proteinG == 150)
        #expect(MacroTargets.forDay(base, demand: .rest, floor: 2_500).kcal == 2_500)
        for day in DayDemand.allCases {
            let target = MacroTargets.forDay(base, demand: day)
            #expect(abs(target.proteinG * 4 + target.carbsG * 4 + target.fatG * 9 - target.kcal) <= 4)
        }
    }
}

@Suite struct IntakeTests {
    private let noon = at(2026, 12, 20, 12)

    @Test func `Caffeine halves every five hours and has a range`() {
        let coffee = [IntakeEntry(kind: .caffeine, amount: 200, date: noon), IntakeEntry(kind: .water, amount: 500, date: noon), IntakeEntry(kind: .caffeine, amount: 100, date: noon.days(1))]
        let left = CaffeineEstimate.left(coffee, at: noon.addingTimeInterval(10 * 3_600))
        #expect(near(left.mg, 50, 0.001) && left.low < 50 && left.high > 90)
        #expect(CaffeineEstimate.left([], at: noon).mg == 0)
    }

    @Test func `Larger doses need more time before bed`() {
        #expect(CaffeineEstimate.hoursBeforeBed(mg: 100) == 4 && CaffeineEstimate.hoursBeforeBed(mg: 400) == 12)
        #expect(CaffeineEstimate.hoursBeforeBed(mg: 40) == 4 && CaffeineEstimate.hoursBeforeBed(mg: 900) == 12)
        #expect(CaffeineEstimate.cutoff(mg: 400, bedtime: at(2026, 12, 20, 23)) == at(2026, 12, 20, 11))
    }

    private func meal(_ name: String, _ date: Date, kcal: Int? = 500, protein: Double = 30, fat: Double = 10) -> MealMemory.Item {
        .init(id: UUID(), name: name, mealType: "lunch", date: date, kcal: kcal, proteinG: protein, carbsG: 50, fatG: fat)
    }

    @Test func `Frequent meals use the newest numbers`() {
        let memory = MealMemory(items: [meal("Rice bowl", noon.days(-3), kcal: 600), meal("rice bowl ", noon.days(-1), kcal: 650), meal("Soup", noon), meal("Old", noon.days(-90)), meal("Old", noon.days(-91)), meal("Blank", noon, kcal: nil), meal("Blank", noon, kcal: nil)])
        #expect(memory.frequent(now: noon).map(\.count) == [2])
        #expect(memory.frequent(now: noon).first?.item.kcal == 650)
        #expect(memory.frequent(for: "dinner", now: noon).isEmpty)
    }

    @Test func `Copying a day keeps local times when the clocks change`() {
        let before = at(2026, 3, 7, 8, 30), memory = MealMemory(items: [meal("Oats", before)])
        let copy = memory.copies(of: at(2026, 3, 7), to: at(2026, 3, 8), calendar: chicago)
        #expect(copy.map(\.date) == [at(2026, 3, 8, 8, 30)] && copy[0].id != memory.items[0].id)
    }

    @Test func `Ideas come from known meals that fit`() {
        let memory = MealMemory(items: [0, 1].flatMap { [meal("Shake", noon.days(-$0), kcal: 300, protein: 45), meal("Pizza", noon.days(-$0), kcal: 1_200), meal("Salad", noon.days(-$0), kcal: 350, protein: 20)] })
        let ideas = memory.ideas(remaining: MacroTargets(kcal: 400, proteinG: 40, carbsG: 40, fatG: 15), now: noon)
        #expect(ideas.map(\.item.name) == ["Shake", "Salad"])
        #expect(MealMemory(items: []).ideas(remaining: MacroTargets(kcal: 400, proteinG: 40, carbsG: 40, fatG: 15), now: noon).isEmpty)
    }
}
