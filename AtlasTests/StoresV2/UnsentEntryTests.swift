import Foundation
import Testing
@testable import Atlas

/// Entries that the server can't take yet, because its tables are missing or there is no connection.
@MainActor @Suite struct UnsentEntryTests {
    @Test func entriesThatWaitForTheServerStayOnScreen() async throws {
        let rig = Rig()
        await rig.backend.hide(["workout_extras", "intake_logs", "journal_entries", "journal_days", "body_weights", "nutrition_days", "athlete_records", "check_ins"])
        let id = UUID()
        await rig.backend.seed("workouts", [Tables.WorkoutRow(id: id, workoutType: "lift", startedAt: noon.addingTimeInterval(-3_600), durationSeconds: 600)])
        await rig.backend.seed("food_logs", [Tables.MealRow(id: UUID(), mealType: "lunch", description: "Rice", calories: 600, loggedAt: noon)])
        let stores = rig.stores()
        await stores.refresh()
        stores.fuel.log(.water, amount: 250)
        stores.fuel.logWeight(kg: 80)
        stores.fuel.setComplete(true, on: noon)
        stores.journal.set(JournalEntry(day: noon, tag: .alcohol))
        stores.journal.finish(noon)
        stores.endurance.save(Shoe(name: "Blue", use: .daily))
        var extras = stores.history.extras(id); extras.effort = 8
        stores.history.save(extras)
        await stores.sync.settle()
        try await Task.sleep(for: .milliseconds(100))
        func check(_ stores: AthleteStores, _ when: String) {
            #expect(stores.fuel.total(.water) == 250, "water \(when)")
            #expect(stores.fuel.weightTrend.latest == 80, "weight \(when)")
            #expect(stores.fuel.state.value?.first { Calendar.current.isDate($0.day, inSameDayAs: noon) }?.isComplete == true, "complete \(when)")
            #expect(stores.journal.entries(on: noon).count == 1, "journal \(when)")
            #expect(stores.journal.journaled.count == 1, "finished \(when)")
            #expect(stores.endurance.shoes.count == 1, "shoes \(when)")
            #expect(stores.history.extras(id).effort == 8, "effort \(when)")
        }
        check(stores, "at once")
        await stores.history.load(force: true); await stores.fuel.load(); await stores.journal.load(); await stores.records.refresh()
        check(stores, "after a refresh")
        let again = rig.stores()
        await again.refresh()
        check(again, "after a restart")
    }

    @Test func aNoteForAnExerciseIsNotLost() async throws {
        let rig = Rig(), exercise = UUID()
        await rig.backend.hide(["exercise_notes"])
        let stores = rig.stores()
        stores.sync.saveNote("Elbows in", for: exercise)
        stores.sync.saveNote("Elbows down", for: exercise)
        await stores.sync.settle()
        #expect(await stores.sync.note(for: exercise, server: []) == "Elbows down")
        #expect(stores.sync.waiting == 1)
        // The server still has an older one, and another exercise has none.
        #expect(await rig.stores().sync.note(for: exercise, server: [.init(exerciseId: exercise, userId: stores.account, noteText: "Old")]) == "Elbows down")
        #expect(await stores.sync.note(for: UUID(), server: []) == nil)
    }

    /// The live server has no calorie floor. The goal still has to load.
    @Test func aGoalLoadsWithoutTheNewestColumn() async throws {
        #expect(FuelStore.goals.older == FuelStore.goals.columns.replacingOccurrences(of: "daily_calorie_floor,", with: ""))
        let row = try RowCoder.read([FuelStore.GoalRow].self, Data(#"[{"daily_calorie_target":2400,"daily_protein_target_g":150}]"#.utf8))
        #expect(row.first?.dailyCalorieFloor == nil && row.first?.dailyCalorieTarget == 2_400)
    }
}
