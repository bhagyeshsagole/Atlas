import Foundation
import Supabase
import Testing
@testable import Atlas

/// The new stores against the real migrations, through the same adapter the app uses.
@MainActor
@Suite("Stores on the real database", .serialized, .localDatabase)
struct DBAthleteStoresTests {
    private func stores(_ person: LocalDatabase.Person, _ directory: URL = .temporaryDirectory.appending(path: UUID().uuidString)) -> AthleteStores {
        AthleteStores(account: person.id, backend: SupabaseBackend(client: person.client), health: MemoryHealth(), directory: directory, defaults: UserDefaults(suiteName: UUID().uuidString)!)
    }

    private func backend(_ person: LocalDatabase.Person) -> SupabaseBackend { SupabaseBackend(client: person.client) }

    @Test("A key for an assistant is made, changed and removed by its owner only")
    func assistants() async throws {
        let athlete = try await LocalDatabase.person(), stranger = try await LocalDatabase.person()
        let phone = stores(athlete).assistants, other = stores(stranger).assistants
        await phone.load()
        await phone.makeKey(for: "Claude", sharesHealth: false)
        #expect(phone.problem == nil && phone.fresh != nil)
        let key = try #require(phone.keys.value?.first)
        #expect(key.name == "Claude" && !key.sharesHealth && key.lastUsedAt == nil && phone.keys.value?.count == 1)
        await phone.share(health: true, with: key)
        #expect(phone.problem == nil && phone.keys.value?.first?.sharesHealth == true)

        await other.load()
        #expect(other.keys.value == nil)
        await other.remove(key)
        await phone.load()
        #expect(phone.keys.value?.count == 1)
        await phone.remove(key)
        #expect(phone.problem == nil && phone.keys.value == nil)
    }

    @Test("Private logs are saved, corrected and read by another phone of the same person, and by nobody else")
    func logs() async throws {
        let athlete = try await LocalDatabase.person(), stranger = try await LocalDatabase.person()
        let phone = stores(athlete), today = Date.now
        await phone.journal.load()
        phone.journal.set(JournalEntry(day: today, tag: .alcohol, level: 2))
        phone.journal.set(JournalEntry(day: today, tag: .alcohol, level: 4))
        phone.journal.finish(today)
        phone.fuel.log(.caffeine, amount: 95, name: "Espresso")
        phone.fuel.logWeight(kg: 80)
        phone.fuel.logWeight(kg: 79.5)
        phone.fuel.setComplete(true, on: today)
        phone.records.save(GearItem(name: "Goggles", kind: .goggles, addedOn: today), .gear)
        await phone.sync.settle()
        #expect(phone.sync.refused.isEmpty && phone.sync.waiting == 0 && !phone.sync.isWaitingForServer)

        let tablet = stores(athlete)
        await tablet.journal.load()
        await tablet.fuel.load()
        await tablet.records.refresh()
        #expect(tablet.journal.entries(on: today).map(\.level) == [4])
        #expect(tablet.journal.journaled.count == 1)
        #expect(tablet.fuel.drinks.map(\.amount) == [95] && tablet.fuel.weighings.map(\.kg) == [79.5])
        #expect(tablet.records.list(.gear).map(\.name) == ["Goggles"])
        // Another device that changes the same day and tag corrects the row instead of adding one.
        tablet.journal.set(JournalEntry(day: today, tag: .alcohol, level: 1))
        await tablet.sync.settle()
        #expect(tablet.sync.refused.isEmpty)
        #expect(await athlete.client.visible("journal_entries", [:]).count == 1)
        for table in ["journal_entries", "journal_days", "intake_logs", "body_weights", "nutrition_days", "athlete_records"] {
            #expect(await stranger.client.visible(table, [:]).isEmpty, "\(table)")
        }
    }

