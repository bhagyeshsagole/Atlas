#if DEBUG
import Foundation

/// Deterministic fixtures shared by Swift Testing and Xcode previews.
enum TestFactory {
    static let referenceDate = Date(timeIntervalSince1970: 1_767_268_800)

    static var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.firstWeekday = 2
        return calendar
    }

    static func date(year: Int, month: Int, day: Int, hour: Int = 12) -> Date {
        utcCalendar.date(from: DateComponents(
            year: year,
            month: month,
            day: day,
            hour: hour
        )) ?? referenceDate
    }
}

extension NutritionEstimateItem {
    static func fixture(
        name: String = "Chicken breast",
        quantity: String = "100 g",
        grams: Double = 100,
        calories: Int = 200,
        proteinG: Double = 30,
        carbsG: Double = 10,
        fatG: Double = 5,
        fiberG: Double = 2,
        sugarG: Double = 1,
        saturatedFatG: Double = 1.5,
        sodiumMg: Double = 300
    ) -> NutritionEstimateItem {
        NutritionEstimateItem(
            name: name,
            quantity: quantity,
            grams: grams,
            calories: calories,
            protein_g: proteinG,
            carbs_g: carbsG,
            fat_g: fatG,
            fiber_g: fiberG,
            sugar_g: sugarG,
            saturated_fat_g: saturatedFatG,
            sodium_mg: sodiumMg
        )
    }
}

extension FoodLog {
    static func fixture(
        id: UUID = UUID(),
        userID: UUID = UUID(),
        mealType: String = "breakfast",
        description: String = "Test meal",
        calories: Int? = 500,
        proteinG: Double? = 40,
        carbsG: Double? = 50,
        fatG: Double? = 15,
        fiberG: Double? = 8,
        sugarG: Double? = 5,
        sodiumMg: Double? = 400,
        saturatedFatG: Double? = 3,
        loggedAt: String = "2026-01-01T12:00:00Z",
        aiAnalysis: String? = nil
    ) -> FoodLog {
        FoodLog(
            id: id,
            user_id: userID,
            meal_type: mealType,
            description: description,
            calories: calories,
            protein_g: proteinG,
            carbs_g: carbsG,
            fat_g: fatG,
            fiber_g: fiberG,
            sugar_g: sugarG,
            sodium_mg: sodiumMg,
            saturated_fat_g: saturatedFatG,
            logged_at: loggedAt,
            ai_analysis: aiAnalysis
        )
    }

    static func fixtures(
        calories: [Int],
        proteinG: [Double],
        mealTypes: [String]
    ) -> [FoodLog] {
        zip(zip(calories, proteinG), mealTypes).map { element in
            .fixture(
                mealType: element.1,
                calories: element.0.0,
                proteinG: element.0.1
            )
        }
    }
}

extension NutritionGoals {
    static func fixture(
        calorieTarget: Int = 2_200,
        proteinTargetG: Int = 160,
        fiberTargetG: Int? = 30,
        calorieFloor: Int? = 2_000,
        isActive: Bool = true
    ) -> NutritionGoals {
        NutritionGoals(
            id: UUID(),
            user_id: UUID(),
            daily_calorie_target: calorieTarget,
            daily_protein_target_g: proteinTargetG,
            daily_fiber_target_g: fiberTargetG,
            daily_calorie_floor: calorieFloor,
            is_active: isActive
        )
    }
}

extension HealthMetrics {
    static func fixture(
        date: Date = TestFactory.referenceDate,
        restingHeartRate: Double? = 55,
        hrvMS: Double? = 60,
        sleepHours: Double? = 8,
        sleepQuality: SleepQuality? = .good,
        steps: Int? = 10_000,
        readinessScore: ReadinessScore = .optimal
    ) -> HealthMetrics {
        HealthMetrics(
            date: date,
            restingHeartRate: restingHeartRate,
            hrvMS: hrvMS,
            sleepHours: sleepHours,
            sleepQuality: sleepQuality,
            steps: steps,
            readinessScore: readinessScore
        )
    }
}

