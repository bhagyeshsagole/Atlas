#if DEBUG
import SwiftUI

private struct AtlasPreviewSurface<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            content()
        }
        .environment(\.atlasPreviewMode, true)
        .environment(UserPreferences.shared)
        .preferredColorScheme(.dark)
    }
}

// MARK: Home cards and headers

#Preview("Compact header — loaded", traits: .sizeThatFitsLayout) {
    AtlasPreviewSurface {
        CompactHomeHeaderBar(metrics: AtlasPreviewData.health, greetingText: "Good morning.")
    }
}

#Preview("Compact header — missing metrics + AX5", traits: .sizeThatFitsLayout) {
    AtlasPreviewSurface {
        CompactHomeHeaderBar(
            metrics: nil,
            greetingText: "Welcome back, a name long enough to wrap."
        )
        .dynamicTypeSize(.accessibility5)
    }
}

#Preview("Health card — loaded", traits: .sizeThatFitsLayout) {
    AtlasPreviewSurface {
        HealthMetricsDashboardCard(metrics: AtlasPreviewData.health, isLoading: false, onConnectHealth: {})
            .padding()
    }
}

#Preview("Health card — loading", traits: .sizeThatFitsLayout) {
    AtlasPreviewSurface {
        HealthMetricsDashboardCard(metrics: nil, isLoading: true, onConnectHealth: {})
            .padding()
    }
}

#Preview("Health card — empty + AX5", traits: .sizeThatFitsLayout) {
    AtlasPreviewSurface {
        HealthMetricsDashboardCard(metrics: nil, isLoading: false, onConnectHealth: {})
            .padding()
            .dynamicTypeSize(.accessibility5)
    }
}

#Preview("Home header — loaded", traits: .sizeThatFitsLayout) {
    AtlasPreviewSurface {
        HomeHeaderView(
            metrics: AtlasPreviewData.health,
            extended: AtlasPreviewData.extendedHealth,
            isLoadingMetrics: false,
            onConnectHealth: {},
            onSettingsTap: {}
        )
        .padding(.vertical)
    }
}

#Preview("Home header — loading + AX3", traits: .sizeThatFitsLayout) {
    AtlasPreviewSurface {
        HomeHeaderView(
            metrics: nil,
            extended: ExtendedHealthMetrics(),
            isLoadingMetrics: true,
            onConnectHealth: {},
            onSettingsTap: {}
        )
        .padding(.vertical)
        .dynamicTypeSize(.accessibility3)
    }
}

#Preview("Recovery cubes — loaded", traits: .sizeThatFitsLayout) {
    AtlasPreviewSurface {
        RecoveryMetricsCubes(
            metrics: AtlasPreviewData.health,
            extended: AtlasPreviewData.extendedHealth,
            isLoading: false,
            onConnectHealth: {}
        )
        .padding()
    }
}

#Preview("Recovery cubes — empty + AX5", traits: .sizeThatFitsLayout) {
    AtlasPreviewSurface {
        RecoveryMetricsCubes(
            metrics: nil,
            extended: ExtendedHealthMetrics(),
            isLoading: false,
            onConnectHealth: {}
        )
        .padding()
        .dynamicTypeSize(.accessibility5)
    }
}

#Preview("Home snapshot — loaded", traits: .sizeThatFitsLayout) {
    AtlasPreviewSurface {
        HomeSnapshotCard(
            weeklyWorkouts: AtlasPreviewData.workouts,
            userId: AtlasPreviewData.userID,
            nutritionGoals: AtlasPreviewData.goals,
            onSetupTracking: {},
            nutritionSummary: AtlasPreviewData.nutritionSummary,
            isLoadingNutrition: false,
            onNutritionTap: {}
        )
        .padding()
    }
}

#Preview("Home snapshot — empty + AX5", traits: .sizeThatFitsLayout) {
    AtlasPreviewSurface {
        HomeSnapshotCard(
            weeklyWorkouts: [],
            userId: AtlasPreviewData.userID,
            nutritionGoals: AtlasPreviewData.goals,
            onSetupTracking: {},
            nutritionSummary: .empty,
            isLoadingNutrition: false,
            onNutritionTap: {}
        )
        .padding()
        .dynamicTypeSize(.accessibility5)
    }
}

#Preview("Today nutrition — loaded", traits: .sizeThatFitsLayout) {
    AtlasPreviewSurface {
        TodayNutritionCard(
            summary: AtlasPreviewData.nutritionSummary,
            goals: AtlasPreviewData.goals,
            isLoading: false,
            onLogMeal: {}
        )
        .padding()
    }
}

