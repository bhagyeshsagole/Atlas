import Foundation
import Testing
@testable import Atlas

@MainActor @Suite struct GoalStoreTests {
    private func tired(_ days: Int = 14, hours: Double = 6.75) -> MemoryHealth {
        let nights = (0..<days).map { back -> Night in
            let day = chicago.startOfDay(for: noon).days(-back), start = day.addingTimeInterval(-10 * 60)
            return Night(day: day, asleep: DateInterval(start: start, end: day.addingTimeInterval(7 * 3_600)), hours: hours)
        }
        return MemoryHealth(readings: nights.map { Reading(vital: .sleepHours, source: .appleWatch, day: $0.day, value: $0.hours) }, nights: nights)
    }

    @Test func `A goal starts from the measured nights, fills the corner and is there on the next phone`() async throws {
        let rig = Rig(), health = tired(), stores = rig.stores(health)
        #expect(stores.goals.baseline(.sleep) == .loading)
        await stores.refresh()
        let base = try #require(stores.goals.baseline(.sleep).value)
        #expect(base.value == 6.75 && base.count == 14 && base.rhythm?.wake == 420)
        #expect(stores.days.today.value?[.goalStep]?.value == nil)

        let draft = stores.goals.draft(.sleep, target: 8)
        #expect(stores.goals.start(draft) && !stores.goals.start(draft))
        let plan = try #require(stores.goals.leading), step = try #require(plan.todayStep)
        #expect(plan.weeks.count == 8 && plan.leads && step.canTickOff && !step.isDone)
        await stores.days.settle()
        #expect(stores.days.today.value?[.goalStep]?.isDone == false)
        #expect(stores.days.actions(for: .goalStep).first?.kind == .tickOffStep)

        stores.goals.tick(step)
        await stores.days.settle()
        #expect(stores.goals.leading?.todayStep?.isDone == true && stores.days.today.value?[.goalStep]?.isDone == true)
        stores.goals.tick(step, isDone: false)
        #expect(stores.goals.leading?.todayStep?.isDone == false)
        stores.goals.tick(step)
        await stores.sync.settle()

        let other = Rig()
        let next = AthleteStores(account: me, backend: rig.backend, health: health, directory: other.directory, defaults: other.defaults, calendar: chicago, weeklyTarget: { 4 }, height: { nil }, now: { rig.clock.now })
        await next.refresh()
        #expect(next.goals.plans == stores.goals.plans)
    }

    @Test func `The saved plan is on screen before any store has loaded`() async throws {
        let rig = Rig(), stores = rig.stores(tired())
        await stores.refresh()
        stores.goals.start(stores.goals.draft(.sleep, target: 7.5))
        await stores.goals.saved()
        // The phone is locked or offline, and nothing was read yet. No night may look missed.
        let next = rig.stores()
        #expect(next.goals.plans == stores.goals.plans && !next.goals.plans.isEmpty)
        next.goals.refresh()
        #expect(next.records.list(.goal).first?.closed.isEmpty == true)
    }

