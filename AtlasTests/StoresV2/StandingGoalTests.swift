import Foundation
import Testing
@testable import Atlas

@MainActor @Suite struct StandingGoalTests {
    private final class Device { var entries = [TrackedWorkoutEntry(type: .strength, weeklyTarget: 4), TrackedWorkoutEntry(type: .running, weeklyTarget: 2)] }

    private func stores(_ rig: Rig, _ device: Device, _ health: MemoryHealth = MemoryHealth()) -> AthleteStores {
        let clock = rig.clock
        return AthleteStores(account: me, backend: rig.backend, health: health, directory: rig.directory, defaults: rig.defaults, calendar: chicago, weeklyTarget: { 4 }, height: { nil },
                             sessions: .init(read: { device.entries }, write: { device.entries = $0 }), now: { clock.now })
    }

    private func seedRun(_ backend: MemoryBackend, daysAgo: Int, km: Double, minutes: Int) async {
        let id = UUID(), start = noon.days(-daysAgo).addingTimeInterval(-3_600)
        await backend.seed("workouts", [Tables.WorkoutRow(id: id, workoutType: "run", startedAt: start, durationSeconds: minutes * 60)], adding: ["user_id": me.uuidString])
        await backend.seed("run_details", [Tables.RunRow(id: UUID(), workoutId: id, distanceKm: km, workouts: .init(startedAt: start, durationSeconds: minutes * 60))], adding: ["user_id": me.uuidString])
    }

    private func seedGoals(_ backend: MemoryBackend) async {
        await backend.seed("run_goals", [
            StandingGoalStore.RunRow(id: UUID(), goalType: "distance", distanceKm: 20), .init(id: UUID(), goalType: "monthly_distance", distanceKm: 80), .init(id: UUID(), goalType: "yearly_distance", distanceKm: 600),
            // The names of the first versions.
            .init(id: UUID(), goalType: "time", seconds: 7_200), .init(id: UUID(), goalType: "speed", pace: 320, basis: "distance", basisValue: 5),
        ], adding: ["user_id": me.uuidString])
        await backend.seed("pr_goals", [StandingGoalStore.LiftRow(id: UUID(), exerciseId: squat.id, pounds: Units.pounds(kg: 140), reps: 1, startPounds: Units.pounds(kg: 100), startedAt: DayStamp(noon.days(-60), calendar: chicago))], adding: ["user_id": me.uuidString])
    }

