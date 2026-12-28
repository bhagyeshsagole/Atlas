import Foundation
import Testing
@testable import Atlas

@MainActor
@Suite struct DayStoreTests {
    private let today = chicago.startOfDay(for: noon)

    private func seed(_ backend: MemoryBackend, meals: [Tables.MealRow] = [], kcal: Int = 2_000, protein: Int = 150) async {
        await backend.seed("nutrition_goals", [FuelStore.GoalRow(dailyCalorieTarget: kcal, dailyProteinTargetG: protein, dailyCalorieFloor: nil)], adding: ["is_active": "true", "id": UUID().uuidString])
        await backend.seed("food_logs", meals)
    }

    private func meal(_ kcal: Int, _ protein: Double, ago: Int = 0, hour: Int = 8) -> Tables.MealRow {
        Tables.MealRow(id: UUID(), mealType: "lunch", description: "Meal", calories: kcal, proteinG: protein, loggedAt: today.days(-ago).addingTimeInterval(Double(hour) * 3_600))
    }

    private func item(_ kcal: Int, _ protein: Double, at date: Date = noon) -> MealMemory.Item {
        MealMemory.Item(id: UUID(), name: "Meal", mealType: "lunch", date: date, kcal: kcal, proteinG: protein, carbsG: nil, fatG: nil, fiberG: nil)
    }

    private func lift(_ backend: MemoryBackend, at date: Date) async {
        await backend.seed("workouts", [Tables.WorkoutRow(id: UUID(), workoutType: "lift", title: "Lift", startedAt: date, durationSeconds: 3_600)], adding: ["user_id": me.uuidString])
    }

    private func sleep(_ days: Int, _ hours: Double = 8) -> MemoryHealth {
        MemoryHealth(readings: (0..<days).flatMap { ago in
            [Reading(vital: .sleepHours, source: .appleWatch, day: today.days(-ago), value: hours), Reading(vital: .restingHeartRate, source: .appleWatch, day: today.days(-ago), value: 50 + Double(ago % 3))]
        })
    }

    private func open(_ stores: AthleteStores) async {
        await stores.refresh()
        await stores.days.settle()
    }

    // MARK: - Today

    @Test func `Today comes from sleep, food, training and the body`() async throws {
        let rig = Rig()
        await seed(rig.backend, meals: [meal(1_900, 150)])
        await lift(rig.backend, at: noon.addingTimeInterval(-7_200))
        let stores = rig.stores(sleep(30))
        #expect(stores.days.today == .loading)
        await open(stores)
        guard case .ready(let shape) = stores.days.today else { Issue.record("\(stores.days.today)"); return }
        #expect(shape.corners.map(\.kind) == [.sleep, .energy, .protein, .training, .goalStep])
        #expect(shape[.sleep]?.amount == 8 && shape[.protein]?.isDone == true && shape[.training]?.isDone == true)
        #expect(shape.isComplete && shape.sentence == .complete)
        #expect(stores.days.body.value?.parts.map(\.sign) == [.restingPulse])
    }

    @Test func `The celebration comes once, also after the app was closed`() async {
        let rig = Rig()
        await seed(rig.backend, meals: [meal(2_000, 160)])
        await lift(rig.backend, at: noon.addingTimeInterval(-7_200))
        let stores = rig.stores()
        await open(stores)
        #expect(stores.days.takeCelebration())
        #expect(!stores.days.takeCelebration())
        let next = rig.stores()
        await open(next)
        #expect(next.days.today.value?.isComplete == true && !next.days.takeCelebration())
    }

    @Test func `A meal is on the shape without another call, and also without a connection`() async throws {
        let rig = Rig()
        await seed(rig.backend)
        let stores = rig.stores()
        await open(stores)
        #expect(stores.days.today.value?[.energy]?.value == nil)
        await rig.backend.fail(with: .offline)
        stores.fuel.save([item(900, 40)])
        for _ in 0..<200 where stores.days.today.value?[.energy]?.value == nil { try await Task.sleep(for: .milliseconds(5)) }
        #expect(stores.days.today.value?[.energy]?.amount == 900)
        #expect(stores.days.today.value?[.energy]?.value == 0.5)
    }

