import Foundation
import Testing
@testable import Atlas

struct FoodReviewTests {
    private func food(_ name: String, _ grams: Double?, _ kcal: Double, _ p: Double, _ c: Double, _ f: Double, _ stated: Confidence? = nil) -> FoodReview.Food {
        .init(id: UUID(), name: name, grams: grams, kcal: kcal, proteinG: p, carbsG: c, fatG: f, stated: stated)
    }

    @Test func eachFoodHasItsOwnConfidence() {
        let rice = food("Rice", 200, 260, 5, 57, 1, .high)
        let sauce = food("Sauce", 60, 400, 1, 5, 2)
        let salad = food("Salad", nil, 60, 2, 8, 2)
        let oil = food("Oil", 10, 120, 0, 0, 13)
        let review = FoodReview([rice, sauce, salad, oil])
        #expect(review.checks.map(\.confidence) == [.high, .low, .medium, .low])
        #expect(review.checks[1].doubts == [.numbersDisagree])
        #expect(review.checks[2].doubts == [.noPortion])
        #expect(review.checks[3].doubts == [.unusualPortion])
        #expect(review.first == [sauce.id, oil.id])
        #expect(review.kcal == 840)
        #expect(review.low < 840 && review.high > 840)
    }

    @Test func aPhotoIsNeverSurerThanTheAssistant() {
        let review = FoodReview([food("Soup", 300, 150, 6, 20, 5, .low), food("Bread", 50, 130, 4, 25, 1.5)])
        #expect(review.checks.map(\.confidence) == [.low, .medium])
        #expect(FoodReview([]).kcal == 0)
    }

    @Test func shortDaysNeedCompleteLogs() {
        let start = at(2026, 11, 2, 0)
        var intake: [IntakeDay] = [], readings: [Reading] = []
        for index in 0..<16 {
            let day = start.days(index)
            intake.append(IntakeDay(day: day, kcal: index.isMultiple(of: 2) ? 1_500 : 2_500, isComplete: true))
            readings.append(Reading(vital: .hrvSDNN, source: .appleWatch, day: day.days(1), value: (index.isMultiple(of: 2) ? 50 : 65) + Double(index % 3)))
        }
        let vital = DailyVital(readings, of: .hrvSDNN, asOf: start.days(17), calendar: chicago)
        let pattern = FuelPattern.find(intake, target: 2_500, against: vital, calendar: chicago).value
        #expect(pattern?.shortDays == 8)
        #expect(pattern?.isClear == true)
        #expect((pattern?.difference ?? 0) < -13)
        let unmarked = intake.map { IntakeDay(day: $0.day, kcal: $0.kcal, isComplete: nil) }
        #expect(FuelPattern.find(unmarked, target: 2_500, against: vital, calendar: chicago) == .empty)
    }
}

struct LogPhraseTests {
    private func read(_ text: String, miles: Bool = false) -> LogDraft? { LogDraft(text, unit: .kg, usesMiles: miles) }