extension WorkoutRow {
    static func fixture(
        id: UUID = UUID(),
        userID: UUID = UUID(),
        workoutType: String = "lift",
        workoutSubtype: String? = nil,
        startedAt: String = "2026-01-01T12:00:00Z",
        endedAt: String? = "2026-01-01T13:00:00Z"
    ) -> WorkoutRow {
        WorkoutRow(
            id: id,
            user_id: userID,
            workout_type: workoutType,
            workout_subtype: workoutSubtype,
            started_at: startedAt,
            ended_at: endedAt
        )
    }
}

extension ProgressWorkout {
    static func fixture(
        id: UUID = UUID(),
        workoutType: String = "lift",
        workoutSubtype: String? = nil,
        title: String? = "Test workout",
        startedAt: Date = TestFactory.referenceDate,
        endedAt: Date? = nil,
        durationSeconds: Int? = 3_600,
        appleHealthID: String? = nil
    ) -> ProgressWorkout {
        ProgressWorkout(
            id: id,
            workoutType: workoutType,
            workoutSubtype: workoutSubtype,
            title: title,
            startedAt: startedAt,
            endedAt: endedAt,
            durationSeconds: durationSeconds,
            appleHealthId: appleHealthID
        )
    }
}

enum AtlasPreviewData {
    static let userID = UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!

    static let goals = NutritionGoals.fixture()

    static let meals: [FoodLog] = [
        .fixture(
            userID: userID,
            mealType: "breakfast",
            description: "Greek yogurt, berries, toasted almonds, and honey",
            calories: 480,
            proteinG: 35,
            carbsG: 54,
            fatG: 14,
            fiberG: 9,
            loggedAt: "2026-07-16T08:15:00Z"
        ),
        .fixture(
            userID: userID,
            mealType: "lunch",
            description: "Chicken shawarma rice bowl with hummus and a very long list of roasted vegetables",
            calories: 760,
            proteinG: 58,
            carbsG: 82,
            fatG: 24,
            fiberG: 12,
            loggedAt: "2026-07-16T13:05:00Z"
        ),
        .fixture(
            userID: userID,
            mealType: "snack",
            description: "Banana and whey shake",
            calories: 290,
            proteinG: 31,
            carbsG: 38,
            fatG: 3,
            fiberG: 4,
            loggedAt: "2026-07-16T17:20:00Z"
        )
    ]

    static let nutritionSummary = DailyNutritionSummary(
        totalCalories: 1_530,
        totalProteinG: 124,
        totalCarbsG: 174,
        totalFatG: 41,
        totalFiberG: 25,
        totalSugarG: 38,
        totalSodiumMg: 1_780,
        totalSaturatedFatG: 11,
        logs: meals
    )

    static let health = HealthMetrics.fixture(
        date: Date(),
        restingHeartRate: 54,
        hrvMS: 68,
        sleepHours: 7.8,
        steps: 8_742,
        readinessScore: .optimal
    )

    static let partialHealth = HealthMetrics.fixture(
        date: Date(),
        restingHeartRate: nil,
        hrvMS: 41,
        sleepHours: nil,
        sleepQuality: nil,
        steps: nil,
        readinessScore: .adequate
    )