    @Test func `Every older goal is there with the progress it had, and no row changes`() async throws {
        let rig = Rig(), device = Device()
        await seedGoals(rig.backend)
        await seedSquats(rig.backend, weeks: 8)
        // Monday, the first day of this week.
        await seedRun(rig.backend, daysAgo: 0, km: 10, minutes: 55)
        await seedRun(rig.backend, daysAgo: 5, km: 6, minutes: 33)
        let stores = stores(rig, device)
        await stores.refresh()
        let goals = stores.standing.goals
        #expect(goals.map(\.kind) == [.sessions(.strength), .sessions(.running), .distance(.week), .distance(.month), .distance(.year), .runTime, .pace, .lift(exercise: squat.id, reps: 1)])
        func goal(_ kind: StandingGoal.Kind) throws -> StandingGoal { try #require(goals.first { $0.kind == kind }) }
        #expect(try goal(.sessions(.running)).current == 1 && goal(.sessions(.running)).fraction == 0.5)
        #expect(try goal(.distance(.week)).current == 10 && goal(.distance(.week)).fraction == 0.5 && goal(.distance(.month)).current == 16)
        #expect(try goal(.runTime).current == 3_300)
        #expect(try goal(.pace).current == 330 && goal(.pace).plan == .init(kind: .run(meters: 5_000), target: 1_600))
        // 117.5 kilograms of the way from 100 to 140.
        let lift = try goal(.lift(exercise: squat.id, reps: 1))
        #expect(near(lift.current, 117.5, 0.01) && near(lift.fraction, 0.4375, 0.001) && near(lift.plan?.target, 140, 0.01) && !lift.isPlanned)
        let rows = (await rig.backend.count("run_goals"), await rig.backend.count("pr_goals"))
        #expect(rows == (5, 1))

        // The same ones without a connection.
        await rig.backend.fail(with: .offline)
        let offline = self.stores(rig, device)
        await offline.refresh()
        #expect(offline.standing.goals == goals && offline.standing.problem == .offline)
    }

    @Test func `A new number goes into the row that is there, also without a connection`() async throws {
        let rig = Rig(), device = Device()
        await seedGoals(rig.backend)
        let stores = stores(rig, device)
        await stores.refresh()
        await rig.backend.fail(with: .offline)
        stores.standing.set(.pace, to: 300)
        stores.standing.set(.distance(.week), to: 25)
        stores.standing.set(.lift(exercise: squat.id, reps: 1), to: 150)
        stores.standing.set(.sessions(.running), to: 3)
        await until { stores.standing.goals.contains { $0.kind == .pace && $0.target == 300 } }
        #expect(stores.standing.goals.first { $0.kind == .distance(.week) }?.target == 25)
        #expect(device.entries.map(\.weeklyTarget) == [4, 3])
        // The distance that the pace is for stays.
        #expect(stores.standing.goals.first { $0.kind == .pace }?.plan == .init(kind: .run(meters: 5_000), target: 1_500))
        await rig.backend.fail(with: nil)
        stores.sync.resume()
        await stores.sync.settle()
        await stores.standing.load()
        let rows = (await rig.backend.count("run_goals"), await rig.backend.count("pr_goals"))
        #expect(rows == (5, 1))
        #expect(near(stores.standing.goals.last?.target, 150, 0.01) && stores.standing.goals.first { $0.kind == .pace }?.target == 300)
    }

    @Test func `A goal is removed only when somebody asks, and all its names go`() async throws {
        let rig = Rig(), device = Device()
        await seedGoals(rig.backend)
        await rig.backend.seed("run_goals", [StandingGoalStore.RunRow(id: UUID(), goalType: "duration", seconds: 9_000)], adding: ["user_id": me.uuidString])
        let stores = stores(rig, device)
        await stores.refresh()
        #expect(stores.standing.goals.filter { $0.kind == .runTime }.count == 1)
        let time = try #require(stores.standing.goals.first { $0.kind == .runTime })
        await rig.backend.fail(with: .offline)
        await stores.standing.remove(time)
        #expect(stores.standing.problem == .offline && stores.standing.goals.contains { $0.kind == .runTime })
        await rig.backend.fail(with: nil)
        await stores.standing.remove(time)
        await until { !stores.standing.goals.contains { $0.kind == .runTime } }
        #expect(stores.standing.problem == nil && !stores.standing.goals.contains { $0.kind == .runTime })
        #expect(await rig.backend.count("run_goals") == 4)
    }

    @Test func `A lift goal that gets weeks is marked, and its row stays`() async throws {
        let rig = Rig(), device = Device()
        await seedGoals(rig.backend)
        await seedSquats(rig.backend, weeks: 8)
        let stores = stores(rig, device)
        await stores.refresh()
        let kind = GoalPlan.Kind.lift(exercise: squat.id)
        #expect(stores.goals.start(stores.goals.draft(kind, target: try #require(stores.goals.baseline(kind).value?.suggestion))))
        await until { stores.standing.goals.last?.isPlanned == true }
        #expect(stores.standing.goals.last?.isPlanned == true && stores.standing.goals.dropLast().allSatisfy { !$0.isPlanned })
        #expect(await rig.backend.count("pr_goals") == 1)
    }

    @Test func `Only one goal alert goes out on a day, and a sleep goal takes over the bedtime`() async throws {
        let nights = (0..<14).map { back -> Night in
            let day = chicago.startOfDay(for: noon).days(-back)
            return Night(day: day, asleep: DateInterval(start: day.addingTimeInterval(-600), end: day.addingTimeInterval(7 * 3_600)), hours: 6.75)
        }
        let rig = Rig(), device = Device()
        let stores = stores(rig, device, MemoryHealth(readings: nights.map { Reading(vital: .sleepHours, source: .appleWatch, day: $0.day, value: $0.hours) }, nights: nights))
        stores.today.wakeMinutes = 420
        await stores.refresh()
        stores.goals.start(stores.goals.draft(.sleep, target: 7.5))
        let bed = try #require(stores.goals.leading?.todayStep?.time)
        #expect(stores.today.bedtime == bed)
        let steps = stores.today.proposals().filter { $0.topic == .goalStep }
        // Three evenings, 45 minutes before bed, and no second alert about the same evening.
        #expect(steps.count == 3 && steps.first?.fireAt == bed.addingTimeInterval(-2_700) && !stores.today.proposals().contains { $0.topic == .bedtime })
        let plan = stores.today.alerts(delivered: [], silent: nil)
        #expect(plan.send.filter { $0.topic == .goalStep }.count == 3)
        // Somebody who turns goal alerts off still gets the bedtime.
        stores.today.set(.goalStep, on: false)
        #expect(stores.today.proposals().contains { $0.topic == .bedtime })
        stores.today.set(.goalStep, on: true)

        // A ticked evening says nothing more, and a reached week is told the next morning, unless somebody has seen it.
        for back in 1...5 { stores.records.save(GoalTick(id: UUID(), goal: stores.goals.leading!.id, day: DayStamp(noon.days(5 - back), calendar: chicago)), .goalDay) }
        rig.clock.move(4 * 86_400)
        stores.goals.refresh()
        let news = try #require(stores.goals.news.first)
        #expect(news.kind == .weekReached(1))
        let mark = try #require(stores.today.proposals().first { $0.topic == .goalMark })
        #expect(mark.id == news.id && mark.fireAt == chicago.startOfDay(for: rig.clock.now).days(1).addingTimeInterval(450 * 60))
        let day = stores.today.alerts(delivered: [], silent: nil).send.filter { $0.topic.isGoal && chicago.isDate($0.fireAt, inSameDayAs: mark.fireAt) }
        #expect(day.map(\.topic) == [.goalMark])
        stores.goals.seen(news)
        #expect(!stores.today.proposals().contains { $0.topic == .goalMark })
    }
}

@Suite struct GoalAlertTests {
    @Test func `Goals share one alert a day, and a milestone goes before a step`() {
        let now = at(2026, 12, 20, 7)
        func item(_ id: String, _ topic: AlertPlan.Topic, _ hours: Double) -> AlertPlan.Item { .init(id: id, topic: topic, fireAt: now.addingTimeInterval(hours * 3_600)) }
        let plan = AlertPlan.make([item("step", .goalStep, 14), item("mark", .goalMark, 1), item("tomorrow", .goalStep, 38), item("other", .goalMark, 2)], delivered: [], now: now, calendar: chicago) { _ in nil }
        #expect(plan.send.map(\.id) == ["mark", "tomorrow"] && plan.skipped == ["step": .cooldown, "other": .cooldown])
        #expect(AlertPlan.make([item("step", .goalStep, 14)], delivered: [(.goalMark, "old", now.addingTimeInterval(-3_600))], now: now, calendar: chicago) { _ in nil }.skipped == ["step": .cooldown])
    }