#Preview("Today nutrition — empty + AX5", traits: .sizeThatFitsLayout) {
    AtlasPreviewSurface {
        TodayNutritionCard(summary: .empty, goals: AtlasPreviewData.goals, isLoading: false, onLogMeal: {})
            .padding()
            .dynamicTypeSize(.accessibility5)
    }
}

#Preview("Template group — loaded", traits: .sizeThatFitsLayout) {
    AtlasPreviewSurface {
        HomeTemplateGroupSection(
            group: AtlasPreviewData.templateGroup,
            templates: AtlasPreviewData.templates,
            onChange: {}, onRemove: {}, onStart: { _ in }, onEdit: { _ in }
        )
        .padding()
    }
}

#Preview("Template group — empty + AX5", traits: .sizeThatFitsLayout) {
    AtlasPreviewSurface {
        HomeTemplateGroupSection(
            group: AtlasPreviewData.templateGroup,
            templates: [],
            onChange: {}, onRemove: {}, onStart: { _ in }, onEdit: { _ in }
        )
        .padding()
        .dynamicTypeSize(.accessibility5)
    }
}

#Preview("Template group picker — loaded") {
    @Previewable @State var selected = [AtlasPreviewData.templateGroup.id.uuidString.lowercased()]
    AtlasPreviewSurface {
        HomeTemplateGroupPickerSheet(
            userId: AtlasPreviewData.userID,
            selectedGroupIds: $selected,
            previewGroups: [AtlasPreviewData.templateGroup],
            previewTemplateCounts: [AtlasPreviewData.templateGroup.id: AtlasPreviewData.templates.count]
        )
    }
}

#Preview("Template group picker — empty + AX5") {
    @Previewable @State var selected: [String] = []
    AtlasPreviewSurface {
        HomeTemplateGroupPickerSheet(
            userId: AtlasPreviewData.userID,
            selectedGroupIds: $selected,
            previewGroups: []
        )
        .dynamicTypeSize(.accessibility5)
    }
}

#Preview("Last seven days — loaded", traits: .sizeThatFitsLayout) {
    AtlasPreviewSurface {
        Last7DaysRowCard(
            workouts: AtlasPreviewData.workouts,
            userId: AtlasPreviewData.userID,
            goals: AtlasPreviewData.goals,
            nutritionStatus: AtlasPreviewData.nutritionStatuses
        )
        .padding()
    }
}

#Preview("Last seven days — empty + AX3", traits: .sizeThatFitsLayout) {
    AtlasPreviewSurface {
        Last7DaysRowCard(workouts: [], userId: AtlasPreviewData.userID, goals: nil)
            .padding()
            .dynamicTypeSize(.accessibility3)
    }
}

#Preview("Media library — loaded") {
    AtlasPreviewSurface {
        ScrollView {
            MediaLibraryView(
                userId: AtlasPreviewData.userID,
                service: MediaLibraryService(previewSections: AtlasPreviewData.mediaSections)
            )
            .padding()
        }
    }
}

#Preview("Media library — empty + AX5") {
    AtlasPreviewSurface {
        ScrollView {
            MediaLibraryView(
                userId: AtlasPreviewData.userID,
                service: MediaLibraryService(previewSections: [MediaSection(name: "Workouts")])
            )
            .padding()
            .dynamicTypeSize(.accessibility5)
        }
    }
}

// MARK: Home detail sheets and charts

#Preview("Health dashboard — loaded") {
    AtlasPreviewSurface {
        HealthDashboardSheet(metrics: AtlasPreviewData.health, extended: AtlasPreviewData.extendedHealth)
    }
}

#Preview("Health dashboard — partial + AX5") {
    AtlasPreviewSurface {
        HealthDashboardSheet(metrics: AtlasPreviewData.partialHealth, extended: ExtendedHealthMetrics())
            .dynamicTypeSize(.accessibility5)
    }
}

#Preview("Metric detail — HRV") {
    AtlasPreviewSurface {
        MetricDetailSheet(metric: .hrv, currentValue: "68 ms", extended: AtlasPreviewData.extendedHealth)
    }
}

#Preview("Metric detail — missing + AX5") {
    AtlasPreviewSurface {
        MetricDetailSheet(metric: .sleep, currentValue: "—", extended: ExtendedHealthMetrics())
            .dynamicTypeSize(.accessibility5)
    }
}

#Preview("Readiness detail — optimal") {
    AtlasPreviewSurface {
        ReadinessDetailSheet(metrics: AtlasPreviewData.health, extended: AtlasPreviewData.extendedHealth)
    }
}