    @Test func `A weight goal sets the food target once and moves it at most by 150 a week`() async throws {
        let rig = Rig()
        await rig.backend.seed("nutrition_goals", [FuelStore.GoalRow(id: UUID(), dailyCalorieTarget: 2_600, dailyProteinTargetG: 150, dailyCalorieFloor: 1_800, createdAt: noon.days(-90))], adding: ["is_active": "true"])
        let today = chicago.startOfDay(for: noon)
        for back in 1...20 {
            await rig.backend.seed("food_logs", [Tables.MealRow(id: UUID(), mealType: "lunch", description: "Food", calories: 2_600, loggedAt: today.days(-back).addingTimeInterval(13 * 3_600))], adding: ["user_id": me.uuidString])
        }
        let health = MemoryHealth(weighings: (0..<20).map { Weighing(day: today.days(-$0), kg: 82) })
        let stores = AthleteStores(account: me, backend: rig.backend, health: health, directory: rig.directory, defaults: rig.defaults, calendar: chicago, weeklyTarget: { 4 }, height: { 180 }, now: { rig.clock.now })
        await stores.refresh()
        #expect(stores.goals.draft(.weight, target: 79).check == .needsAnswers([.birthYear]))
        stores.preferences.change { $0.birthYear = 2001 }
        let draft = stores.goals.draft(.weight, target: 79), energy = try #require(draft.energy)
        #expect(draft.check.canStart && energy.burned == 2_600 && energy.target < 2_400)
        #expect(stores.goals.start(draft))
        #expect(stores.fuel.goal?.kcal == energy.target && stores.fuel.goal?.proteinG == 150 && stores.fuel.saved?.dailyCalorieFloor == 1_800)
        await stores.sync.settle()
        #expect(await rig.backend.count("nutrition_goals") == 1)
        // The older days keep the target they had.
        #expect(stores.fuel.targets.map(\.kcal).sorted() == [energy.target, 2_600])
        #expect(stores.fuel.targets.on(DayStamp(today.days(-1), calendar: chicago), current: nil)?.target.kcal == 2_600)
        #expect(stores.fuel.targets.on(DayStamp(today, calendar: chicago), current: nil)?.target.kcal == energy.target)
        await stores.fuel.load()
        #expect(stores.fuel.goal?.kcal == energy.target && stores.fuel.saved?.dailyCalorieFloor == 1_800)
        guard case .energyGap(let kcal) = stores.goals.leading?.todayStep?.reason else { Issue.record("No gap"); return }
        #expect(kcal == energy.burned - energy.target)

        // Next week the scale hasn't moved, so Atlas asks for a little less.
        rig.clock.move(7 * 86_400)
        stores.goals.refresh()
        let next = try #require(stores.fuel.goal?.kcal)
        #expect(next <= energy.target && energy.target - next <= 150)
        stores.goals.refresh()
        #expect(stores.fuel.goal?.kcal == next)
    }

    @Test func `Goals pass on the lead, take a break and end`() async throws {
        let rig = Rig()
        await seedSquats(rig.backend, weeks: 8)
        let stores = rig.stores(tired())
        await stores.refresh()
        stores.goals.start(stores.goals.draft(.sleep, target: 7.5))
        let lift = stores.goals.draft(.lift(exercise: squat.id), target: stores.goals.baseline(.lift(exercise: squat.id)).value!.suggestion!)
        #expect(lift.check.canStart && stores.goals.start(lift))
        #expect(stores.goals.plans.map(\.leads) == [true, false] && stores.goals.leading?.kind == .sleep)
        #expect(stores.goals.draft(.sleep, target: 7.5).check == .refused(.conflicts(with: stores.goals.leading!.id)))

        let first = try #require(stores.goals.leading?.id)
        stores.goals.pause(first)
        #expect(stores.goals.leading?.state == .paused(since: chicago.startOfDay(for: noon)) && stores.goals.leading?.todayStep == nil)
        stores.goals.resume(first)
        #expect(stores.goals.leading?.state == .active)
        stores.goals.lead(lift.goal!.id)
        #expect(stores.goals.leading?.kind == .lift(exercise: squat.id))
        stores.goals.stop(lift.goal!.id)
        #expect(stores.goals.plans.count == 1 && stores.goals.leading?.leads == true && stores.goals.ended.count == 1)
        stores.goals.remove(first)
        #expect(stores.goals.plans.isEmpty && stores.goals.ended.count == 1 && stores.goals.corner.isEmpty)
    }

    @Test func `News are shown once`() async throws {
        let rig = Rig(), stores = rig.stores()
        await stores.refresh()
        // Three weeks ago, without one step since.
        let first = DayStamp(noon.days(-21), calendar: chicago)
        stores.records.save(Goal(id: UUID(), kind: .sleep, startedOn: first, start: 6.5, target: 7.25, length: 6, rhythm: .init(bed: 1_410, wake: 420, shift: 45), leads: true), .goal)
        stores.goals.refresh()
        let news = try #require(stores.goals.news.first)
        #expect(news.kind == .unused(since: chicago.startOfDay(for: noon.days(-7))) && !news.isMilestone)
        stores.goals.seen(news)
        #expect(stores.goals.news.isEmpty)
        #expect(rig.stores().goals.news.isEmpty)
        stores.goals.resume(news.goal)
        #expect(stores.goals.leading?.state == .active && stores.goals.leading?.current?.isRepeat == true)
    }
}
