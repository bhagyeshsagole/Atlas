import Foundation
import Testing
@testable import Atlas

@MainActor
@Suite struct SameLiftTests {
    private func exercise(_ name: String, _ muscle: String = "chest", _ category: String = "compound") -> Tables.ExerciseRow {
        Tables.ExerciseRow(id: UUID(), name: name, muscleGroup: muscle, category: category)
    }

    /// One session for each weight, a week apart, with the newest last.
    private func seed(_ backend: MemoryBackend, _ exercise: Tables.ExerciseRow, _ kilograms: [Double], endingDaysAgo ago: Double) async {
        for (index, kg) in kilograms.enumerated() {
            let id = UUID(), date = noon.addingTimeInterval(-(ago + Double(kilograms.count - 1 - index) * 7) * 86_400)
            await backend.seed("workouts", [Tables.WorkoutRow(id: id, workoutType: "lift", startedAt: date, durationSeconds: 3_600)], adding: ["user_id": me.uuidString])
            await backend.seed("workout_sets", [Tables.SetRow(id: UUID(), workoutId: id, exerciseId: exercise.id, setNumber: 1, weightKg: kg, reps: 5, isWarmup: false, isEachHand: false, workouts: .init(startedAt: date))], adding: ["user_id": me.uuidString])
        }
    }

    @Test(arguments: [("Pull-Ups", "pullup"), ("Bench Press (Barbell)", "bench press barbell"), ("Dumbbell Flyes", "DB fly"), ("Calf Raises", "Calf Raise"), ("Lunges", "lunge"), ("RDL", "Romanian Deadlifts")])
    func `Names that differ only in writing are equal`(one: String, other: String) {
        #expect(ExerciseName.key(one) == ExerciseName.key(other))
    }

    @Test(arguments: [("Bench Press (Barbell)", "Bench Press (Dumbbell)"), ("Incline Bench Press", "Bench Press"), ("Leg Press", "Leg Presses 45"), ("Front Squat", "Squat")])
    func `Names that mean another lift are not equal`(one: String, other: String) {
        #expect(ExerciseName.key(one) != ExerciseName.key(other))
    }

    @Test(arguments: [
        ("Bench Press", "Barbell Bench Press", true), ("Bench Press", "Flat Barbell Bench Press", true), ("Bench Press Close Grip", "Close Grip Bench Press", true),
        ("Conventional Deadlift", "Deadlift", true),
        ("Incline Bench Press", "Flat Bench Press", false), ("Bench Press", "Flat Bench Press Machine", false), ("Bench Press", "Dumbbell Bench Press", false),
        ("Bench Press", "Close Grip Bench Press", false), ("Sumo Deadlift", "Deadlift", false), ("Front Squat", "Back Squat", false), ("Paused Squat", "Squat", false),
        ("Single Leg Press", "Leg Press", false),
    ])
    func `Only names of the same movement are offered`(one: String, other: String, isOffered: Bool) {
        func movement(_ name: String) -> Movement { Movement(name: name, muscle: name.contains("Bench") ? "chest" : "legs", category: "compound") }
        #expect(LiftMatch.isLikely(Set(ExerciseName.words(one)), movement(one), Set(ExerciseName.words(other)), movement(other)) == isOffered)
    }

