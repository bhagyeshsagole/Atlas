import Foundation
import Testing
@testable import Atlas

@MainActor
struct FuelStoreTests {
    private func seed(_ backend: MemoryBackend, days: Int, kcal: Int = 2_600) async {
        await backend.seed("food_logs", (1...days).flatMap { day in
            ["breakfast", "dinner"].map { type in
                Tables.MealRow(id: UUID(), mealType: type, description: type == "breakfast" ? "Oats" : "Rice and chicken", calories: kcal / 2, proteinG: 70, carbsG: 150, fatG: 40,
                               loggedAt: noon.addingTimeInterval(-Double(day) * 86_400))
            }
        })
        await backend.seed("nutrition_goals", [FuelStore.GoalRow(dailyCalorieTarget: 2_600, dailyProteinTargetG: 160, dailyCalorieFloor: 2_000)], adding: ["is_active": "true"])
    }

    @Test func energyUseNeedsFoodAndWeight() async {
        let rig = Rig()
        await seed(rig.backend, days: 28)
        let stores = rig.stores()
        await stores.fuel.load()
        #expect(stores.fuel.expenditure.value == nil)
        let scale = rig.stores(MemoryHealth(weighings: (0..<28).map { Weighing(day: noon.addingTimeInterval(-Double($0) * 86_400), kg: 80) }))
        await scale.fuel.load()
        let result = scale.fuel.expenditure.value
        #expect(result != nil)
        #expect(abs((result?.kcal ?? 0) - 2_600) < 60)
    }

    @Test func anIncompleteDayIsLeftOutOnceMarked() async {
        let rig = Rig()
        await seed(rig.backend, days: 14)
        let stores = rig.stores()
        await stores.fuel.load()
        let day = noon.addingTimeInterval(-86_400)
        stores.fuel.setComplete(false, on: day)
        #expect(stores.fuel.state.value?.first { chicago.isDate($0.day, inSameDayAs: day) }?.isComplete == false)
        await stores.sync.settle()
        #expect(await rig.backend.count("nutrition_days") == 1)
    }

    @Test func theSplitFollowsTheFatShareAndAddsUp() async throws {
        let rig = Rig()
        await seed(rig.backend, days: 2)
        let stores = rig.stores()
        #expect(stores.fuel.goal == nil)
        #expect(stores.fuel.remaining == nil)
        await stores.fuel.load()
        let goal = try #require(stores.fuel.goal)
        #expect(goal.proteinG == 160)
        #expect(abs(goal.proteinG * 4 + goal.carbsG * 4 + goal.fatG * 9 - 2_600) <= 8)
    }

    @Test func mealsAreSavedOnceAndCountAtOnce() async throws {
        let rig = Rig()
        await seed(rig.backend, days: 3)
        let stores = rig.stores()
        await stores.fuel.load()
        #expect(stores.fuel.memory.frequent(now: noon).count == 2)
        let copies = stores.fuel.memory.copies(of: noon.addingTimeInterval(-86_400), to: noon, calendar: chicago)
        stores.fuel.save(copies)
        stores.fuel.save(copies)
        await stores.sync.settle()
        #expect(await rig.backend.count("food_logs") == 8)
        #expect(stores.fuel.remaining?.kcal == 0)
    }

    @Test func typedWeightWinsOverTheScale() async {
        let rig = Rig(), stores = rig.stores(MemoryHealth(weighings: [Weighing(day: noon, kg: 79)]))
        stores.fuel.logWeight(kg: 80.5)
        await stores.fuel.load()
        #expect(stores.fuel.weighings.map(\.kg) == [80.5])
    }

    @Test func lateCaffeineShowsAtBedtime() {
        let stores = Rig().stores()
        #expect(stores.fuel.caffeine(at: noon) == nil)
        stores.fuel.log(.caffeine, amount: 200, at: noon.addingTimeInterval(-5 * 3_600))
        #expect(stores.fuel.caffeine(at: noon).map { abs($0.mg - 100) < 1 } == true)
    }
}