    @Test func `A running session fills its corner`() async {
        let stores = Rig().stores()
        await open(stores)
        stores.days.sessionProgress = 0.4
        await stores.days.settle()
        #expect(stores.days.today.value?[.training]?.value == 0.4 && stores.days.today.value?[.training]?.isDone == false)
        stores.days.sessionProgress = nil
        await stores.days.settle()
        #expect(stores.days.today.value?[.training]?.value == 0)
    }

    @Test func `Someone who is sick gets a rest day and no pressure`() async {
        let rig = Rig(), stores = rig.stores(sleep(30))
        await seed(rig.backend)
        await open(stores)
        stores.recovery.start(.sick, on: noon)
        await stores.days.settle()
        #expect(stores.days.today.value?.sentence == .sick && stores.days.today.value?[.training]?.isDone == true)
        #expect(stores.days.body.value?.isSick == true)
    }

    @Test func `Usual by now needs a week of days`() async throws {
        let rig = Rig()
        // Breakfast at 8 and dinner at 20, so half of the food is there at noon.
        await seed(rig.backend, meals: (1...20).flatMap { [meal(900, 75, ago: $0), meal(900, 75, ago: $0, hour: 20)] })
        let stores = rig.stores()
        await open(stores)
        let usual = try #require(stores.days.today.value?.usual)
        #expect(usual[.energy] == 0.5 && usual[.protein] == 0.5 && usual[.sleep] == nil)
        #expect(stores.days.today.value?.sentence == .behind(.energy) || stores.days.today.value?.sentence == .behind(.protein))

        let new = Rig()
        await seed(new.backend, meals: (1...6).map { meal(900, 75, ago: $0) })
        let few = new.stores()
        await open(few)
        #expect(few.days.today.value?.usual == nil)
    }

    // MARK: - The first frame

    @Test func `The next start shows the last shape before anything loads`() async throws {
        let rig = Rig()
        await seed(rig.backend, meals: [meal(1_000, 60)])
        let stores = rig.stores(sleep(30))
        await open(stores)
        let shape = try #require(stores.days.today.value)
        await stores.days.saved()
        let next = rig.stores()
        guard case .stale(shape, _) = next.days.today else { Issue.record("\(next.days.today)"); return }
        #expect(next.days.body.value == stores.days.body.value)
        // A day later it would be wrong.
        rig.clock.move(86_400)
        #expect(rig.stores().days.today == .loading)
        #expect(rig.stores(account: UUID()).days.today == .loading)
    }

    // MARK: - Other days

    @Test func `After midnight there is a new day, and yesterday keeps its shape`() async throws {
        let rig = Rig()
        await seed(rig.backend, meals: [meal(2_000, 160)])
        let stores = rig.stores()
        await open(stores)
        rig.clock.move(13 * 3_600)
        stores.days.refresh()
        await stores.days.settle()
        #expect(stores.days.today.value?.day == today.days(1) && stores.days.today.value?[.energy]?.value == nil)
        #expect(stores.days.shape(on: today)?[.energy]?.amount == 2_000)
    }

    @Test func `A new target leaves the days before it alone`() async throws {
        let rig = Rig()
        await seed(rig.backend, meals: [meal(1_800, 150), meal(1_800, 150, ago: 1)])
        let stores = rig.stores()
        await open(stores)
        #expect(stores.days.shape(on: today.days(-1))?.isTargetAssumed == true)
        rig.clock.move(2 * 86_400)
        await rig.backend.clear("nutrition_goals")
        await seed(rig.backend, kcal: 3_000, protein: 200)
        await stores.fuel.load()
        await stores.days.settle()
        #expect(stores.fuel.targets.count == 2 && stores.days.today.value?[.energy]?.target == 3_000)
        let before = try #require(stores.days.shape(on: today))
        #expect(before[.energy]?.target == 2_000 && before[.energy]?.isDone == true && !before.isTargetAssumed)
        #expect(stores.days.shape(on: today.days(-1))?[.energy]?.target == 2_000)
        // The next start knows both.
        let next = rig.stores()
        await open(next)
        #expect(next.days.shape(on: today)?[.energy]?.target == 2_000)
    }

