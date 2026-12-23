import Foundation
import Testing
@testable import Atlas

@Suite("F-351 to F-377 widget values by date")
struct SnapshotDayTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        return calendar
    }()

    private func at(_ month: Int, _ day: Int, _ hour: Int = 0) throws -> Date {
        try #require(calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour)))
    }

    /// Saved on Wednesday, December 23 at 20:00.
    private func saved() throws -> WidgetSnapshot {
        let today = try at(12, 23)
        let meals = NutritionDay(date: today, calories: 2_150, proteinG: 150, carbsG: 0, fatG: 0, fiberG: 0,
                                 calorieGoal: 2_200, proteinGoalG: 160, status: "inProgress", calorieFloor: 2_000)
        let training = DaySummary(date: today, workoutTypes: ["lift"], lastWorkoutType: "lift", nutritionStatus: "inProgress")
        return WidgetSnapshot(
            generatedAt: try at(12, 23, 20), weeklyStreak: 5, last7Days: [training], monthDays: [training], templates: [],
            nutritionToday: meals, nutrition7d: [meals], nutrition30d: [meals],
            health: HealthToday(date: today, sleepHours: 7), weeklyHealth: HealthWeekly(workoutCount: 3, activeMinutes: 120),
            recentWorkouts: [WidgetWorkoutInfo(id: UUID(), title: "Push", workoutType: "lift", startedAt: today)]
        )
    }

    @Test("The same day changes nothing")
    func sameDay() throws {
        let same = try saved().on(at(12, 23, 23), calendar: calendar)
        #expect(same.nutritionToday?.calories == 2_150 && same.health?.sleepHours == 7 && same.last7Days.count == 1)
    }

    @Test("Midnight starts a new day with the same goals and settles the day before")
    func midnight() throws {
        let thursday = try at(12, 24)
        let next = try saved().on(thursday, calendar: calendar)
        #expect(next.nutritionToday?.date == thursday)
        #expect(next.nutritionToday?.calories == 0 && next.nutritionToday?.calorieGoal == 2_200 && next.nutritionToday?.status == "noData")
        #expect(next.health == nil)
        #expect(next.weeklyStreak == 5 && next.weeklyHealth?.workoutCount == 3 && next.recentWorkouts?.count == 1)
        #expect(next.last7Days.count == 7 && next.monthDays.count == 24)
        let wednesday = try #require(next.last7Days.first { $0.date == (try? at(12, 23)) })
        #expect(wednesday.workoutTypes == ["lift"] && wednesday.nutritionStatus == "green")
        #expect(next.nutrition7d.first { $0.date == (try? at(12, 23)) }?.status == "green")
    }

    @Test("Monday starts a new week, and the month keeps its days")
    func monday() throws {
        let monday = try at(12, 28)
        let next = try saved().on(at(12, 28, 9), calendar: calendar)
        #expect(next.last7Days.map(\.date).first == monday && next.last7Days.allSatisfy(\.workoutTypes.isEmpty))
        #expect(next.weeklyStreak == 0 && next.weeklyHealth == nil && next.recentWorkouts?.isEmpty == true)
        #expect(next.monthDays.contains { $0.workoutTypes == ["lift"] })
    }

    @Test("On a Sunday the week began six days ago, also where calendars start on Sunday")
    func sunday() throws {
        var american = Calendar(identifier: .gregorian)
        american.locale = Locale(identifier: "en_US")
        american.timeZone = try #require(TimeZone(identifier: "America/Chicago"))
        #expect(american.firstWeekday == 1)
        let sunday = try #require(american.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 9)))
        let week = try #require(american.mondayWeek(of: sunday))
        #expect(week.start == american.date(from: DateComponents(year: 2026, month: 12, day: 14)))
        #expect(week.end == american.date(from: DateComponents(year: 2026, month: 12, day: 21)))
    }

    @Test("A new month keeps the week that crosses it")
    func month() throws {
        var snapshot = try saved()
        snapshot.generatedAt = try at(11, 30, 20)
        let monday = DaySummary(date: try at(11, 30), workoutTypes: ["run"], lastWorkoutType: "run", nutritionStatus: nil)
        snapshot.last7Days = [monday]
        snapshot.monthDays = [monday]
        let next = try snapshot.on(at(12, 1, 8), calendar: calendar)
        #expect(next.monthDays.count == 1 && next.monthDays.allSatisfy(\.workoutTypes.isEmpty))
        #expect(next.last7Days.first?.workoutTypes == ["run"])
    }

    @Test("Only the owner can read a snapshot")
    func owner() throws {
        let account = UUID(), now = Date()
        var snapshot = try saved()
        snapshot.nutritionToday?.date = now
        #expect(snapshot.accountID == nil)
        snapshot.accountID = account
        let data = try JSONEncoder().encode(snapshot)
        #expect(try JSONDecoder().decode(WidgetSnapshot.self, from: data).accountID == account)
    }

    @Test("Names in the friends widget", arguments: [
        ("@sam_lifts", "@sam_lifts"), ("Sam Lee", "Sam"), ("sam@example.org", "Friend"), ("@sam@example.org", "Friend"), ("  ", "Friend"), ("@", "Friend")
    ])
    @MainActor
    func names(_ raw: String, _ shown: String) { #expect(WidgetSnapshotBuilder.safeSocialName(raw) == shown) }
}