    @Test("A session with every kind of set and climb is saved once, even when it is sent twice")
    func session() async throws {
        let athlete = try await LocalDatabase.person(), phone = stores(athlete)
        let exercise = try #require(UUID(uuidString: try await athlete.client.defaultExercise()))
        let start = Date.now.addingTimeInterval(-7_200)
        var session = FinishedSession(id: UUID(), discipline: .lifting, title: "Upper", start: start, end: start.addingTimeInterval(3_600), seconds: 3_600)
        session.sets = SetKind.allCases.enumerated().map { index, kind in
            FinishedSession.LoggedSet(set: StrengthSet(workout: session.id, exercise: exercise, date: start.addingTimeInterval(Double(index) * 60), kg: 60, reps: 8, rir: 2, kind: kind, seconds: kind == .timed ? 30 : nil))
        }
        try phone.history.save(session)
        try phone.history.save(session)
        var climbing = FinishedSession(id: UUID(), discipline: .ropeClimbing, title: "Ropes", start: start, end: start.addingTimeInterval(3_600), seconds: 3_600)
        climbing.climbs = [ClimbEntry(id: UUID(), session: climbing.id, date: start, scale: .yds, grade: "5.11a", mode: .lead, place: .outdoor, outcome: .onsight, attempts: 1),
                           ClimbEntry(id: UUID(), session: climbing.id, date: start, scale: .french, grade: "7a", mode: .sport, place: .indoor, outcome: .attempt, attempts: 3, highPoint: 80)]
        try phone.history.save(climbing)
        await phone.sync.settle()
        #expect(phone.sync.refused == [])
        #expect(await athlete.client.visible("workouts", [:]).count == 2)
        #expect(await athlete.client.visible("workout_sets", [:]).count == SetKind.allCases.count)
        let climbs = await athlete.client.visible("climbing_logs", [:])
        #expect(Set(climbs.compactMap { $0["result"]?.stringValue }) == ["flash", "project"])
        #expect(Set(climbs.compactMap { $0["outcome"]?.stringValue }) == ["onsight", "attempt"])

        let other = stores(athlete)
        await other.history.load()
        #expect(other.history.current.workouts.count == 2 && other.history.current.sets.count == SetKind.allCases.count)
        #expect(Set(other.history.current.climbs.map(\.outcome)) == [.onsight, .attempt])
    }

    @Test("Sharing opens after approval, closes at once, and the owner sees what happened")
    func sharing() async throws {
        let circle = try await Circle(), owner = stores(circle.athlete), viewer = stores(circle.friend)
        try await viewer.sharing.ask(circle.athlete.id, for: [.bodyMetrics, .sleepSummary], as: .friend)
        await viewer.sharing.load()
        #expect(viewer.sharing.status(of: .bodyMetrics, from: circle.athlete.id) == .pending)
        owner.fuel.logWeight(kg: 80)
        await owner.sync.settle()
        #expect(await circle.friend.client.visible("body_weights", [:]).isEmpty)
        await owner.sharing.load()
        #expect(owner.sharing.requests.count == 2)
        try await owner.sharing.give([.bodyMetrics], to: circle.friend.id, as: .friend)
        #expect(await circle.friend.client.visible("body_weights", [:]).count == 1)
        #expect(await circle.stranger.client.visible("body_weights", [:]).isEmpty)
        try await owner.sharing.stopSharing(with: circle.friend.id, as: .friend)
        #expect(await circle.friend.client.visible("body_weights", [:]).isEmpty)
        await owner.sharing.load()
        #expect(owner.sharing.events.count >= 4)
        // A stranger can't ask.
        await #expect(throws: (any Error).self) { try await stores(circle.stranger).sharing.ask(circle.athlete.id, for: [.workouts], as: .friend) }
    }

