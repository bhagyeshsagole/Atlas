#if DEBUG
import XCTest
import SwiftUI
@testable import Atlas

@MainActor
final class AthleteAppearanceTests: XCTestCase {
    /// Older pages draw a light sheet on the background. Their words have to stay readable on both, and white words on every fill.
    func testLabelContrast() throws {
        func parts(_ color: Color) -> (tone: Tone, alpha: Double) {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            XCTAssertTrue(UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a))
            return (Tone(r, g, b), a)
        }
        let room = DotPalette(colors: Look.shared.colors).room.shade
        for surface in [Color.clear, Theme.cardBackground, Theme.cardBackgroundElevated] {
            let sheet = parts(surface), canvas = room.mixed(with: sheet.tone, sheet.alpha)
            for word in [Theme.textPrimary, Theme.textSecondary, Theme.textTertiary] { XCTAssertGreaterThanOrEqual(parts(word).tone.contrast(with: canvas), 4.5) }
        }
        for fill in [Theme.accent, Theme.accentLifting, Theme.accentStretching, Theme.accentClimbing, Theme.readinessYellow, Theme.readinessRed] {
            XCTAssertGreaterThanOrEqual(parts(fill).tone.contrast(with: parts(Theme.onAccent).tone), 4.5)
        }
    }

    func testSessionSurfaces() async throws {
        let id = AtlasPreviewData.userID
        let bench = PreviewScene.bench
        let lift = WorkoutLoggerService(name: "Strength", workoutType: "lift")
        lift.exercises = [LoggedExercise(exercise: Exercise(id: bench.id, name: bench.name,
                                                           muscle_group: bench.muscleGroup, category: bench.category,
                                                           is_default: true, created_by: nil), prefillSets: [.empty()])]
        lift.loadedHistoryExerciseIds = [bench.id]
        let stretch = WorkoutLoggerService(name: "Stretch", workoutType: "stretch")
        stretch.exercises = [LoggedExercise(exercise: Exercise(id: UUID(), name: "Pigeon", muscle_group: "hips",
                                                              category: "stretch", is_default: true, created_by: nil),
                                            prefillSets: [.empty()])]
        for dark in [false] {
            try await render("athlete-appearance-lift", dark: dark) {
                ActiveWorkoutView(logger: lift, userId: id) { XCTFail() }
                    .environment(UserPreferences.shared).environment(WorkoutSessionManager.shared)
            }
            try await render("athlete-appearance-stretch", dark: dark) {
                ActiveStretchingView(logger: stretch, userId: id) { XCTFail() }
                    .environment(WorkoutSessionManager.shared)
            }
            try await render("athlete-appearance-routine", dark: dark) {
                StretchQuickStartSheet(userId: id) { _ in XCTFail() }
            }
            try await render("athlete-appearance-climb-summary", dark: dark) {
                BouldingSummaryView(logger: ClimbingLoggerService(), fields: [:]) { XCTFail() }
            }
            try await render("athlete-appearance-camera", dark: dark) {
                MealPermissionPrimingView(kind: .camera, status: .notDetermined, onContinue: { XCTFail() },
                                          onNotNow: { XCTFail() })
            }
        }
    }

    func testSignedInSurfaces() async throws {
        let id = AtlasPreviewData.userID
        let auth = AuthViewModel()
        let prefs = UserPreferences.shared
        for dark in [false] {
            try await render("athlete-appearance-home", dark: dark) {
                VStack {
                    RecoveryMetricsCubes(metrics: AtlasPreviewData.health, extended: AtlasPreviewData.extendedHealth,
                                         isLoading: false) { XCTFail() }
                    HomeSnapshotCard(weeklyWorkouts: AtlasPreviewData.workouts, userId: id,
                                     nutritionGoals: AtlasPreviewData.goals, onSetupTracking: { XCTFail() },
                                     nutritionSummary: AtlasPreviewData.nutritionSummary,
                                     isLoadingNutrition: false, onNutritionTap: { XCTFail() })
                }.padding().environment(prefs).environment(\.atlasPreviewMode, true)
            }
            try await render("athlete-appearance-health", dark: dark) {
                HealthDashboardSheet(metrics: AtlasPreviewData.health, extended: AtlasPreviewData.extendedHealth)
                    .environment(prefs)
            }
            try await render("athlete-appearance-stats", dark: dark) {
                StatsView(vm: ProgressViewModel()).environment(auth).environment(prefs)
            }
            try await render("athlete-appearance-strength", dark: dark) {
                WeightTrainingDetailView(vm: ProgressViewModel()).environment(auth).environment(prefs)
            }
            try await render("athlete-appearance-social", dark: dark) { SocialsView().environment(auth) }
            try await render("athlete-appearance-friends", dark: dark) { FriendSearchView().environment(auth) }
            try await render("athlete-appearance-handle", dark: dark) { UsernameSetupSheet().environment(auth) }
            try await render("athlete-appearance-settings", dark: dark) {
                ProfileSettingsView(userId: id).environment(auth).environment(prefs)
            }
            try await render("athlete-appearance-nutrition", dark: dark) {
                NutritionDashboardView(userId: id, showsCloseButton: false, previewLogs: AtlasPreviewData.meals)
                    .environment(\.atlasPreviewMode, true)
            }
            try await render("athlete-appearance-month", dark: dark) {
                MonthlyNutritionView(userId: id, previewByDay: AtlasPreviewData.nutritionByDay)
                    .environment(\.atlasPreviewMode, true)
            }
            try await render("athlete-appearance-no-meals", dark: dark) {
                MonthlyNutritionView(userId: id, previewByDay: [:]).environment(\.atlasPreviewMode, true)
            }
            try await render("athlete-appearance-edit", dark: dark) {
                MealEditSheet(log: AtlasPreviewData.meals[0], userId: id) { XCTFail() }
            }
            try await render("athlete-appearance-snapshot", dark: dark) {
                let day = AtlasPreviewData.nutritionSummary
                NutritionSnapshotPreviewSheet(dateLabel: "Today", dateSubtitle: nil, calories: day.totalCalories,
                    calorieGoal: nil, protein: day.totalProteinG, carbs: day.totalCarbsG, fat: day.totalFatG,
                    fiber: day.totalFiberG, sugar: day.totalSugarG, sodium: day.totalSodiumMg,
                    scoreValue: nil, scoreLabel: nil, scoreColor: nil, statusPhrases: [])
            }
            try await render("athlete-appearance-log", dark: dark) {
                MealLogSheet(userId: id) { XCTFail() }.environment(\.atlasPreviewMode, true)
            }
            try await render("athlete-appearance-climb", dark: dark) {
                ActiveBouldingView(logger: ClimbingLoggerService(), userId: id) { XCTFail() }
                    .environment(ClimbingSessionManager.shared)
            }
            try await render("athlete-appearance-template", dark: dark) {
                CreateTemplateView(userId: id) { _ in XCTFail() }
            }
        }
    }
}
#endif