    @Test func `A meal that another phone sends late corrects its day`() async {
        let rig = Rig()
        await seed(rig.backend, meals: [meal(500, 30, ago: 3)])
        let stores = rig.stores()
        await open(stores)
        #expect(stores.days.month(noon).days[today.days(-3)]?.parts[.energy] == 500 / 2_000 / 0.9)
        let revision = stores.days.revision
        await rig.backend.seed("food_logs", [meal(1_400, 90, ago: 3)])
        await stores.fuel.load()
        await stores.days.settle()
        #expect(stores.days.revision > revision)
        #expect(stores.days.shape(on: today.days(-3))?[.energy]?.amount == 1_900)
        #expect(stores.days.month(noon).days[today.days(-3)]?.parts[.energy] == 1)
    }

    @Test func `A meal stays on its day after the flight home`() async throws {
        var tokyo = chicago
        tokyo.timeZone = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let rig = Rig(), dinner = try #require(tokyo.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 8)))
        await seed(rig.backend)
        // 14 December, 9 in the morning in Tokyo, is still 13 December in Chicago.
        rig.clock.move(dinner.timeIntervalSince(noon) + 3_600)
        let away = rig.stores(calendar: tokyo)
        await open(away)
        away.fuel.save([item(700, 40, at: dinner)])
        await away.days.settle()
        #expect(away.days.today.value?.day == tokyo.startOfDay(for: dinner) && away.days.today.value?[.energy]?.amount == 700)
        await away.sync.settle()
        await away.days.saved()
        rig.clock.move(2 * 86_400)
        let home = rig.stores()
        await open(home)
        #expect(home.days.shape(on: at(2026, 12, 14))?[.energy]?.amount == 700)
        #expect(home.days.shape(on: at(2026, 12, 13))?[.energy]?.amount == nil)
    }

    @Test func `Landing in another time zone starts the new day while the app stays open`() async throws {
        final class Place: @unchecked Sendable { var calendar = chicago }
        let rig = Rig(), clock = rig.clock, place = Place()
        await seed(rig.backend, meals: [meal(1_900, 150)])
        await lift(rig.backend, at: noon.addingTimeInterval(-7_200))
        let stores = AthleteStores(account: me, backend: rig.backend, health: MemoryHealth(), directory: rig.directory, defaults: rig.defaults, calendar: place.calendar, weeklyTarget: { 4 }, now: { clock.now })
        await open(stores)
        #expect(stores.days.today.value?[.energy]?.amount == 1_900 && stores.days.today.value?[.training]?.isDone == true)
        // Noon in Chicago is three in the morning of the next day in Tokyo.
        place.calendar.timeZone = try #require(TimeZone(identifier: "Asia/Tokyo"))
        await stores.days.settle()
        let shape = try #require(stores.days.today.value)
        #expect(shape.day == place.calendar.startOfDay(for: noon))
        #expect(shape[.energy]?.amount == nil && shape[.training]?.amount == 0)
        let before = try #require(stores.days.shape(on: noon.addingTimeInterval(-86_400)))
        #expect(before[.energy]?.amount == 1_900)
    }

    @Test func `A typed night can be taken back on any day`() async {
        let stores = Rig().stores(), yesterday = today.days(-1)
        await open(stores)
        for day in [today, yesterday] { stores.recovery.saveNight(hours: 7, on: day) }
        await stores.days.settle()
        #expect(stores.days.shape(on: today)?[.sleep]?.amount == 7 && stores.days.shape(on: yesterday)?[.sleep]?.amount == 7)
        for day in [today, yesterday] { stores.recovery.removeNight(on: day) }
        await stores.days.settle()
        #expect(stores.days.shape(on: today)?[.sleep]?.amount == nil && stores.days.shape(on: yesterday)?[.sleep]?.amount == nil)
    }

    // MARK: - The calendar

    @Test func `A year is on the phone afterwards, without a connection`() async throws {
        let rig = Rig()
        await seed(rig.backend, meals: (0..<365).map { meal(1_900, 150, ago: $0) })
        let stores = rig.stores()
        await open(stores)
        let march = at(2026, 3, 10)
        #expect(!stores.days.month(march).isLoaded && stores.days.month(march).days.isEmpty)
        await stores.days.readYear()
        #expect(stores.days.month(march).isLoaded && stores.days.month(march).days.count == 31)
        await stores.days.saved()

        await rig.backend.fail(with: .offline)
        let next = rig.stores()
        await open(next)
        #expect(next.days.month(march) == stores.days.month(march))
        #expect(next.days.month(at(2026, 11, 10)).days.count == 30)
        // A month nobody read says so, and tells the reason.
        let old = at(2024, 5, 1)
        #expect(await next.days.load(month: old) == .offline)
        #expect(!next.days.month(old).isLoaded)
    }