    @Test func runsAndSwims() {
        #expect(read("ran 5k in 24:30") == .run(meters: 5_000, seconds: 1_470))
        #expect(read("Ran a half marathon in 1:45:10") == .run(meters: 21_097.5, seconds: 6_310))
        #expect(read("run 45 min") == nil)
        #expect(read("ran 10 in 50 min") == .run(meters: 10_000, seconds: 3_000))
        if case .run(let meters, let seconds)? = read("ran 3", miles: true) { #expect(near(meters, 4_828.032, 0.001) && seconds == nil) } else { Issue.record("No run") }
        #expect(read("swam 1500 m in 30:00") == .swim(meters: 1_500, seconds: 1_800))
        if case .swim(let meters, _)? = read("swam 1000 yards") { #expect(near(meters, 914.4, 0.001)) } else { Issue.record("No swim") }
    }

    @Test func climbsDrinksAndWeight() {
        #expect(read("climbed 3 V5s") == .climbs(grade: "V5", scale: .vScale, count: 3, outcome: .send))
        #expect(read("flashed 5.11a") == .climbs(grade: "5.11a", scale: .yds, count: 1, outcome: .flash))
        #expect(read("climbed 2 V44") == nil)
        #expect(read("water 500 ml") == .intake(.water, amount: 500, name: nil))
        #expect(read("drank 16 oz") == .intake(.water, amount: 473, name: nil))
        #expect(read("coffee 200 mg") == .intake(.caffeine, amount: 200, name: "coffee"))
        #expect(read("creatine 5 g") == .intake(.supplement, amount: 5_000, name: "creatine"))
        #expect(read("weighed 80.5 kg") == .weight(kg: 80.5))
        #expect(read("weighed 5") == nil)
    }

    @Test func setsMealsAndNonsense() {
        if case .set(let set)? = read("100 x 5 at RPE 8") { #expect(set.weight == 100 && set.reps == 5 && set.rir == 2) } else { Issue.record("No set") }
        #expect(read("had rice and chicken for lunch") == .meal("had rice and chicken for lunch"))
        #expect(read("hello there") == nil)
        #expect(read("") == nil)
    }
}

struct DigestTests {
    private let json = #"{"athlete":"00000000-0000-4000-8000-000000000011","week_start":"2026-12-21","training":{"sessions":3,"days":3,"minutes":200,"by_type":{"lift":2,"run":1},"volume_kg":null},"climbing":null,"nutrition":{"days_logged":2,"calories":2100,"protein_g":140},"sleep":{"nights":5,"hours":6.1},"recovery":{"green":3}}"#

    @Test func theServerAnswerReadsWithHiddenParts() throws {
        let week = try JSONDecoder().decode(WeeklyDigest.self, from: Data(json.utf8))
        #expect(week.climbing == nil)
        #expect(week.training?.byType["lift"] == 2)
        var last = week
        last.training?.minutes = 100
        #expect(week.notes(comparedTo: last) == [.moreMinutes(1), .shortSleep(6.1), .fewLoggedDays(2)])
        last.training = nil
        #expect(week.notes(comparedTo: last).count == 2)
    }

    @Test func weeksStartOnMondayAcrossTheClockChange() {
        let week = WeeklyDigest.week(of: at(2026, 11, 1, 12), calendar: chicago)
        #expect(week.start == at(2026, 10, 26, 0))
        #expect(week.end == at(2026, 11, 2, 0))
        #expect(week.duration == 7 * 86_400 + 3_600)
    }
}

struct LogbookTests {
    private func race(_ month: Int, _ seconds: Double?, _ distance: RaceDistance = .run10k) -> RaceEvent {
        RaceEvent(name: "Race \(month)", day: at(2026, month, 10, 8), distance: distance, priority: .b, goalSeconds: 3_000, resultSeconds: seconds)
    }

    @Test func aBestNeedsSomethingToBeat() {
        let cards = RaceCard.logbook([race(3, 3_100), race(5, 2_950), race(7, 3_000), race(9, nil), race(10, 2_000, .custom), race(11, 1_900, .custom)])
        #expect(cards.count == 5)
        #expect(cards.map(\.isBest) == [false, false, false, true, false])
        #expect(cards[3].changeFromBest == -150)
        #expect(cards[3].aheadOfGoal == 50)
    }

    @Test func theYearSplitsByMonthAndSport() {
        let facts = [SessionFacts(id: UUID(), date: at(2026, 1, 31, 23), discipline: .swimming, minutes: 60),
                     SessionFacts(id: UUID(), date: at(2026, 2, 1, 0), discipline: .running, minutes: 180),
                     SessionFacts(id: UUID(), date: at(2025, 12, 31, 23), discipline: .running, minutes: 600)]
        let loads = [SessionLoad(id: facts[0].id, discipline: .swimming, start: facts[0].date, minutes: 60, effort: 9), SessionLoad(id: facts[1].id, discipline: .running, start: facts[1].date, minutes: 180, effort: 3),
                     SessionLoad(id: facts[2].id, discipline: .running, start: facts[2].date, minutes: 600)]
        let year = SeasonVolume.year(of: at(2026, 6, 1), facts: facts, loads: loads, season: Season([]), calendar: chicago).value
        // The swim was a quarter of the time and half of the load.
        #expect(year?.loadShare == [.swimming: 0.5, .running: 0.5] && year?.isLoadEstimate == false)
        #expect(SeasonVolume.year(of: at(2025, 6, 1), facts: facts, loads: loads, season: Season([]), calendar: chicago).value?.isLoadEstimate == true)
        #expect(year?.months.count == 12)
        #expect(year?.hours == 4)
        #expect(year?.months[0].hours == [.swimming: 1])
        #expect(year?.share[.running] == 0.75)
        #expect(SeasonVolume.year(of: at(2030, 1, 1), facts: facts, loads: loads, season: Season([]), calendar: chicago) == .empty)
    }

    @Test func retiredShoesKeepTheirStory() {
        var old = Shoe(name: "Old", use: .race)
        old.retiredOn = at(2026, 6, 1)
        old.price = 160
        let current = Shoe(name: "New", use: .daily)
        let long = RunRecord(id: UUID(), date: at(2026, 3, 1), meters: 10_000, seconds: 3_600, shoe: old.id)
        let fast = RunRecord(id: UUID(), date: at(2026, 4, 1), meters: 5_000, seconds: 1_200, shoe: old.id)
        let typed = RunRecord(id: UUID(), date: at(2026, 5, 1), meters: 5_000, seconds: 900, source: .manual, shoe: old.id)
        let shelf = ShoeStory.hallOfFame([current, old], runs: [long, fast, typed])
        #expect(shelf.count == 1)
        #expect(shelf[0].km == 20)
        #expect(shelf[0].bestRun?.id == fast.id)
        #expect(shelf[0].pricePerKm == 8)
        #expect(ShoeStory.hallOfFame([old], runs: [])[0].pricePerKm == nil)
    }
}

struct QuickActionTests {
    @Test func habitsComeFirstAndHiddenSportsStayOut() {
        let now = at(2026, 12, 21, 18)
        var moment = QuickAction.Moment(now: now, disciplines: ActiveDisciplines([.lifting, .bouldering]))
        moment.recent = [(.bouldering, now.days(-7)), (.lifting, now.days(-3)), (.running, now.days(-7)), (.running, now.days(-14))]
        moment.lastMeal = now.addingTimeInterval(-3_600)
        #expect(QuickAction.suggest(moment, calendar: chicago) == [.start(.bouldering), .start(.lifting), .logWater, .logMeal])
        moment.isInSession = true
        #expect(QuickAction.suggest(moment, calendar: chicago).first == .resume)
        #expect(QuickAction.suggest(moment, calendar: chicago).contains(.start(.bouldering)) == false)
    }

    @Test func morningsEveningsAndRaces() {
        var moment = QuickAction.Moment(now: at(2026, 12, 21, 7), disciplines: .all)
        #expect(QuickAction.suggest(moment, calendar: chicago) == [.start(.lifting), .logMeal, .logWeight, .logWater])
        let list = UUID()
        moment.now = at(2026, 12, 21, 21)
        moment.checklist = list
        #expect(QuickAction.suggest(moment, calendar: chicago) == [.checklist(list), .start(.lifting), .logMeal, .journal])
    }
}

struct WilksTests {
    /// Values from the unit tests in the OpenPowerlifting source.
    @Test func matchesThePublishedFormula() {
        #expect(near(RelativeStrength.wilks(totalKg: 1_000, bodyweightKg: 100, female: false), 608.58907, 0.001))
        #expect(near(RelativeStrength.wilks(totalKg: 500, bodyweightKg: 60, female: true), 557.4434, 0.001))
        #expect(RelativeStrength.wilks(totalKg: 0, bodyweightKg: 100, female: false) == nil)
        #expect(RelativeStrength.wilks(totalKg: 300, bodyweightKg: 10, female: true) == RelativeStrength.wilks(totalKg: 300, bodyweightKg: 26.51, female: true))
    }
}
