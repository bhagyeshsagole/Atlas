import OSLog
import Foundation
import Supabase
import HealthKit

@MainActor
@Observable
final class HomeViewModel {

    // MARK: - Health Metrics State
    var todayMetrics: HealthMetrics? = nil
    var extendedMetrics = ExtendedHealthMetrics()
    var isLoadingMetrics = false
    var healthKitConnected = false

    /// The 14-day averages behind today's readiness. Compare with these, or the reasons can contradict the result.
    private(set) var recoveryAverages: (hrv: Double?, rhr: Double?) = (nil, nil)

    // MARK: - Weekly Workouts State
    var weeklyWorkouts: [WorkoutRow] = []
    var isLoadingWeeklyWorkouts = false

    // MARK: - AI Insight State
    var insightText: String? = nil
    var isLoadingInsight = false
    var hasAnyWorkoutData = false

    // MARK: - Nutrition State (delegated to NutritionService)
    var nutritionService = NutritionService.shared

    private var hasLoaded = false

    // MARK: - Derived
    var completedLifts: Int {
        weeklyWorkouts.filter { $0.workout_type == "lift" }.count
    }
    var completedRuns: Int {
        weeklyWorkouts.filter { $0.workout_type == "run" }.count
    }

    enum Part { case recovery, week, history }
    private(set) var failed = LoadFailures<Part>()

    private let supabase: SupabaseClient
    private let hk = HealthKitService.shared

    init(supabase: SupabaseClient = SupabaseService.shared.client) {
        self.supabase = supabase
    }

    // MARK: - Load Everything

    func loadAll(userId: UUID, forceRefresh: Bool = false) async {
        guard !hasLoaded || forceRefresh else { return }
        hasLoaded = true
        // After a failure the next visit tries again.
        defer { hasLoaded = failed.isEmpty && nutritionService.failed.isEmpty }
        async let health: () = loadHealthMetrics(userId: userId)
        async let workouts: () = loadWeeklyWorkouts(userId: userId)
        async let nutrition: () = nutritionService.loadToday(userId: userId)
        _ = await (health, workouts, nutrition)

        await checkHasWorkoutData(userId: userId)
        await loadCachedInsight(userId: userId)
        await WidgetSnapshotBuilder.shared.refresh(userId: userId)
    }

    /// Refresh all health metrics + nutrition from source — called on pull-to-refresh.
    func refresh(userId: UUID) async {
        async let health: () = loadHealthMetrics(userId: userId)
        async let nutrition: () = nutritionService.loadToday(userId: userId)
        async let workouts: () = loadWeeklyWorkouts(userId: userId)
        _ = await (health, nutrition, workouts)
    }

    // MARK: - Health Metrics

    func loadHealthMetrics(userId: UUID) async {
        healthKitConnected = hk.isAvailable
        guard healthKitConnected else { return }

        isLoadingMetrics = true
        defer { isLoadingMetrics = false }

        // Fetch today's raw metrics from HealthKit
        let raw = await hk.fetchTodayMetrics()
        let todayStr = HealthMetricsRow.dateString(from: raw.date)
        var savedTodayRow: HealthMetricsRow?
        var averages: (hrv: Double?, rhr: Double?) = (nil, nil)
        var knowsSaved = true
        do {
            async let row = fetchMetricsRow(userId: userId, date: todayStr)
            async let recent = fetchRollingAverages(userId: userId, days: 14)
            (savedTodayRow, averages) = try await (row, recent)
            failed.record(.recovery)
        } catch {
            AppLogger.data.error("[Home] Saved recovery values failed to load: \(error)")
            failed.record(.recovery, error)
            knowsSaved = false
        }
        let shouldFreezeRecovery = shouldFreezeDailyRecoverySnapshot(at: raw.date)

        // Lock sleep / RHR / HRV after morning so values stay stable through the day.
        // If a value has not been captured yet, keep using fresh HealthKit data until it is.
        let effectiveRHR = (shouldFreezeRecovery ? savedTodayRow?.resting_heart_rate : nil)
            ?? raw.restingHeartRate
        let effectiveHRV = (shouldFreezeRecovery ? savedTodayRow?.hrv_ms : nil)
            ?? raw.hrvMS
        let effectiveSleep = (shouldFreezeRecovery ? savedTodayRow?.sleep_hours : nil)
            ?? raw.sleepHours
        let effectiveSteps = raw.steps ?? savedTodayRow?.steps

        recoveryAverages = averages
        // Recompute readiness with rolling averages
        let readiness = HealthMetrics.ReadinessScore.compute(
            hrv: effectiveHRV,
            rhr: effectiveRHR,
            sleepHours: effectiveSleep,
            avgHRV: averages.hrv,
            avgRHR: averages.rhr
        )

        todayMetrics = HealthMetrics(
            date: raw.date,
            restingHeartRate: effectiveRHR,
            hrvMS: effectiveHRV,
            sleepHours: effectiveSleep,
            sleepQuality: sleepQuality(from: effectiveSleep),
            steps: effectiveSteps,
            readinessScore: readiness
        )

        // Without the morning's saved values, these would replace them. A day without any value has nothing to save.
        if knowsSaved, let metrics = todayMetrics, metrics.readiness != nil || metrics.steps != nil {
            await saveTodayMetrics(metrics: metrics, userId: userId)
        }

        // Load extended trend data (non-blocking — updates after primary metrics)
        Task { await loadExtendedMetrics() }
    }

