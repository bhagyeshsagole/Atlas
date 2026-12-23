import Foundation

/// The app writes one file and the widgets can show it for days. These changes keep a saved value from
/// passing for a value of today, of this week or of this month.
extension WidgetSnapshot {
    func on(_ now: Date, calendar: Calendar = .current) -> WidgetSnapshot {
        guard !calendar.isDate(generatedAt, inSameDayAs: now), generatedAt < now else { return self }
        guard let week = calendar.mondayWeek(of: now),
              let month = calendar.dateInterval(of: .month, for: now) else { return self }
        let today = calendar.startOfDay(for: now)
        func dates(_ start: Date, _ count: Int) -> [Date] {
            (0..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
        }
        let weekDates = dates(week.start, 7)
        let monthDates = dates(month.start, calendar.component(.day, from: now))

        // A new day starts at zero with the same goals. Every meal logged in the app writes this file again.
        let meals = nutrition7d + nutrition30d + [nutritionToday].compactMap { $0 }
        let goals = nutritionToday ?? nutrition7d.last
        func meal(_ date: Date) -> NutritionDay? {
            if let saved = meals.first(where: { calendar.isDate($0.date, inSameDayAs: date) }) {
                return date < today ? saved.finished : saved
            }
            return goals.map {
                NutritionDay(date: date, calories: 0, proteinG: 0, carbsG: 0, fatG: 0, fiberG: 0, calorieGoal: $0.calorieGoal,
                             proteinGoalG: $0.proteinGoalG, fiberGoalG: $0.fiberGoalG, status: "noData", calorieFloor: $0.calorieFloor)
            }
        }
        let training = last7Days + monthDays
        func summary(_ date: Date) -> DaySummary {
            var day = training.first { calendar.isDate($0.date, inSameDayAs: date) }
                ?? DaySummary(date: date, workoutTypes: [], lastWorkoutType: nil, nutritionStatus: nil)
            day.nutritionStatus = meal(date)?.status ?? "noData"
            return day
        }

        var next = self
        next.last7Days = weekDates.map(summary)
        next.monthDays = monthDates.map(summary)
        next.nutrition7d = weekDates.compactMap(meal)
        next.nutrition30d = monthDates.compactMap(meal)
        next.nutritionToday = meal(today)
        next.health = nil
        if !week.contains(generatedAt) {
            next.weeklyStreak = 0
            next.weeklyHealth = nil
            next.recentWorkouts = []
        }
        return next
    }
}

extension NutritionDay {
    /// "In progress" is only true on the day itself. Afterwards the totals decide, by the same rule as in the app.
    var finished: NutritionDay {
        guard status == "inProgress" else { return self }
        var day = self
        day.status = Self.result(calories: calories, protein: proteinG, goal: calorieGoal, floor: calorieFloor, proteinGoal: proteinGoalG)
        return day
    }

    static func result(calories: Int, protein: Double, goal: Int, floor: Int?, proteinGoal: Int) -> String {
        let caloriesMet = calories >= floor ?? max(0, goal - 200) && calories <= goal + 150
        let proteinMet = protein >= Double(proteinGoal) * 0.85
        return caloriesMet && proteinMet ? "green" : caloriesMet || proteinMet ? "yellow" : "red"
    }
}

extension Calendar {
    /// Weeks start on Monday everywhere in Atlas, whatever the region setting says.
    func mondayWeek(of date: Date) -> DateInterval? {
        var calendar = self
        calendar.firstWeekday = 2
        return calendar.dateInterval(of: .weekOfYear, for: date)
    }
}