    @Test func `Three bench names become one history, and taking it back restores all three`() async throws {
        let rig = Rig(), plain = exercise("Bench Press"), barbell = exercise("Barbell Bench Press"), flat = exercise("Flat Barbell Bench Press"), machine = exercise("Flat Bench Press Machine", "chest", "machine")
        await rig.backend.seed("exercises", [plain, barbell, flat, machine])
        await seed(rig.backend, plain, [80, 85, 90], endingDaysAgo: 40)
        await seed(rig.backend, barbell, [92.5, 95], endingDaysAgo: 14)
        await seed(rig.backend, flat, [100], endingDaysAgo: 2)
        await seed(rig.backend, machine, [60, 70], endingDaysAgo: 3)
        let stores = rig.stores(), strength = stores.strength
        await stores.refresh()
        let before = stores.history.current
        #expect(before.log.points[plain.id]?.count == 3 && before.log.points[flat.id]?.count == 1 && before.log.points.keys.count == 4)
        #expect(strength.matches.count == 3 && strength.matches.allSatisfy { $0.first != machine.id && $0.second != machine.id })

        let match = try #require(strength.matches.first)
        await strength.merge(match.first, with: match.second)
        #expect(strength.matches.count == 1)
        let last = try #require(strength.matches.first)
        await strength.merge(last.first, with: last.second)
        let merged = stores.history.current
        #expect(strength.matches.isEmpty && merged.log.points.keys.count == 2)
        for name in [plain, barbell, flat] {
            #expect(merged.log.points[name.id]?.map(\.topKg) == [80, 85, 90, 92.5, 95, 100])
            #expect(strength.plan(for: name.id).last.first?.kg == 100)
            #expect(strength.chart(name.id, .year).points.count == 6)
        }
        // The most used name speaks for the lift.
        #expect(strength.names(of: flat.id).map(\.name).first == "Bench Press" && strength.names(of: flat.id).count == 3)
        // No set was touched.
        #expect(merged.sets == before.sets)
        #expect(await rig.backend.count("workout_sets") == 8)

        // The next start and another phone know it as well.
        await stores.sync.settle()
        let phone = AthleteStores(account: me, backend: rig.backend, health: MemoryHealth(), directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), defaults: rig.defaults, calendar: chicago, now: { noon })
        await phone.refresh()
        #expect(phone.history.current.log == merged.log)

        await strength.separate(barbell.id)
        #expect(stores.history.current.log.points[barbell.id]?.map(\.topKg) == [92.5, 95])
        #expect(stores.history.current.log.points[flat.id]?.map(\.topKg) == [80, 85, 90, 100])
        await strength.separate(flat.id)
        #expect(stores.history.current.log == before.log)
        #expect(strength.matches.isEmpty, "A pair that was split isn't offered again")
        // And it can be put together again.
        await strength.merge(barbell.id, with: plain.id)
        #expect(stores.history.current.log.points[plain.id]?.count == 5)
    }

    @Test func `Equal names belong together at once, and the person can split them`() async throws {
        let rig = Rig(), shared = exercise("Pull-Up", "back", "bodyweight"), own = exercise("Pull Ups", "back", "bodyweight")
        await rig.backend.seed("exercises", [shared, own])
        await seed(rig.backend, shared, [0, 5], endingDaysAgo: 10)
        await seed(rig.backend, own, [10], endingDaysAgo: 1)
        let stores = rig.stores()
        await stores.refresh()
        #expect(stores.history.current.log.points[own.id]?.count == 3)
        stores.strength.save(ExerciseGoal(id: shared.id, goal: .init()))
        stores.strength.setup("Wide bar", for: shared.id)
        #expect(stores.strength.plan(for: own.id).goal?.id == shared.id && stores.strength.plan(for: own.id).setup == "Wide bar")
        await stores.strength.separate(own.id)
        #expect(stores.history.current.log.points[own.id]?.count == 1 && stores.history.current.log.points[shared.id]?.count == 2)
        #expect(stores.strength.plan(for: own.id).goal == nil)
    }

    @Test func `A no is remembered`() async throws {
        let rig = Rig(), one = exercise("Deadlift", "back"), other = exercise("Conventional Deadlift", "back")
        await rig.backend.seed("exercises", [one, other])
        await seed(rig.backend, one, [100], endingDaysAgo: 3)
        await seed(rig.backend, other, [110], endingDaysAgo: 1)
        let stores = rig.stores()
        await stores.refresh()
        let match = try #require(stores.strength.matches.first)
        await stores.strength.keepApart(match.first, match.second)
        #expect(stores.strength.matches.isEmpty && stores.history.current.log.points.keys.count == 2)
        let next = rig.stores()
        await next.refresh()
        #expect(next.strength.matches.isEmpty)
    }

    @Test func `When two phones disagree the lifts stay apart`() {
        let a = SameLifts.Exercise(id: UUID(), name: "A", sessions: 1), b = SameLifts.Exercise(id: UUID(), name: "B", sessions: 2), c = SameLifts.Exercise(id: UUID(), name: "C", sessions: 3)
        let lifts = SameLifts([a, b, c], links: [.init(id: UUID(), first: a.id, second: b.id, isSame: true), .init(id: UUID(), first: b.id, second: c.id, isSame: true), .init(id: UUID(), first: a.id, second: c.id, isSame: false)])
        #expect(!lifts.isSame(a.id, c.id))
        #expect(lifts.isSame(a.id, b.id) != lifts.isSame(b.id, c.id))
    }
}