    @Test("A check-in, a reply, a suggestion and comments between an athlete and a coach")
    func coaching() async throws {
        let circle = try await Circle(), athlete = stores(circle.athlete), coach = stores(circle.coach)
        var checkIn = athlete.coaching.checkIn(for: circle.coach.id, on: .now)
        checkIn.energy = 4
        athlete.coaching.send(checkIn)
        checkIn.wins = "Slept well"
        athlete.coaching.send(checkIn)
        await athlete.sync.settle()
        #expect(athlete.sync.refused.isEmpty)
        await coach.coaching.load()
        let received = try #require(coach.coaching.checkIns.value?.first)
        #expect(received.wins == "Slept well")
        try await coach.coaching.reply("Good. Add a set.", to: received)
        try await coach.coaching.propose(.trainingDays(4), to: circle.athlete.id)
        await athlete.coaching.load()
        #expect(athlete.coaching.checkIns.value?.first?.reply == "Good. Add a set.")
        let target = try #require(athlete.coaching.targets.first)
        try await athlete.coaching.answer(target, accept: true)
        let today = CoachingStore.Anchor.day(DayStamp(.now))
        try await athlete.coaching.comment("Knee felt fine", on: today, of: circle.athlete.id)
        try await athlete.coaching.loadComments(on: today, of: circle.athlete.id)
        #expect(athlete.coaching.comments(on: today, of: circle.athlete.id).count == 1)
        await athlete.coaching.loadDigest(of: circle.athlete.id, week: .now)
        #expect(athlete.coaching.digest.value != nil)
        await #expect(throws: (any Error).self) { try await stores(circle.stranger).coaching.comment("Hi", on: today, of: circle.athlete.id) }
    }

