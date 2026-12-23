import Foundation
import Testing
@testable import Atlas

@Suite("Siri and App Intents")
struct SiriIntentTests {
    @Test("The saved workout stands in for a failed read, never for an empty account")
    func lastWorkoutSource() async throws {
        let saved = LastWorkoutInfo(id: UUID(), title: "Run", workoutType: "run", endedAt: Date(), exercises: [])
        #expect(try await LastWorkoutIntent.lastWorkout(saved: saved) { nil } == nil)
        #expect(try await LastWorkoutIntent.lastWorkout(saved: saved) { throw URLError(.timedOut) }?.id == saved.id)
        await #expect(throws: URLError.self) { try await LastWorkoutIntent.lastWorkout(saved: nil) { throw URLError(.timedOut) } }
    }

    @Test("Last Workout prefers live data and produces a chainable entity")
    func lastWorkoutWithData() async throws {
        let id = UUID()
        let workout = LastWorkoutInfo(
            id: id,
            title: "Push Day",
            workoutType: "lift",
            endedAt: Date(),
            durationMin: 48,
            exercises: [
                ExerciseSummary(name: "Barbell Bench Press", sets: 3, topWeightLb: 145, topReps: 5)
            ]
        )

        let selected = try await LastWorkoutIntent.lastWorkout(saved: nil) { workout }
        let entity = selected.map(LastWorkoutIntent.entity)
        #expect(selected?.id == id)
        #expect(entity?.id == id)
        #expect(entity?.exerciseNames == ["Barbell Bench Press"])
    }

    @Test("Indexed exercise lines list every set, not just the top one")
    func exerciseDetailSummary() {
        // The whole point: a set-by-set question needs set-by-set indexed text.
        let full = WorkoutEntity.ExerciseDetail(
            name: "Bench Press",
            sets: [
                .init(weightLb: 135, reps: 10),
                .init(weightLb: 155, reps: 8),
                .init(weightLb: 175, reps: 5)
            ]
        )
        #expect(full.indexedSummary == "Bench Press — 3 sets: 135 lb × 10, 155 lb × 8, 175 lb × 5")
        #expect(full.topWeightLb == 175)

        // Bodyweight: no load to report, reps still indexed.
        let bodyweight = WorkoutEntity.ExerciseDetail(
            name: "Pull Up", sets: [.init(reps: 12), .init(reps: 10)]
        )
        #expect(bodyweight.indexedSummary == "Pull Up — 2 sets: × 12, × 10")
        #expect(bodyweight.topWeightLb == nil)

        // Fractional plates shouldn't render as "62.5000 lb"; RPE rides along when logged.
        let fractional = WorkoutEntity.ExerciseDetail(
            name: "Cable Curl", sets: [.init(weightLb: 62.5, reps: 8, rpe: 8)]
        )
        #expect(fractional.indexedSummary == "Cable Curl — 1 set: 62.5 lb × 8 @ RPE 8")

        // An exercise with nothing logged degrades to its bare name.
        let empty = WorkoutEntity.ExerciseDetail(name: "Shrugs", sets: [])
        #expect(empty.indexedSummary == "Shrugs")
    }

    @Test("Hardest send ranks by the grade system's own scale and ignores projects")
    func climbGradeRanking() {
        let vScale = ClimbingGradeSystem.vScale.rawValue
        // Lexicographic compare would call V9 harder than V10. It isn't.
        let climbs: [WorkoutEntity.ClimbDetail] = [
            .init(grade: "V9", gradeSystem: vScale, attempts: 3, result: "send"),
            .init(grade: "V10", gradeSystem: vScale, attempts: 2, result: "send"),
            .init(grade: "V12", gradeSystem: vScale, attempts: 9, result: "project")
        ]
        let entity = WorkoutEntity(
            id: UUID(), title: "Bouldering", workoutType: "Climbing", date: Date(),
            durationSeconds: 3_600, exercises: [], totalSets: 0, totalVolumeLb: 0,
            climbs: climbs
        )
        // V12 was projected, not sent — it must not count as the hardest send.
        #expect(entity.hardestSendGrade == "V10")
        #expect(entity.searchDescription.contains("3 climbs, 2 sends, hardest send V10"))
        #expect(entity.searchDescription.contains("V9 send (3 attempts)"))
        // A bare "V3"-style search needs the grade reachable as a keyword.
        #expect(entity.keywords.contains("V10"))
        #expect(entity.keywords.contains("climbing"))
    }