@MainActor
struct SharingStoreTests {
    private func grant(_ metric: SharedMetric, _ status: String = "approved", from owner: UUID = friend, to viewer: UUID = me) -> Tables.GrantRow {
        .init(ownerId: owner, viewerId: viewer, role: .friend, metric: metric.rawValue, status: status, requestedAt: noon)
    }

    private func load(_ grants: [Tables.GrantRow]) async -> (Rig, AthleteStores) {
        let rig = Rig()
        await rig.backend.seed("sharing_grants", grants)
        await rig.backend.answer("shared_sleep") { _ in Data(#"[{"day":"2026-12-13","hours":7.5},{"day":"2026-12-12","hours":6.5}]"#.utf8) }
        await rig.backend.seed("workouts", [Tables.WorkoutRow(id: UUID(), workoutType: "run", startedAt: noon.addingTimeInterval(-86_400), durationSeconds: 1_800)], adding: ["user_id": friend.uuidString])
        let stores = rig.stores()
        await stores.sharing.load()
        return (rig, stores)
    }

    @Test func aFriendShowsOnlyWhatTheyApproved() async {
        let (_, stores) = await load([grant(.sleepSummary), grant(.workouts, "pending")])
        #expect(stores.sharing.status(of: .workouts, from: friend) == .pending)
        stores.sharing.open(stores.sharing.scope(for: friend, as: .friend))
        await stores.sharing.loadFriend()
        let summary = stores.sharing.friend
        #expect(summary?.sleep.value?.count == 2)
        #expect(summary?.sessions == .hiddenByPrivacySetting(.workouts))
        #expect(summary?.recovery == .hiddenByPrivacySetting(.recoverySummary))
        #expect(summary?.delta.rows.first { $0.line == .sleep }?.theirs.value == 420)
        #expect(summary?.delta.rows.first { $0.line == .sessions }?.theirs.value == nil)
    }

    @Test func aGrantThatClosesEmptiesTheScreen() async {
        let (rig, stores) = await load([grant(.sleepSummary)])
        stores.sharing.open(stores.sharing.scope(for: friend, as: .friend))
        await stores.sharing.loadFriend()
        #expect(stores.sharing.friend != nil)
        try? await rig.backend.change(Tables.grants, ["status": "revoked"], [.equals("owner_id", friend)])
        await stores.sharing.load()
        #expect(stores.sharing.friend == nil)
        #expect(!stores.sharing.scope.allows(.sleepSummary))
    }

    @Test func goingBackToMyselfLeavesNothingOfTheFriend() async {
        let (_, stores) = await load([grant(.sleepSummary)])
        stores.sharing.open(stores.sharing.scope(for: friend, as: .friend))
        await stores.sharing.loadFriend()
        stores.sharing.open(.selfAccount(me))
        #expect(stores.sharing.friend == nil)
        #expect(stores.sharing.scope.canEdit)
    }

    @Test func givingSendsTheWholeChoice() async throws {
        let (rig, stores) = await load([])
        await rig.backend.answer("set_access") { data in
            let sent = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            guard sent?["as_role"] as? String == "coach", sent?["metrics"] as? [String] == ["climbing", "workouts"] else { throw Problem.other }
            return Data("null".utf8)
        }
        try await stores.sharing.give([.workouts, .climbing], to: friend, as: .coach)
    }
}

@MainActor
struct SocialStoreTests {
    @Test func aCheckInCanBeWrittenOffline() async {
        let rig = Rig(), stores = rig.stores()
        await rig.backend.fail(with: .offline)
        var checkIn = stores.coaching.checkIn(for: friend, on: noon)
        #expect(checkIn.weekStart.text == "2026-12-14")
        checkIn.energy = 4
        stores.coaching.send(checkIn)
        #expect(stores.coaching.checkIn(for: friend, on: noon).energy == 4)
        await rig.backend.fail(with: nil)
        stores.sync.resume()
        await stores.sync.settle()
        #expect(await rig.backend.count("check_ins") == 1)
        let sent = await rig.backend.writes.first.map { String(decoding: $0.json, as: UTF8.self) } ?? ""
        // The answer of the coach isn't the athlete's to send.
        #expect(!sent.contains("reply"))
        #expect(sent.contains(#""stress":null"#))
    }

    @Test func coachTargetsKeepTheirMeaning() async throws {
        let rig = Rig(), stores = rig.stores()
        try await stores.coaching.propose(.nutrition(MacroTargets(kcal: 2_600, proteinG: 160, carbsG: 300, fatG: 80)), to: friend)
        try await stores.coaching.propose(.trainingDays(5), to: friend)
        let plans = stores.coaching.targets.compactMap(CoachingStore.Plan.init)
        #expect(plans.contains(.trainingDays(5)))
        #expect(plans.count == 2)
    }

    @Test func aDigestOfAnotherAthleteDoesNotStay() async {
        let rig = Rig(), stores = rig.stores()
        await rig.backend.answer("weekly_digest") { _ in Data(#"{"athlete":"\#(friend.uuidString)","week_start":"2026-12-14","training":null}"#.utf8) }
        await stores.coaching.loadDigest(of: friend, week: noon)
        #expect(stores.coaching.digest.value?.athlete == friend)
        #expect(stores.coaching.digest.value?.training == nil)
        await rig.backend.fail(with: .offline)
        await stores.coaching.loadDigest(of: me, week: noon)
        #expect(stores.coaching.digest == .offline(nil))
    }

    @Test func aStoryThatFailsLeavesNoPicture() async throws {
        let rig = Rig(), stores = rig.stores()
        await rig.backend.hide(["stories"])
        await #expect(throws: Problem.notDeployed) { try await stores.crew.post(Data([1]), caption: nil, discipline: .running) }
        await rig.backend.hide([])
        try await stores.crew.post(Data([1, 2]), caption: "Tempo", discipline: .running)
        let story = try #require(stores.crew.stories.first)
        #expect(story.imagePath.hasPrefix(me.uuidString.lowercased() + "/"))
        #expect(try await stores.crew.picture(of: story) == Data([1, 2]))
    }

    @Test func peopleWithoutANumberAreNotLast() async throws {
        let rig = Rig(), stores = rig.stores()
        await rig.backend.answer("challenge_board") { _ in Data(#"[{"user_id":"\#(me.uuidString)","value":4},{"user_id":"\#(friend.uuidString)","value":null}]"#.utf8) }
        let challenge = UUID()
        try await stores.crew.loadBoard(challenge)
        #expect(stores.crew.ranking(challenge).map(\.entry.id) == [me])
        #expect(stores.crew.unranked[challenge] == [friend])
    }

    @Test func whoopSaysWhatIsMissing() async throws {
        let rig = Rig(), stores = rig.stores()
        #expect(await stores.wearable.startSignIn() == nil)
        #expect(stores.wearable.connection == .needsSetup)
        await stores.wearable.load()
        #expect(stores.wearable.connection == .notConnected)
        await rig.backend.answer("whoop-connect") { data in
            data.contains(Data(#""action":"start""#.utf8)) ? Data(#"{"url":"https://api.prod.whoop.com/oauth/oauth2/auth"}"#.utf8) : Data(#"{"status":"connected"}"#.utf8)
        }
        #expect(await stores.wearable.startSignIn()?.host() == "api.prod.whoop.com")
        // The athlete said no on WHOOP's page.
        await stores.wearable.finishSignIn(try #require(URL(string: "atlas://whoop?error=access_denied")))
        #expect(stores.wearable.connection == .notConnected)
        // WHOOP refused for another reason. That may not look like nothing happened.
        await stores.wearable.finishSignIn(try #require(URL(string: "atlas://whoop?error=server_error")))
        #expect(stores.wearable.connection == .failed(.other))
    }

    @Test func whoopSaysWhenNobodyElseCanConnect() async throws {
        let rig = Rig(), stores = rig.stores()
        await rig.backend.answer("whoop-connect") { _ in Data(#"{"full":true}"#.utf8) }
        #expect(await stores.wearable.startSignIn() == nil)
        #expect(stores.wearable.connection == .full)
        await rig.backend.answer("whoop-connect") { _ in Data("{}".utf8) }
        #expect(await stores.wearable.startSignIn() == nil)
        #expect(stores.wearable.connection == .failed(.unreadable))
    }
}

@MainActor
struct TodayStoreTests {
    @Test func theDayIsInOrder() async {
        let rig = Rig()
        await rig.backend.seed("workouts", [Tables.WorkoutRow(id: UUID(), workoutType: "run", title: "Easy run", startedAt: at(2026, 12, 14, 7), durationSeconds: 1_800)])
        await rig.backend.seed("food_logs", [Tables.MealRow(id: UUID(), mealType: "breakfast", description: "Oats", calories: 500, loggedAt: at(2026, 12, 14, 9))])
        let stores = rig.stores()
        await stores.refresh()
        stores.fuel.log(.caffeine, amount: 95, at: at(2026, 12, 14, 6, 30))
        let day = stores.today.timeline(on: noon)
        #expect(day.events.map(\.kind) == [.caffeine, .workout, .meal])
        #expect(stores.today.timeline(on: at(2026, 12, 1)).events.isEmpty)
    }

    @Test func aHiddenSportKeepsItsHistory() async {
        let rig = Rig()
        await seedSquats(rig.backend, weeks: 2)
        let stores = rig.stores()
        await stores.history.load()
        #expect(stores.today.quickActions().contains(.start(.lifting)))
        stores.today.set(.lifting, on: false)
        #expect(!stores.today.quickActions().contains(.start(.lifting)))
        #expect(stores.history.current.workouts.count == 2)
        #expect(!rig.stores().today.disciplines.shows(.lifting))
    }

    @Test func theRaceListLeadsTheNightBefore() {
        let stores = Rig().stores()
        let race = RaceEvent(name: "Half", day: at(2026, 12, 15, 7), distance: .runHalf, priority: .a)
        stores.endurance.save(race)
        guard case .checklist = stores.today.quickActions().first else { Issue.record("Expected the race list"); return }
        var list = stores.endurance.checklist(for: race)
        for item in list.items { list.mark(item.id, done: true, at: noon) }
        stores.endurance.save(list)
        #expect(!stores.today.quickActions().contains(.checklist(list.id)))
    }

    @Test func alertsRespectSilentHoursAndChoices() {
        let rig = Rig(), stores = rig.stores()
        let race = RaceEvent(name: "Half", day: at(2026, 12, 15, 7), distance: .runHalf, priority: .a)
        stores.endurance.save(race)
        let silent = QuietHours(start: 17 * 60, end: 21 * 60)
        let plan = stores.today.alerts(delivered: [], silent: silent)
        let countdown = plan.send.first { $0.topic == .raceCountdown }
        #expect(countdown?.fireAt == at(2026, 12, 14, 21))
        stores.today.set(.raceCountdown, on: false)
        #expect(stores.today.alerts(delivered: [], silent: silent).send.allSatisfy { $0.topic != .raceCountdown })
        #expect(stores.today.alerts(delivered: [(.morningBrief, "brief-2026-12-15", noon)], silent: nil).send.allSatisfy { $0.id != "brief-2026-12-15" })
    }

    @Test func removingARaceTakesItsPlansAlong() throws {
        let stores = Rig().stores()
        let race = RaceEvent(name: "Olympic", day: at(2027, 6, 1), distance: .olympic, priority: .a)
        stores.endurance.save(race)
        let budget = try #require(TriathlonBudget(goal: 9_000, distance: .olympic))
        stores.endurance.save(budget, for: race)
        #expect(stores.endurance.budget(for: race) == budget)
        stores.endurance.remove(race)
        #expect(stores.endurance.budget(for: race) == nil)
        #expect(stores.endurance.races.isEmpty)
    }
}