#Preview("Readiness detail — partial + AX5") {
    AtlasPreviewSurface {
        ReadinessDetailSheet(metrics: AtlasPreviewData.partialHealth, extended: ExtendedHealthMetrics())
            .dynamicTypeSize(.accessibility5)
    }
}

#Preview("Health chart components", traits: .fixedLayout(width: 390, height: 420)) {
    AtlasPreviewSurface {
        VStack(spacing: 28) {
            ReadinessBadge(score: .optimal)
            SparklineView(data: AtlasPreviewData.extendedHealth.hrvTrend, color: Theme.metricHRV)
                .frame(height: 70)
            MiniBarChart(data: AtlasPreviewData.extendedHealth.stepsTrend, color: Theme.accent)
                .frame(height: 110)
            BarLineChartView(
                data: AtlasPreviewData.extendedHealth.rhrTrend,
                color: Theme.metricRHR,
                threshold: 60,
                thresholdLabel: "Baseline"
            )
            .frame(height: 130)
            BarChartView(
                data: AtlasPreviewData.extendedHealth.rhrTrend,
                color: Theme.metricRHR,
                threshold: 60,
                thresholdLabel: "Baseline",
                period: .week,
                metricUnit: "bpm"
            )
            .frame(height: 130)
        }
        .padding()
    }
}

// MARK: Nutrition cards and sheets

#Preview("Day nutrition — loaded") {
    AtlasPreviewSurface {
        DayNutritionSheet(
            date: Date(),
            userId: AtlasPreviewData.userID,
            goals: AtlasPreviewData.goals,
            previewLogs: AtlasPreviewData.meals
        )
    }
}

#Preview("Day nutrition — empty + AX5") {
    AtlasPreviewSurface {
        DayNutritionSheet(
            date: Date(),
            userId: AtlasPreviewData.userID,
            goals: AtlasPreviewData.goals,
            previewLogs: []
        )
        .dynamicTypeSize(.accessibility5)
    }
}

#Preview("Meal log — default") {
    AtlasPreviewSurface {
        MealLogSheet(userId: AtlasPreviewData.userID, onSaved: {})
    }
}

#Preview("Meal log — AX5") {
    AtlasPreviewSurface {
        MealLogSheet(userId: AtlasPreviewData.userID, onSaved: {})
            .dynamicTypeSize(.accessibility5)
    }
}

#Preview("Meal edit — filled") {
    AtlasPreviewSurface {
        MealEditSheet(log: AtlasPreviewData.meals[1], userId: AtlasPreviewData.userID, onSaved: {})
    }
}

#Preview("Meal edit — long text + AX5") {
    AtlasPreviewSurface {
        MealEditSheet(log: AtlasPreviewData.meals[1], userId: AtlasPreviewData.userID, onSaved: {})
            .dynamicTypeSize(.accessibility5)
    }
}

#Preview("Meal score — loaded") {
    AtlasPreviewSurface {
        MealScoreDetailView(summary: AtlasPreviewData.nutritionSummary, goals: AtlasPreviewData.goals)
    }
}

#Preview("Meal score — not started + AX5") {
    AtlasPreviewSurface {
        MealScoreDetailView(summary: .empty, goals: AtlasPreviewData.goals)
            .dynamicTypeSize(.accessibility5)
    }
}

#Preview("Nutrition dashboard — loaded") {
    AtlasPreviewSurface {
        NutritionDashboardView(
            userId: AtlasPreviewData.userID,
            showsCloseButton: false,
            previewLogs: AtlasPreviewData.meals
        )
    }
}

#Preview("Nutrition dashboard — empty + AX3") {
    AtlasPreviewSurface {
        NutritionDashboardView(
            userId: AtlasPreviewData.userID,
            showsCloseButton: false,
            previewLogs: []
        )
        .dynamicTypeSize(.accessibility3)
    }
}

#Preview("Nutrition history — loaded", traits: .sizeThatFitsLayout) {
    AtlasPreviewSurface {
        NutritionHistoryView(
            userId: AtlasPreviewData.userID,
            goals: AtlasPreviewData.goals,
            previewStatuses: AtlasPreviewData.nutritionStatuses,
            previewCalories: AtlasPreviewData.nutritionCalories
        )
        .padding()
    }
}