    // MARK: - Extended Metrics (trends, secondary health data)

    func loadExtendedMetrics() async {
        let hk = HealthKitService.shared
        async let sleepT  = hk.fetchSleepTrend(days: 7)
        async let rhrT    = hk.fetchDailyTrend(.restingHeartRate, unit: .count().unitDivided(by: .minute()), days: 7)
        async let hrvT    = hk.fetchHRVTrend(days: 7)
        async let bodyM   = hk.fetchLatestValue(.bodyMass, unit: .gramUnit(with: .kilo))
        async let bodyMT  = hk.fetchBodyMassTrend(days: 30)
        let vo2Unit = HKUnit.literUnit(with: .milli).unitDivided(by: HKUnit.gramUnit(with: .kilo).unitMultiplied(by: HKUnit.minute()))
        async let vo2     = hk.fetchLatestValue(.vo2Max, unit: vo2Unit)
        async let respR   = hk.fetchLatestValue(.respiratoryRate, unit: .count().unitDivided(by: .minute()))
        async let respT   = hk.fetchDailyTrend(.respiratoryRate, unit: .count().unitDivided(by: .minute()), days: 7)
        async let actCals = hk.fetchActiveCalsTrend(days: 7)
        async let stepsT  = hk.fetchStepsTrend(days: 7)
        async let load    = hk.fetchRecentWorkloadStats(days: 7)

        let (sl, rhr, hrv, bm, bmt, v2, rr, rt, ac, st, wl) =
            await (sleepT, rhrT, hrvT, bodyM, bodyMT, vo2, respR, respT, actCals, stepsT, load)

        extendedMetrics = ExtendedHealthMetrics(
            sleepTrend: sl,
            rhrTrend: rhr,
            hrvTrend: hrv,
            bodyMassKg: bm,
            bodyMassTrend: bmt,
            vo2Max: v2,
            respiratoryRate: rr,
            respiratoryTrend: rt,
            activeCalsTrend: ac,
            stepsTrend: st,
            recentWorkoutCount: wl.workoutCount,
            recentTotalActiveCals: wl.totalActiveCals
        )
    }

    // MARK: - Rolling Averages from Supabase

    private func fetchRollingAverages(userId: UUID, days: Int) async throws -> (hrv: Double?, rhr: Double?) {
        let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: Date()) ?? Date()
        let cutoffStr = HealthMetricsRow.dateString(from: cutoff)
        let userIdValue = userId.atlasId
        SupabaseService.shared.logUserScopedQuery(table: "health_metrics", userId: userIdValue)

        struct AvgRow: Decodable {
            let hrv_ms: Double?
            let resting_heart_rate: Double?
        }