    @Test func `A meal added to an old day is on that day`() async throws {
        let rig = Rig()
        await seed(rig.backend)
        let stores = rig.stores(), day = today.days(-90)
        await open(stores)
        #expect(await stores.days.load(month: day) == nil)
        #expect(stores.days.shape(on: day)?[.energy]?.amount == nil)
        stores.fuel.save([item(800, 40, at: day.addingTimeInterval(12 * 3_600))])
        for _ in 0..<200 where stores.days.shape(on: day)?[.energy]?.amount == nil { try await Task.sleep(for: .milliseconds(5)) }
        #expect(stores.days.shape(on: day)?[.energy]?.amount == 800)
        #expect(stores.days.month(day).days[day]?.parts[.energy] == 800 / 2_000 / 0.9)
    }

    // MARK: - The panel

    @Test func `Each part offers what fits the moment`() async {
        let rig = Rig()
        await seedSquats(rig.backend, weeks: 4)
        let stores = rig.stores(sleep(10))
        await open(stores)
        let training = stores.days.actions(for: .training)
        #expect(training.first?.kind == .start(.lifting) && training.first?.isMain == true)
        #expect(training.filter { if case .start = $0.kind { true } else { false } }.count == 3)
        #expect(stores.days.actions(for: .training, inSession: true).first?.kind == .resume)
        #expect(stores.days.actions(for: .energy).prefix(2).map(\.kind) == [.logMeal, .setFoodTarget])
        #expect(stores.days.actions(for: .sleep).first?.kind == .chooseSleepDevice)
        #expect(stores.days.actions(for: .sleep, on: today.days(-20)).first?.kind == .logNight)
        #expect(stores.days.actions(for: .training, on: today.days(-1)).map(\.kind) == [.logWorkout])
        #expect(stores.days.actions(for: .energy, on: today.days(-1)).allSatisfy { $0.day == today.days(-1) })
    }
}

@MainActor
@Suite struct MealFormTests {
    @Test func `The meal form saves on the phone, with everything it knows, and sends it later`() async throws {
        let rig = Rig(), stores = rig.stores()
        await stores.fuel.load()
        await rig.backend.fail(with: .offline)
        var draft = MealDraft(mealType: "Post Workout", day: noon.addingTimeInterval(-86_400))
        func food(_ name: String, _ kcal: Int, _ protein: Double, sodium: Double) -> NutritionEstimateItem {
            NutritionEstimateItem(name: name, quantity: "1", grams: 80, calories: kcal, protein_g: protein, carbs_g: 20, fat_g: 5, fiber_g: 2, sugar_g: 1, saturated_fat_g: 1, sodium_mg: sodium)
        }
        draft.apply(NutritionEstimate(calories: 420, protein_g: 34, carbs_g: 40, fat_g: 10, fiber_g: 4, sugar_g: 2, sodium_mg: 65, saturated_fat_g: 2, brief_note: "Fine", items: [food("Oats", 300, 10, sodium: 5), food("Whey", 120, 24, sodium: 60)]))
        var told = 0
        stores.fuel.mealsSaved = { told += $0.count }
        stores.fuel.log(draft)
        stores.fuel.log(draft)
        #expect(stores.fuel.meals.map(\.name).sorted() == ["Oats", "Whey"] && told == 4)
        #expect(stores.fuel.meals.allSatisfy { chicago.isDate($0.date, inSameDayAs: noon.addingTimeInterval(-86_400)) })
        await stores.sync.settle()
        #expect(await rig.backend.count("food_logs") == 0)
        await rig.backend.fail(with: nil)
        stores.sync.resume()
        await stores.sync.settle()
        #expect(await rig.backend.count("food_logs") == 2)
        let oats = try #require(stores.fuel.meals.first { $0.name == "Oats" })
        #expect(await rig.backend.value("food_logs", "sodium_mg", where: oats.id) == "5")
        #expect(await rig.backend.value("food_logs", "saturated_fat_g", where: oats.id) == "1")
    }
}