    @Test("Font grades rank by scale position, not string order")
    func fontGradeRanking() throws {
        // Atlas logs four systems, not just V-scale. "7A" sorts before "6C" as a string,
        // but is the harder climb.
        let font = ClimbingGradeSystem.font.rawValue
        let easier = WorkoutEntity.ClimbDetail(grade: "6C", gradeSystem: font, attempts: 1, result: "send")
        let harder = WorkoutEntity.ClimbDetail(grade: "7A", gradeSystem: font, attempts: 4, result: "send")
        let ranks = (try #require(harder.rank), try #require(easier.rank))
        #expect(ranks.0 > ranks.1)

        let entity = WorkoutEntity(
            id: UUID(), title: "Bouldering", workoutType: "Climbing", date: Date(),
            durationSeconds: 3_600, exercises: [], totalSets: 0, totalVolumeLb: 0,
            climbs: [easier, harder]
        )
        #expect(entity.hardestSendGrade == "7A")
    }

    @Test("A flash counts as a send and reads with singular attempt")
    func climbFlash() {
        let flash = WorkoutEntity.ClimbDetail(
            grade: "V4", gradeSystem: ClimbingGradeSystem.vScale.rawValue, attempts: 1, result: "flash"
        )
        #expect(flash.isSend)
        #expect(flash.text == "V4 flash (1 attempt)")
    }

    @Test("Climbing grade entity resolves spoken grades across systems")
    func climbGradeResolution() async throws {
        let query = ClimbGradeEntityQuery()
        // Siri hands back loose casing/spacing; "v3" must reach V-scale V3.
        let matches = try await query.entities(matching: "v3")
        #expect(matches.first?.grade == "V3")
        #expect(matches.first?.system == .vScale)

        // Grades are only unique within a system, so IDs must be namespaced.
        #expect(ClimbGradeEntity(grade: "V3", system: .vScale).id == "v_scale:V3")
        #expect(ClimbGradeEntity.all.contains { $0.grade == "7A" && $0.system == .font })
    }

    @Test("Run detail indexes distance, pace, heart rate, and elevation")
    func runSummary() {
        let entity = WorkoutEntity(
            id: UUID(), title: "Morning Run", workoutType: "Run", date: Date(),
            durationSeconds: 32 * 60, exercises: [], totalSets: 0, totalVolumeLb: 0,
            run: .init(
                distanceKm: 5.2, avgPaceSecPerKm: 370, avgHeartRate: 152, elevationGainM: 45
            )
        )
        #expect(entity.runSummary?.contains("5.20 km") == true)
        #expect(entity.runSummary?.contains("at 6:10 per km") == true)
        #expect(entity.runSummary?.contains("average heart rate 152") == true)
        #expect(entity.runSummary?.contains("45 m elevation gain") == true)
        #expect(entity.searchDescription.contains("5.20 km"))
        #expect(entity.keywords.contains("running"))
    }

    @Test("A climbing session no longer indexes as an empty workout")
    func climbingSessionIsNotEmpty() {
        // Regression: climbs/runs live outside workout_sets, so before S8 these entities
        // indexed with "No exercises recorded" and were unsearchable.
        let entity = WorkoutEntity(
            id: UUID(), title: "Bouldering", workoutType: "Climbing", date: Date(),
            durationSeconds: 3_600, exercises: [], totalSets: 0, totalVolumeLb: 0,
            climbs: [
                .init(
                    grade: "V3",
                    gradeSystem: ClimbingGradeSystem.vScale.rawValue,
                    attempts: 2,
                    result: "send"
                )
            ]
        )
        #expect(!entity.searchDescription.contains("No exercises recorded"))
        #expect(entity.searchDescription.contains("V3 send (2 attempts)"))
    }

    @Test("Climbing summary reports hardest send, never a project")
    func climbingHardestDialog() {
        let vScale = ClimbingGradeSystem.vScale.rawValue
        let day = Date(timeIntervalSince1970: 1_780_000_000)
        let climbs = [
            ClimbRecord(
                detail: .init(grade: "V5", gradeSystem: vScale, attempts: 3, result: "send"),
                loggedAt: day
            ),
            ClimbRecord(
                detail: .init(grade: "V8", gradeSystem: vScale, attempts: 11, result: "project"),
                loggedAt: day
            )
        ]
        let dialog = ClimbingSummaryIntent.hardestDialog(climbs: climbs, when: "this month")
        #expect(dialog.contains("hardest send this month was V5"))
        #expect(dialog.contains("You sent 1 of 2 climbs"))
        #expect(!dialog.contains("V8"))
    }

    @Test("Climbing summary admits when nothing was sent")
    func climbingAllProjects() {
        let vScale = ClimbingGradeSystem.vScale.rawValue
        let climbs = [
            ClimbRecord(
                detail: .init(grade: "V7", gradeSystem: vScale, attempts: 6, result: "project"),
                loggedAt: Date()
            )
        ]
        let dialog = ClimbingSummaryIntent.hardestDialog(climbs: climbs, when: "this week")
        // Must not claim a send that never happened.
        #expect(dialog.contains("haven't sent one yet"))
        #expect(dialog.contains("The hardest you tried was V7"))
    }

    @Test("Climbing grade count separates sends from attempts and matches on system")
    func climbingGradeCountDialog() {
        let vScale = ClimbingGradeSystem.vScale.rawValue
        let climbs = [
            ClimbRecord(detail: .init(grade: "V3", gradeSystem: vScale, attempts: 1, result: "flash"), loggedAt: Date()),
            ClimbRecord(detail: .init(grade: "V3", gradeSystem: vScale, attempts: 3, result: "send"), loggedAt: Date()),
            ClimbRecord(detail: .init(grade: "V3", gradeSystem: vScale, attempts: 5, result: "project"), loggedAt: Date()),
            // Same numeral, different system — must not be counted as a V3.
            ClimbRecord(
                detail: .init(grade: "3", gradeSystem: ClimbingGradeSystem.font.rawValue, attempts: 2, result: "send"),
                loggedAt: Date()
            )
        ]
        let dialog = ClimbingSummaryIntent.gradeDialog(
            grade: ClimbGradeEntity(grade: "V3", system: .vScale),
            climbs: climbs,
            when: "this month"
        )
        #expect(dialog.contains("You've sent 2 V3s this month"))
        #expect(dialog.contains("from 9 attempts"))   // 1 + 3 + 5, excluding the Font climb
        #expect(dialog.contains("1 flashed"))
    }

    @Test("Workout search description includes every set, not just names")
    func workoutSearchDescriptionHasSetsAndReps() {
        let entity = WorkoutEntity(
            id: UUID(),
            title: "Upper C",
            workoutType: "Strength Training",
            date: Date(),
            durationSeconds: 92 * 60,
            exercises: [
                .init(name: "Incline DB Press", sets: [
                    .init(weightLb: 50, reps: 12),
                    .init(weightLb: 60, reps: 10)
                ]),
                .init(name: "Shrugs", sets: [.init(weightLb: 90, reps: 15)])
            ],
            totalSets: 3,
            totalVolumeLb: 22_320
        )

        // The regression this guards: the description used to list bare exercise names.
        #expect(entity.searchDescription.contains("Incline DB Press — 2 sets: 50 lb × 12, 60 lb × 10"))
        #expect(entity.searchDescription.contains("Shrugs — 1 set: 90 lb × 15"))
        #expect(entity.searchDescription.contains("22,320 pounds total volume"))
        #expect(entity.exerciseSummaries.count == 2)
        #expect(entity.exerciseNames == ["Incline DB Press", "Shrugs"])
    }

    @Test("Extreme macros require confirmation")
    func logMacrosSanityConfirmation() {
        #expect(MacroEntry(calories: 100_000, proteinG: 90).isUnusual && MacroEntry(calories: 2_000, proteinG: 900).isUnusual)
        #expect(MacroEntry(calories: 500, proteinG: 30, carbsG: 4_500).isUnusual)
        #expect(!MacroEntry(calories: 2_000, proteinG: 160, carbsG: 250, fatG: 70, fiberG: 30).isUnusual)
        #expect(!MacroEntry(calories: -1, proteinG: 0).isPossible && !MacroEntry(calories: 0, proteinG: 0, fatG: -2).isPossible)
        #expect(!MacroEntry(calories: 0, proteinG: .infinity).isPossible)
        #expect(LogMacrosIntent.unusualDialog(MacroEntry(calories: 500, proteinG: 30, carbsG: 4_500)).contains("4,500 grams carbs"))
    }

    @Test("Remaining macro math phrases left and over independently")
    func remainingMacrosMath() {
        let nutrition = NutritionDay(
            date: Date(),
            calories: 2_400,
            proteinG: 122,
            carbsG: 0,
            fatG: 0,
            fiberG: 21,
            calorieGoal: 2_200,
            proteinGoalG: 160,
            fiberGoalG: 30,
            status: "inProgress"
        )
        let text = NutritionTodayIntent.remainingDescription(for: nutrition)
        #expect(text.contains("200 kcal over"))
        #expect(text.contains("38 grams protein left"))
        #expect(text.contains("9 grams fiber left"))
    }

    @Test("A hold color doesn't change the grade, and each grade system has its own hardest climb")
    func mixedClimbs() {
        let day = Date(timeIntervalSince1970: 1_780_000_000)
        func climb(_ grade: String, _ system: ClimbingGradeSystem, _ result: String = "send") -> ClimbRecord {
            ClimbRecord(detail: .init(grade: grade, gradeSystem: system.rawValue, attempts: 1, result: result), loggedAt: day)
        }
        let climbs = [climb("V10 · Blue", .vScale), climb("V9", .vScale), climb("5.8", .yds), climb("Pink", .color)]
        let dialog = ClimbingSummaryIntent.hardestDialog(climbs: climbs, when: "this month")
        #expect(dialog.contains("hardest sends this month were V10 on") && dialog.contains("5.8 on") && !dialog.contains("Pink"))
        #expect(ClimbingSummaryIntent.hardestDialog(climbs: [climb("Pink", .color)], when: "this week") == "You sent 1 of 1 climb this week.")
        let count = ClimbingSummaryIntent.gradeDialog(grade: ClimbGradeEntity(grade: "V10", system: .vScale), climbs: climbs, when: "this month")
        #expect(count.contains("You've sent 1 V10 this month"))
        let grades = ClimbingGradeSystem.allCases.flatMap(\.grades)
        #expect(grades.allSatisfy { !$0.contains(" ") && ClimbingGradeSystem.baseGrade($0 + " · Blue") == $0 && ClimbingGradeSystem.baseGrade($0) == $0 })
        #expect(ClimbingGradeSystem.baseGrade("").isEmpty)
    }

    @Test("Weeks start on Monday, and a month or day still ahead means the last one")
    func dates() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Chicago"))
        calendar.firstWeekday = 1
        func day(_ year: Int, _ month: Int, _ day: Int) throws -> Date {
            try #require(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)))
        }
        let sunday = try day(2026, 12, 20)
        let week = try #require(TimeframeEnum.thisWeek.dateInterval(now: sunday, calendar: calendar))
        let monday = try day(2026, 12, 14), nextMonday = try day(2026, 12, 21), midJuly = try day(2026, 7, 15)
        #expect(week.contains(monday) && !week.contains(nextMonday))
        let last = try day(2026, 7, 7), ahead = try day(2027, 7, 7)
        #expect(PastDate.day(ahead, now: sunday, calendar: calendar) == last)
        #expect(PastDate.day(last, now: sunday, calendar: calendar) == last)
        let july = try #require(TimeframeEnum.specificMonth.dateInterval(month: try day(2027, 7, 1), now: sunday, calendar: calendar))
        #expect(july.contains(midJuly))
        let december = try #require(TimeframeEnum.specificMonth.dateInterval(month: try day(2026, 12, 31), now: sunday, calendar: calendar))
        #expect(december.contains(sunday))
    }

    @Test("Both decimal separators work where the keypad shows a comma")
    func decimals() {
        let german = Locale(identifier: "de_DE"), american = Locale(identifier: "en_US")
        #expect(TypedNumber.value("62,5", locale: german) == 62.5 && TypedNumber.value(" 62.5 ", locale: german) == 62.5)
        #expect(TypedNumber.value("62.5", locale: american) == 62.5 && TypedNumber.value("1,250", locale: american) == nil)
        #expect(TypedNumber.value("", locale: german) == nil && TypedNumber.value("inf", locale: american) == nil)
    }
}