        let rows: [AvgRow] = try await supabase
            .from("health_metrics")
            .select("hrv_ms, resting_heart_rate")
            .eq("user_id", value: userIdValue)
            .gte("date", value: cutoffStr)
            .execute()
            .value
        func average(_ values: [Double]) -> Double? { values.isEmpty ? nil : values.reduce(0, +) / Double(values.count) }
        return (average(rows.compactMap(\.hrv_ms)), average(rows.compactMap(\.resting_heart_rate)))
    }

    private func fetchMetricsRow(userId: UUID, date: String) async throws -> HealthMetricsRow? {
        let userIdValue = userId.atlasId
        SupabaseService.shared.logUserScopedQuery(table: "health_metrics", userId: userIdValue)

        let rows: [HealthMetricsRow] = try await supabase
            .from("health_metrics")
            .select("id, user_id, date, resting_heart_rate, hrv_ms, sleep_hours, sleep_quality, readiness_score, steps")
            .eq("user_id", value: userIdValue)
            .eq("date", value: date)
            .limit(1)
            .execute()
            .value
        return rows.first
    }

    private func shouldFreezeDailyRecoverySnapshot(at date: Date) -> Bool {
        Calendar.current.component(.hour, from: date) >= 4
    }

    private func sleepQuality(from hours: Double?) -> HealthMetrics.SleepQuality? {
        guard let hours else { return nil }
        switch hours {
        case ..<6: return .poor
        case 6..<7: return .fair
        default: return .good
        }
    }

    // MARK: - Save Today's Metrics

    private func saveTodayMetrics(metrics: HealthMetrics, userId: UUID) async {
        let todayStr = HealthMetricsRow.dateString(from: metrics.date)
        let row = HealthMetricsRow(
            id: nil,
            user_id: userId.atlasId,
            date: todayStr,
            resting_heart_rate: metrics.restingHeartRate,
            hrv_ms: metrics.hrvMS,
            sleep_hours: metrics.sleepHours,
            sleep_quality: metrics.sleepQuality?.rawValue,
            readiness_score: metrics.readinessScore.stored,
            steps: metrics.steps
        )

        do {
            try await supabase
                .from("health_metrics")
                .upsert(row, onConflict: "user_id,date")
                .execute()
        } catch {
            AppLogger.data.error("[Home] saveTodayMetrics failed: \(error)")
        }
    }

    // MARK: - Weekly Workouts

    func loadWeeklyWorkouts(userId: UUID) async {
        isLoadingWeeklyWorkouts = true
        defer { isLoadingWeeklyWorkouts = false }

        let calendar = Calendar.current
        let weekStart = calendar.mondayWeek(of: Date())?.start ?? calendar.startOfDay(for: Date())
        let userIdValue = userId.atlasId
        SupabaseService.shared.logUserScopedQuery(table: "workouts", userId: userIdValue)

        do {
            let rows: [WorkoutRow] = try await supabase
                .from("workouts")
                .select("id, user_id, workout_type, workout_subtype, started_at, ended_at")
                .eq("user_id", value: userIdValue)
                .gte("started_at", value: weekStart.formatted(.iso8601))
                .execute()
                .value

            // Merge HealthKit-only workouts (e.g. rock climbing, yoga, hike) that are never
            // written to Supabase. Deduplicate by checking for a Supabase row that starts
            // within 15 min of the HK session (covers Atlas-logged workouts merged with HK).
            var merged = rows
            if hk.isAvailable {
                let daysBack = max((calendar.dateComponents([.day], from: weekStart, to: Date()).day ?? 0) + 1, 1)
                let hkSummaries = await hk.fetchRecentWorkouts(days: daysBack)
                for summary in hkSummaries {
                    guard summary.startDate >= weekStart else { continue }
                    let alreadyCovered = rows.contains { row in
                        guard let rowDate = Timestamp.date(row.started_at) else { return false }
                        return abs(rowDate.timeIntervalSince(summary.startDate)) < 15 * 60
                    }
                    guard !alreadyCovered else { continue }
                    merged.append(WorkoutRow(
                        id: summary.hkUUID,
                        user_id: userId,
                        workout_type: hk.hkWorkoutTypeString(summary.workoutType),
                        workout_subtype: summary.workoutType == .highIntensityIntervalTraining ? "hiit" : nil,
                        started_at: summary.startDate.formatted(.iso8601),
                        ended_at: summary.endDate.formatted(.iso8601)
                    ))
                }
            }
            guard supabase.isSignedIn(as: userId) else { return }
            weeklyWorkouts = merged
            failed.record(.week)
        } catch {
            failed.record(.week, error)
            AppLogger.data.error("[Home] loadWeeklyWorkouts failed: \(error)")
        }
    }

    // MARK: - Last seven days

    /// Today and the six days before it, by the start of each local day. Throws when the meals can't be loaded.
    func loadLast7DaysNutrition(userId: UUID, now: Date = .now) async throws -> [Date: NutritionDayStatus] {
        let calendar = Calendar.current, today = calendar.startOfDay(for: now)
        let days = (0..<7).compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
        let meals = try await nutritionService.logsByDay(from: days.last ?? today, to: today, userId: userId)
        return Dictionary(uniqueKeysWithValues: days.map {
            ($0, NutritionDayStatus(meals: meals[$0] ?? [], goals: nutritionService.goals, isToday: $0 == today))
        })
    }

    /// The workouts of the same seven days. Throws when they can't be loaded.
    func loadLast7DaysWorkouts(userId: UUID, now: Date = .now) async throws -> [WorkoutRow] {
        let calendar = Calendar.current, today = calendar.startOfDay(for: now)
        let start = calendar.date(byAdding: .day, value: -6, to: today) ?? today
        let rows: [WorkoutRow] = try await supabase
            .from("workouts")
            .select("id, user_id, workout_type, workout_subtype, started_at, ended_at")
            .eq("user_id", value: userId.atlasId)
            .gte("started_at", value: start.formatted(.iso8601))
            .order("started_at")
            .execute()
            .value
        return rows
    }

    // MARK: - AI Insight

    /// Only fetches cached insight — never generates on its own.
    func loadCachedInsight(userId: UUID) async {
        let raw = await AIService.shared.cachedDailyInsight(userId: userId)
        insightText = raw.map { AIService.stripMarkdown($0) }
    }

    /// Called when the user taps "Generate" or after a new workout is logged.
    func generateInsight(userId: UUID, forceRefresh: Bool = false) async {
        guard hasAnyWorkoutData else { return }
        isLoadingInsight = true
        defer { isLoadingInsight = false }
        let raw = await AIService.shared.dailyMiniInsight(
            userId: userId,
            context: buildInsightContext(sharesHealth: AIHealthConsent.isGiven(by: userId)),
            forceRefresh: forceRefresh
        )
        insightText = raw.map { AIService.stripMarkdown($0) }
    }

    func checkHasWorkoutData(userId: UUID) async {
        struct Row: Decodable { let id: UUID }
        let userIdValue = userId.atlasId
        SupabaseService.shared.logUserScopedQuery(table: "workouts", userId: userIdValue)
        do {
            let rows: [Row] = try await supabase
                .from("workouts")
                .select("id")
                .eq("user_id", value: userIdValue)
                .limit(1)
                .execute()
                .value
            hasAnyWorkoutData = !rows.isEmpty
            failed.record(.history)
        } catch {
            AppLogger.data.error("[Home] checkHasWorkoutData failed: \(error)")
            failed.record(.history, error)
        }
    }

    /// Health numbers stay on the phone unless the athlete lets the assistant use them. Training and meals still give an insight.
    private func buildInsightContext(sharesHealth: Bool) -> InsightContext {
        let health = sharesHealth ? todayMetrics : nil
        return InsightContext(
            readinessScore: health?.readiness?.rawValue,
            rhr: health?.restingHeartRate,
            hrv: health?.hrvMS,
            sleepHours: health?.sleepHours,
            steps: health?.steps,
            todayWorkouts: weeklyWorkouts.filter { isoIsToday($0.started_at) },
            weeklyLifts: completedLifts,
            weeklyRuns: completedRuns,
            todayFoodLogs: nutritionService.todaySummary.logs,
            nutritionGoals: nutritionService.goals
        )
    }

    private func isoIsToday(_ string: String) -> Bool {
        Timestamp.date(string).map(Calendar.current.isDateInToday) ?? false
    }
}