#Preview("Nutrition history — no data + AX5", traits: .sizeThatFitsLayout) {
    AtlasPreviewSurface {
        NutritionHistoryView(
            userId: AtlasPreviewData.userID,
            goals: AtlasPreviewData.goals,
            previewStatuses: [:],
            previewCalories: [:]
        )
        .padding()
        .dynamicTypeSize(.accessibility5)
    }
}

#Preview("Nutrition calendar — loaded") {
    AtlasPreviewSurface {
        NutritionCalendarSheet(
            userId: AtlasPreviewData.userID,
            goals: AtlasPreviewData.goals,
            previewStatuses: AtlasPreviewData.nutritionStatuses,
            previewCalories: AtlasPreviewData.nutritionCalories
        )
    }
}

#Preview("Nutrition calendar — empty + AX5") {
    AtlasPreviewSurface {
        NutritionCalendarSheet(
            userId: AtlasPreviewData.userID,
            goals: AtlasPreviewData.goals,
            previewStatuses: [:],
            previewCalories: [:]
        )
        .dynamicTypeSize(.accessibility5)
    }
}

#Preview("Monthly nutrition — loaded") {
    AtlasPreviewSurface {
        MonthlyNutritionView(userId: AtlasPreviewData.userID, previewByDay: AtlasPreviewData.nutritionByDay)
    }
}

#Preview("Monthly nutrition — empty + AX5") {
    AtlasPreviewSurface {
        MonthlyNutritionView(userId: AtlasPreviewData.userID, previewByDay: [:])
            .dynamicTypeSize(.accessibility5)
    }
}

#Preview("Today detail — loaded") {
    AtlasPreviewSurface {
        TodayNutritionDetailSheet(
            userId: AtlasPreviewData.userID,
            onLogMeal: {},
            previewSummary: AtlasPreviewData.nutritionSummary,
            previewGoals: AtlasPreviewData.goals
        )
    }
}

#Preview("Today detail — empty + AX5") {
    AtlasPreviewSurface {
        TodayNutritionDetailSheet(
            userId: AtlasPreviewData.userID,
            onLogMeal: {},
            previewSummary: .empty,
            previewGoals: AtlasPreviewData.goals
        )
        .dynamicTypeSize(.accessibility5)
    }
}

#Preview("Nutrition snapshot — day", traits: .fixedLayout(width: 400, height: 620)) {
    NutritionSnapshotCard(
        dateLabel: "Thu, 16 Jul 2026",
        dateSubtitle: nil,
        calories: 1_530,
        calorieGoal: 2_200,
        protein: 124,
        carbs: 174,
        fat: 41,
        fiber: 25,
        sugar: 38,
        sodium: 1_780,
        scoreValue: 82,
        scoreLabel: "Strong",
        scoreColor: Theme.readinessGreen,
        statusPhrases: [("Protein on track", Theme.readinessGreen), ("Calories in progress", Theme.readinessYellow)]
    )
}

#Preview("Nutrition snapshot — monthly sparse", traits: .fixedLayout(width: 400, height: 620)) {
    NutritionSnapshotCard(
        dateLabel: "July 2026",
        dateSubtitle: "Avg/day",
        calories: 0,
        calorieGoal: nil,
        protein: 0,
        carbs: 0,
        fat: 0,
        fiber: 0,
        sugar: 0,
        sodium: 0,
        scoreValue: nil,
        scoreLabel: nil,
        scoreColor: nil,
        statusPhrases: []
    )
}

#Preview("Snapshot preview sheet") {
    AtlasPreviewSurface {
        NutritionSnapshotPreviewSheet(
            dateLabel: "Thu, 16 Jul 2026",
            dateSubtitle: nil,
            calories: 1_530,
            calorieGoal: 2_200,
            protein: 124,
            carbs: 174,
            fat: 41,
            fiber: 25,
            sugar: 38,
            sodium: 1_780,
            scoreValue: 82,
            scoreLabel: "Strong",
            scoreColor: Theme.readinessGreen,
            statusPhrases: [("Protein on track", Theme.readinessGreen)]
        )
    }
}

#Preview("Snapshot preview sheet — AX5") {
    AtlasPreviewSurface {
        NutritionSnapshotPreviewSheet(
            dateLabel: "Thursday, 16 July 2026 — very long localized date",
            dateSubtitle: nil,
            calories: 0,
            calorieGoal: 2_200,
            protein: 0,
            carbs: 0,
            fat: 0,
            fiber: 0,
            sugar: 0,
            sodium: 0,
            scoreValue: nil,
            scoreLabel: nil,
            scoreColor: nil,
            statusPhrases: []
        )
        .dynamicTypeSize(.accessibility5)
    }
}
#endif
