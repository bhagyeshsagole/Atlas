import OSLog
import Foundation
import Supabase

@MainActor
final class WidgetSnapshotBuilder {
    static let shared = WidgetSnapshotBuilder()

    private let supabase: SupabaseClient
    private let calendar = Calendar.current
    private var isRefreshing = false
    /// The account of the latest request that arrived during a refresh.
    private var next: UUID?

    init(supabase: SupabaseClient = SupabaseService.shared.client) { self.supabase = supabase }

    func refresh(userId: UUID) async {
        if isRefreshing {
            next = userId
            return
        }

        isRefreshing = true
        defer { isRefreshing = false }

        var account: UUID? = userId
        while let current = account {
            next = nil
            await buildAndSave(userId: current)
            account = next
        }
    }

    private func buildAndSave(userId: UUID) async {
        let progress = ProgressViewModel()
        let nutrition = NutritionService.shared
        let templates = ExerciseService.shared
        let profile = ProfileService.shared

        async let progressLoad: () = progress.load(userId: userId)
        async let feedLoad: () = WorkoutFeedService.shared.loadFeedIfNeeded(userId: userId)
        async let nutritionLoad: () = nutrition.loadToday(userId: userId)
        async let templateLoad: () = templates.loadTemplates(userId: userId)
        async let profileLoad: () = profile.load(userId: userId)
        async let healthLoad: HealthMetrics = HealthKitService.shared.fetchTodayMetrics()
        async let sleepTrendLoad = HealthKitService.shared.fetchSleepTrend(days: 7)
        async let hrvTrendLoad = HealthKitService.shared.fetchHRVTrend(days: 7)
        async let rhrTrendLoad = HealthKitService.shared.fetchRHRTrend(days: 7)
        async let socialActivityLoad = loadSocialActivities()
        async let lastMealLoad = loadLastMeal(userId: userId)
        async let lastWorkoutLoad = loadLastWorkout(userId: userId)
        _ = await (progressLoad, feedLoad, nutritionLoad, templateLoad, profileLoad)
        let healthMetrics = await healthLoad
        let sleepTrend = await sleepTrendLoad
        let hrvTrend = await hrvTrendLoad
        let rhrTrend = await rhrTrendLoad
        let socialActivities = await socialActivityLoad
        let lastMeal = await lastMealLoad

        let today = calendar.startOfDay(for: Date())
        let weekStart = mondayStart(of: today)
        let weekEnd = calendar.date(byAdding: .day, value: 6, to: weekStart) ?? today
        let weekEndExclusive = calendar.date(byAdding: .day, value: 7, to: weekStart) ?? today
        let weekDates = dates(from: weekStart, through: weekEnd)
        let monthStart = calendar.date(
            from: calendar.dateComponents([.year, .month], from: today)
        ) ?? today
        let monthDates = dates(from: monthStart, through: today)
        let nutritionRangeStart = min(monthStart, weekStart)
        // A failed load must not replace good values with zeros. The widgets keep the last file until the next refresh.
        let nutritionLogs: [Date: [FoodLog]], lastWorkout: LastWorkoutInfo?
        do {
            lastWorkout = try await lastWorkoutLoad
            nutritionLogs = try await nutrition.logsByDay(from: nutritionRangeStart, to: today, userId: userId)
        } catch {
            AppLogger.widget.error("[Widgets] Kept the last snapshot because a load failed: \(error)")
            return
        }
        guard !progress.loadFailed else { return }

        let last7Days = daySummaries(
            dates: weekDates,
            workouts: progress.workouts,
            nutritionLogs: nutritionLogs,
            goals: nutrition.goals
        )
        let monthDays = daySummaries(
            dates: monthDates,
            workouts: progress.workouts,
            nutritionLogs: nutritionLogs,
            goals: nutrition.goals
        )

        let recentTemplates = templates.templates.sorted { $0.updated_at > $1.updated_at }
        let allTemplateInfo = templates.templates.map {
            TemplateInfo(id: $0.id, name: $0.name, workoutType: $0.workout_type, exerciseCount: templates.templateCounts[$0.id] ?? 0)
        }
        let templateInfoByID = Dictionary(uniqueKeysWithValues: allTemplateInfo.map { ($0.id, $0) })
        let templateInfo = recentTemplates.prefix(6).compactMap { templateInfoByID[$0.id] }
        let templateGroups = templates.templateGroups.map { group in
            WidgetTemplateGroupInfo(
                id: group.id,
                name: group.name,
                templates: templates.templates(in: group).compactMap { templateInfoByID[$0.id] }
            )
        }
        let nutritionMonth = monthDates.map {
            nutritionDay(date: $0, logs: nutritionLogs[$0] ?? [], goals: nutrition.goals)
        }
        let nutrition7 = weekDates.map {
            nutritionDay(date: $0, logs: nutritionLogs[$0] ?? [], goals: nutrition.goals)
        }

        let snapshot = WidgetSnapshot(
            generatedAt: Date(),
            weeklyStreak: progress.consecutiveWorkoutWeekStreak(),
            lastWorkout: lastWorkout,
            last7Days: last7Days,
            monthDays: monthDays,
            templates: templateInfo,
            templateGroups: templateGroups,
            nutritionToday: nutritionDay(
                date: today,
                logs: nutritionLogs[today] ?? [],
                goals: nutrition.goals
            ),
            nutrition7d: nutrition7,
            nutrition30d: nutritionMonth,
            profile: profile.profile.map {
                ProfileInfo(displayName: $0.display_name, initials: Self.initials(from: $0.display_name))
            },
            health: HealthToday(
                date: healthMetrics.date,
                sleepHours: healthMetrics.sleepHours,
                hrvMs: healthMetrics.hrvMS,
                rhrBpm: healthMetrics.restingHeartRate
            ),
            weeklyHealth: weeklyHealth(
                sleepTrend: sleepTrend.filter { $0.date >= weekStart && $0.date < weekEndExclusive },
                hrvTrend: hrvTrend.filter { $0.date >= weekStart && $0.date < weekEndExclusive },
                rhrTrend: rhrTrend.filter { $0.date >= weekStart && $0.date < weekEndExclusive },
                nutrition: nutrition7,
                workouts: progress.workouts.filter { $0.startedAt >= weekStart && $0.startedAt < weekEndExclusive }
            ),
            recentWorkouts: progress.workouts
                .filter { $0.startedAt >= weekStart && $0.startedAt < weekEndExclusive }
                .sorted { $0.startedAt > $1.startedAt }
                .prefix(7)
                .map {
                    WidgetWorkoutInfo(
                        id: $0.id, title: $0.displayTitle, workoutType: $0.workoutType,
                        startedAt: $0.startedAt,
                        durationMin: $0.durationSeconds.map { max(0, $0 / 60) }
                    )
                },
            socialActivities: socialActivities,
            lastMeal: lastMeal,
            mediaItems: MediaLibraryService.shared.sections
                .flatMap(\.items)
                .prefix(24)
                .map {
                    WidgetMediaInfo(
                        id: $0.id,
                        title: $0.title,
                        urlString: $0.urlString,
                        platform: $0.platform.rawValue
                    )
                },
            accountID: userId,
            athlete: AthleteSession.shared.stores.flatMap { $0.account == userId ? $0.glance(inSession: WorkoutSessionManager.shared.isSessionActive || ClimbingSessionManager.shared.isSessionActive) : nil } ?? WidgetSnapshotStore.load(for: userId)?.athlete
        )

        // The account can change while this loads.
        guard supabase.isSignedIn(as: userId) else { return }
        do {
            try WidgetSnapshotStore.save(snapshot)
            WidgetSnapshotStore.reloadWidgets()
        } catch {
            AppLogger.widget.error("[Widgets] Snapshot save failed: \(error)")
        }
    }