    static let extendedHealth: ExtendedHealthMetrics = {
        let days = (0..<7).map { Date().addingTimeInterval(Double($0 - 6) * 86_400) }
        return ExtendedHealthMetrics(
            sleepTrend: zip(days, [6.4, 7.2, 7.8, 6.9, 8.1, 7.5, 7.8]).map { ($0, $1) },
            rhrTrend: zip(days, [59, 58, 56, 57, 55, 54, 54]).map { ($0, $1) },
            hrvTrend: zip(days, [48, 52, 57, 55, 63, 65, 68]).map { ($0, $1) },
            bodyMassKg: 76.4,
            bodyMassTrend: zip(days, [77.1, 76.9, 76.8, 76.7, 76.5, 76.5, 76.4]).map { ($0, $1) },
            vo2Max: 51.2,
            respiratoryRate: 14.1,
            respiratoryTrend: zip(days, [14.8, 14.6, 14.4, 14.5, 14.3, 14.2, 14.1]).map { ($0, $1) },
            activeCalsTrend: zip(days, [520, 680, 440, 790, 610, 850, 340]).map { ($0, $1) },
            stepsTrend: zip(days, [8_100, 10_400, 7_300, 12_100, 9_600, 14_200, 8_742]).map { ($0, $1) },
            recentWorkoutCount: 5,
            recentTotalActiveCals: 3_240
        )
    }()

    static let workouts: [WorkoutRow] = [
        .fixture(userID: userID, workoutType: "lift", workoutSubtype: "push", startedAt: "2026-07-14T06:30:00Z"),
        .fixture(userID: userID, workoutType: "run", workoutSubtype: "tempo", startedAt: "2026-07-15T06:15:00Z"),
        .fixture(userID: userID, workoutType: "lift", workoutSubtype: "legs", startedAt: "2026-07-16T17:30:00Z")
    ]

    static let nutritionStatuses: [Date: NutritionDayStatus] = {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let values: [NutritionDayStatus] = [.inProgress, .green, .yellow, .red, .green, .noData, .yellow]
        return Dictionary(uniqueKeysWithValues: values.enumerated().compactMap { offset, status in
            calendar.date(byAdding: .day, value: -offset, to: today).map { ($0, status) }
        })
    }()

    static let nutritionCalories: [Date: Int] = {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let values = [1_530, 2_180, 1_760, 2_690, 2_040, 0, 1_890]
        return Dictionary(uniqueKeysWithValues: values.enumerated().compactMap { offset, calories in
            calendar.date(byAdding: .day, value: -offset, to: today).map { ($0, calories) }
        })
    }()

    static let nutritionByDay: [Date: [FoodLog]] = {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        return Dictionary(uniqueKeysWithValues: (0..<8).compactMap { offset in
            calendar.date(byAdding: .day, value: -offset, to: today).map { day in
                (day, meals.map { meal in
                    .fixture(
                        userID: userID,
                        mealType: meal.meal_type,
                        description: meal.description,
                        calories: max(0, (meal.calories ?? 0) - offset * 12),
                        proteinG: meal.protein_g,
                        carbsG: meal.carbs_g,
                        fatG: meal.fat_g,
                        fiberG: meal.fiber_g,
                        loggedAt: ISO8601DateFormatter().string(from: day)
                    )
                })
            }
        })
    }()

    static let mediaSections: [MediaSection] = [
        MediaSection(name: "Workout Technique", items: [
            MediaItem(title: "Squat setup and bracing — complete guide", urlString: "https://youtube.com/watch?v=preview", platform: .youtube),
            MediaItem(title: "Long run playlist", urlString: "https://open.spotify.com/playlist/preview", platform: .spotify)
        ]),
        MediaSection(name: "Recovery Podcasts")
    ]

    static let templateGroup = TemplateGroup(
        id: UUID(), user_id: userID, name: "Strength & Conditioning — Long Name",
        created_at: "2026-01-01T00:00:00Z", updated_at: "2026-01-01T00:00:00Z"
    )

    static let templates: [WorkoutTemplate] = [
        WorkoutTemplate(id: UUID(), user_id: userID, name: "Upper Push", workout_type: "lift", workout_subtype: "push", created_at: "2026-01-01", updated_at: "2026-01-01"),
        WorkoutTemplate(id: UUID(), user_id: userID, name: "Long Aerobic Base Run", workout_type: "run", workout_subtype: "easy", created_at: "2026-01-01", updated_at: "2026-01-01")
    ]
}
#endif