    @Test("A coach keeps training and meals after approval, needs a yes for health, and loses an item at once")
    func coachAccess() async throws {
        let circle = try await Circle(), athlete = stores(circle.athlete)
        let session = FinishedSession(id: UUID(), discipline: .running, title: "Run", start: .now.addingTimeInterval(-3_600), end: .now, seconds: 3_600, meters: 8_000)
        try athlete.history.save(session)
        await athlete.sync.settle()
        try await circle.athlete.client.from("health_metrics").insert(["user_id": circle.athlete.key, "date": "2026-12-01", "sleep_hours": 7.5, "readiness_score": "green"] as Row, returning: .minimal).execute()
        #expect(await circle.coach.client.visible("workouts", [:]).count == 1)
        #expect(await circle.coach.client.visible("run_details", [:]).count == 1)
        #expect(await circle.coach.client.visible("health_metrics", [:]).isEmpty)
        for person in [circle.pendingCoach, circle.formerCoach] { #expect(await person.client.visible("workouts", [:]).isEmpty) }
        try await athlete.sharing.give([.nutritionSummary, .sleepSummary, .recoverySummary], to: circle.coach.id, as: .coach)
        #expect(await circle.coach.client.visible("health_metrics", [:]).count == 1)
        #expect(await circle.coach.client.visible("workouts", [:]).isEmpty)
    }

    @Test("Challenges, invites, stories, reactions, nudges, blocks and reports")
    func crew() async throws {
        let circle = try await Circle(), host = stores(circle.athlete), guest = stores(circle.friend)
        let challenge = Challenge(id: UUID(), title: "December", metric: .sessions, starts: .now.addingTimeInterval(-86_400), ends: .now.addingTimeInterval(86_400 * 20), goal: 12)
        try await host.crew.create(challenge, inviting: [circle.friend.id])
        await guest.crew.load()
        #expect(guest.crew.status(in: challenge.id) == "invited")
        try await guest.crew.answer(challenge.id, join: true)
        try await guest.crew.loadBoard(challenge.id)
        #expect(guest.crew.status(in: challenge.id) == "joined")

        try await host.crew.invite(circle.friend.id, to: .bouldering, at: .now.addingTimeInterval(86_400), place: "First Ascent", note: nil)
        await guest.crew.load()
        let invite = try #require(guest.crew.invites.first)
        try await guest.crew.answer(invite, accept: true)
        await host.crew.load()
        #expect(host.crew.invites.first?.status == "accepted")

        // The local database has no file storage, so the row stands in for a posted picture.
        let story = UUID(), path = "\(circle.athlete.id.atlasId)/\(story.atlasId).jpg"
        try await backend(circle.athlete).save(Tables.StoryRow(id: story, userId: circle.athlete.id, imagePath: path, createdAt: .now, expiresAt: .now), in: Tables.stories)
        await guest.crew.load()
        #expect(guest.crew.stories.map(\.id) == [story])
        try await guest.crew.react(.fire, to: story, .story)
        try await guest.crew.react(.strong, to: story, .story)
        try await host.crew.loadReactions([story])
        #expect(host.crew.reactions[story]?.map(\.kind) == ["strong"])

        #expect(try await guest.crew.nudge(circle.athlete.id, .train))
        #expect(try await guest.crew.nudge(circle.athlete.id, .train) == false)
        try await host.crew.report(circle.friend.id, .profile, item: nil, reason: .spam, note: nil)
        #expect(await circle.athlete.client.visible("content_reports", [:]).isEmpty)
        try await host.crew.block(circle.friend.id)
        await host.crew.load()
        #expect(host.crew.blocked == [circle.friend.id])
        await #expect(throws: (any Error).self) { try await stores(circle.stranger).crew.invite(circle.athlete.id, to: .running, at: .now.addingTimeInterval(9_000), place: nil, note: nil) }
    }

    @Test("Two people can each keep a goal for the same built-in exercise, and the new kinds of records are accepted")
    func sharedExercise() async throws {
        let one = try await LocalDatabase.person(), two = try await LocalDatabase.person()
        let exercise = try #require(UUID(uuidString: try await one.client.defaultExercise()))
        // The ID of a record is taken once for everybody, which is why a goal can't use the exercise's own.
        let row = AthleteRecords.Row(id: exercise, kind: "progression_goal", payload: JSONText(data: Data("{}".utf8)), happenedAt: .now, editedAt: .now)
        try await backend(one).save(row, in: AthleteRecords.table)
        await #expect(throws: (any Error).self) { try await backend(two).save(row, in: AthleteRecords.table) }
        for person in [one, two] {
            let phone = stores(person)
            phone.strength.save(ExerciseGoal(id: exercise, goal: .init(reps: 3...5)))
            phone.preferences.change { $0.sex = .female }
            await phone.sync.settle()
            #expect(phone.sync.refused.isEmpty && phone.sync.waiting == 0)
            let tablet = stores(person)
            await tablet.records.refresh()
            #expect(tablet.strength.plan(for: exercise).goal?.goal.reps == 3...5)
            #expect(tablet.preferences.colors == .duskGold)
        }
        for kind in ["night", "food_target", "exercise_link", "after_session", "goal", "goal_day", "tape"] {
            try await backend(one).save(AthleteRecords.Row(id: UUID(), kind: kind, payload: row.payload, happenedAt: .now, editedAt: .now), in: AthleteRecords.table)
        }
        // An older server refuses a new kind the same way, and then the row waits instead of asking the person.
        await #expect(throws: Problem.notDeployed) { try await backend(one).save(AthleteRecords.Row(id: UUID(), kind: "from_the_future", payload: row.payload, happenedAt: .now, editedAt: .now), in: AthleteRecords.table) }
    }

    @Test("Server errors become problems the screens can explain")
    func problems() async throws {
        let person = try await LocalDatabase.person(), other = try await LocalDatabase.person(), backend = backend(person)
        func problem(_ work: () async throws -> Void) async -> Problem? { do { try await work(); return nil } catch { return error as? Problem } }
        #expect(await problem { _ = try await backend.read("no_such_table", columns: "id", filters: [], order: "id", from: 0, count: 1) } == .notDeployed)
        #expect(await problem { _ = try await backend.read("workouts", columns: "id,no_such_column", filters: [], order: "id", from: 0, count: 1) } == .notDeployed)
        #expect(await problem { _ = try await backend.call("no_such_function", Data("{}".utf8)) } == .notDeployed)
        let row = Tables.WorkoutWrite(id: UUID(), userId: other.id, workoutType: "lift", startedAt: .now, endedAt: .now, durationSeconds: 60)
        #expect(await problem { try await backend.save(row, in: Tables.workoutWrites) } == .notAllowed)
    }
}