    private func weeklyHealth(
        sleepTrend: [(date: Date, value: Double)],
        hrvTrend: [(date: Date, value: Double)],
        rhrTrend: [(date: Date, value: Double)],
        nutrition: [NutritionDay],
        workouts: [ProgressWorkout]
    ) -> HealthWeekly {
        let loggedNutrition = nutrition.filter { $0.calories > 0 }
        return HealthWeekly(
            averageSleepHours: sleepTrend.isEmpty ? nil : sleepTrend.map(\.value).reduce(0, +) / Double(sleepTrend.count),
            averageHRVMs: average(hrvTrend.map(\.value)),
            averageRHRBpm: average(rhrTrend.map(\.value)),
            averageCalories: loggedNutrition.isEmpty ? nil : loggedNutrition.map(\.calories).reduce(0, +) / loggedNutrition.count,
            averageProteinG: loggedNutrition.isEmpty ? nil : loggedNutrition.map(\.proteinG).reduce(0, +) / Double(loggedNutrition.count),
            workoutCount: workouts.count,
            activeMinutes: workouts.compactMap(\.durationSeconds).reduce(0, +) / 60
        )
    }

    private func average(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    private func dates(from start: Date, through end: Date) -> [Date] {
        var result: [Date] = []
        var cursor = calendar.startOfDay(for: start)
        let final = calendar.startOfDay(for: end)
        while cursor <= final {
            result.append(cursor)
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }
        return result
    }

    private func mondayStart(of date: Date) -> Date {
        var isoCalendar = Calendar(identifier: .iso8601)
        isoCalendar.timeZone = calendar.timeZone
        return isoCalendar.dateInterval(of: .weekOfYear, for: date)?.start
            ?? calendar.startOfDay(for: date)
    }

    private func daySummaries(
        dates: [Date],
        workouts: [ProgressWorkout],
        nutritionLogs: [Date: [FoodLog]],
        goals: NutritionGoals?
    ) -> [DaySummary] {
        dates.map { date in
            let dayWorkouts = workouts
                .filter { calendar.isDate($0.startedAt, inSameDayAs: date) }
                .sorted { $0.startedAt < $1.startedAt }
            return DaySummary(
                date: date,
                workoutTypes: dayWorkouts.map(\.workoutType),
                lastWorkoutType: dayWorkouts.last?.workoutType,
                nutritionStatus: nutritionStatus(
                    date: date,
                    logs: nutritionLogs[date] ?? [],
                    goals: goals
                )
            )
        }
    }

    private func nutritionDay(date: Date, logs: [FoodLog], goals: NutritionGoals?) -> NutritionDay {
        NutritionDay(
            date: date,
            calories: logs.compactMap(\.calories).reduce(0, +),
            proteinG: logs.compactMap(\.protein_g).reduce(0, +),
            carbsG: logs.compactMap(\.carbs_g).reduce(0, +),
            fatG: logs.compactMap(\.fat_g).reduce(0, +),
            fiberG: logs.compactMap(\.fiber_g).reduce(0, +),
            calorieGoal: goals?.daily_calorie_target ?? 2_200,
            proteinGoalG: goals?.daily_protein_target_g ?? 160,
            fiberGoalG: goals?.daily_fiber_target_g,
            status: nutritionStatus(date: date, logs: logs, goals: goals),
            calorieFloor: goals?.calorieFloor
        )
    }

    private func nutritionStatus(date: Date, logs: [FoodLog], goals: NutritionGoals?) -> String {
        guard !logs.isEmpty else { return "noData" }
        if calendar.isDateInToday(date) { return "inProgress" }

        return NutritionDay.result(
            calories: logs.compactMap(\.calories).reduce(0, +), protein: logs.compactMap(\.protein_g).reduce(0, +),
            goal: goals?.daily_calorie_target ?? 2_200, floor: goals?.calorieFloor, proteinGoal: goals?.daily_protein_target_g ?? 160
        )
    }

    /// Nil when the account has no workout. Throws when the answer is unknown.
    func loadLastWorkout(userId: UUID) async throws -> LastWorkoutInfo? {
        struct WorkoutRow: Decodable {
            let id: UUID
            let workout_type: String
            let workout_subtype: String?
            let title: String?
            let started_at: String
            let ended_at: String?
            let duration_seconds: Int?
            let workout_sets: [SetRow]
        }

        struct SetRow: Decodable {
            struct Name: Decodable { let name: String }
            let exercise_id: UUID
            let weight_lb: Double?
            let weight_kg: Double?
            let reps: Int?
            let is_warmup: Bool?
            let exercises: Name?
        }

        let workouts: [WorkoutRow] = try await supabase
            .from("workouts")
            .select("""
            id, workout_type, workout_subtype, title, started_at, ended_at, duration_seconds, \
            workout_sets(exercise_id, weight_lb, weight_kg, reps, is_warmup, exercises(name))
            """)
            .eq("user_id", value: userId.atlasId)
            .order("started_at", ascending: false)
            .limit(1)
            .execute()
            .value
        guard let workout = workouts.first, let startedAt = Timestamp.date(workout.started_at) else { return nil }

        let grouped = Dictionary(grouping: workout.workout_sets.filter { $0.is_warmup != true }, by: \.exercise_id)
        let summaries = grouped.values.map { rows in
            let topRow = rows.max { Self.weightLb($0.weight_lb, $0.weight_kg) < Self.weightLb($1.weight_lb, $1.weight_kg) }
            return ExerciseSummary(
                name: rows.first?.exercises?.name ?? "Exercise",
                sets: rows.count,
                topWeightLb: topRow.flatMap { Self.optionalWeightLb($0.weight_lb, $0.weight_kg) },
                topReps: topRow?.reps ?? rows.compactMap(\.reps).max()
            )
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

        return LastWorkoutInfo(
            id: workout.id,
            title: workout.title ?? WorkoutFeedService.defaultTitle(type: workout.workout_type, subtype: workout.workout_subtype),
            workoutType: workout.workout_type,
            endedAt: workout.ended_at.flatMap(Timestamp.date) ?? startedAt,
            durationMin: workout.duration_seconds.map { max(0, $0 / 60) },
            exercises: summaries
        )
    }

    private func loadLastMeal(userId: UUID) async -> WidgetMealInfo? {
        do {
            let meals: [FoodLog] = try await supabase
                .from("food_logs")
                .select()
                .eq("user_id", value: userId.atlasId)
                .order("logged_at", ascending: false)
                .limit(1)
                .execute()
                .value
            guard let meal = meals.first, let loggedAt = meal.loggedAtDate else { return nil }
            return WidgetMealInfo(
                id: meal.id,
                mealType: meal.mealTypeLabel,
                title: meal.description,
                loggedAt: loggedAt,
                calories: meal.calories,
                proteinG: meal.protein_g
            )
        } catch {
            AppLogger.widget.error("[Widgets] Last meal snapshot query failed: \(error)")
            return nil
        }
    }

    private func loadSocialActivities() async -> [SocialActivityInfo] {
        struct Params: Encodable { let limit_count: Int }
        struct Row: Decodable {
            let activity_kind: String
            let friend_id: UUID
            let item_id: UUID?
            let friend_name: String
            let title: String
            let detail: String
            let occurred_at: String
        }

        do {
            let rows: [Row] = try await supabase
                .rpc("friend_social_widget_feed", params: Params(limit_count: 12))
                .execute()
                .value
            return rows.compactMap { row in
                guard let occurredAt = Self.parseISO(row.occurred_at) else { return nil }
                let friendName = Self.safeSocialName(row.friend_name)
                let itemKey = row.item_id?.uuidString.lowercased()
                    ?? "\(row.friend_id.uuidString.lowercased())-\(row.occurred_at)"
                return SocialActivityInfo(
                    id: "\(row.activity_kind)-\(itemKey)",
                    kind: row.activity_kind,
                    friendId: row.friend_id,
                    itemId: row.item_id,
                    friendName: friendName,
                    title: row.title,
                    detail: row.detail,
                    occurredAt: occurredAt
                )
            }
        } catch {
            AppLogger.widget.error("[Widgets] Social activity snapshot query failed: \(error)")
            return []
        }
    }

    private static func optionalWeightLb(_ pounds: Double?, _ kilograms: Double?) -> Double? {
        if let pounds { return pounds }
        return kilograms.map(WeightConversion.lb(fromKg:))
    }

    private static func weightLb(_ pounds: Double?, _ kilograms: Double?) -> Double {
        optionalWeightLb(pounds, kilograms) ?? 0
    }

    private static func parseISO(_ string: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: string) { return date }
        return ISO8601DateFormatter().date(from: string)
    }

    private static func initials(from name: String) -> String {
        let parts = name.split(whereSeparator: \.isWhitespace)
        let letters = parts.prefix(2).compactMap(\.first)
        let value = String(letters).uppercased()
        return value.isEmpty ? "A" : value
    }

    /// A friend is shown as `@username` or by first name. Any other text with an @ is an email address.
    static func safeSocialName(_ rawName: String) -> String {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.hasPrefix("@"), name.count > 1, !name.dropFirst().contains(where: { $0 == "@" || $0.isWhitespace }) { return name }
        guard !name.contains("@") else { return "Friend" }
        return name.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? "Friend"
    }
}