    @Test func `A session is announced an hour before the usual time, and only when there is one`() {
        func facts(_ hours: [Int]) -> [SessionFacts] { hours.enumerated().map { SessionFacts(id: UUID(), date: at(2026, 12, 1 + $0.offset * 2, $0.element, 10), discipline: .running, minutes: 40) } }
        let now = at(2026, 12, 20, 9)
        #expect(facts([18, 17, 18, 7]).usualStart(.running, now: now, calendar: chicago) == 1_090)
        #expect(facts([18, 17]).usualStart(.running, now: now, calendar: chicago) == nil)
        #expect(facts([6, 12, 18, 21]).usualStart(.running, now: now, calendar: chicago) == nil)
        #expect(facts([18, 17, 18]).usualStart(.lifting, now: now, calendar: chicago) == nil)
    }

    @Test func `A goal alert opens its goal`() {
        let goal = UUID()
        func route(_ event: String, _ topic: String) -> NotificationRoute? {
            NotificationRoute(requestID: "athlete-alert.\(event)", payload: ["version": 1, "type": "athlete_alert", "eventID": event, "accountID": me.uuidString, "topic": topic])
        }
        #expect(route("\(goal.uuidString.lowercased())-2026-12-20", "goalStep")?.destination == .feature(.goal(goal)))
        #expect(route("\(goal.uuidString.lowercased())-mark-4", "goalMark")?.destination == .feature(.goal(goal)))
        #expect(route("something", "goalMark")?.destination == .feature(.goals))
    }
}
