import OSLog
import SwiftUI
import Auth
import HealthKit
import UIKit

struct HomeView: View {

    @Environment(AuthViewModel.self) private var auth
    @Environment(WorkoutSessionManager.self) private var sessionManager
    @Environment(ClimbingSessionManager.self) private var climbingSessionManager
    @Environment(\.mainTabBarClearance) private var mainTabBarClearance
    @Environment(\.atlasPreviewMode) private var previewMode
    var vm: HomeViewModel
    @Binding var showMealLogOnAppear: Bool

    @State private var showSettings: Bool = false
    @State private var showWorkoutPicker: Bool = false
    @State private var showMealLog: Bool = false
    // Photo handed in by the "Log Meal Photo" Shortcut (via AppDeepLinkRouter),
    // passed straight into the meal-log sheet as its initial photo.
    @State private var mealLogInitialPhoto: UIImage? = nil
    @State private var mealLogStartsWithCamera = false
    @State private var mediaLibraryService = MediaLibraryService.shared
    @State private var exerciseService = ExerciseService.shared
    @State private var selectedHomeTemplateGroupIds: [String] = {
        let defaults = UserDefaults.standard
        if let saved = defaults.stringArray(forKey: "home.templateGroupIds") {
            return saved
        }
        if let legacy = defaults.string(forKey: "home.templateGroupId"), !legacy.isEmpty {
            return [legacy]
        }
        return []
    }()
    @State private var showTemplateGroupPicker = false
    @State private var initialTemplateId: UUID? = nil
    @State private var templateToEdit: WorkoutTemplate? = nil
    @State private var deepLinkedMetric: MetricDetailSheet.Metric? = nil
    private let deepLinkRouter = AppDeepLinkRouter.shared

    private var userId: UUID? {
        guard case .authenticated(let user) = auth.authState else { return nil }
        return user.id
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {

                    HomeHeaderView(
                        metrics: vm.todayMetrics,
                        extended: vm.extendedMetrics,
                        isLoadingMetrics: vm.isLoadingMetrics,
                        onConnectHealth: {
                            Task {
                                try? await HealthKitService.shared.requestAuthorization()
                                if let id = userId { await vm.loadHealthMetrics(userId: id) }
                            }
                        },
                        onSettingsTap: { showSettings = true }
                    )
                    .padding(.top, Theme.Spacing.lg)

                    VStack(spacing: Theme.Spacing.lg) {

                        if let id = userId {
                            HomeSnapshotCard(
                                weeklyWorkouts: vm.weeklyWorkouts,
                                userId: id,
                                nutritionGoals: vm.nutritionService.goals,
                                onSetupTracking: { showSettings = true },
                                nutritionSummary: vm.nutritionService.todaySummary,
                                isLoadingNutrition: vm.nutritionService.isLoading,
                                onNutritionTap: { showMealLog = true }
                            )
                        }

                        if let id = userId {
                            HomeTemplateGroupsContent(
                                selectedGroupIds: $selectedHomeTemplateGroupIds,
                                onChange: { showTemplateGroupPicker = true },
                                onRemove: removeHomeTemplateGroup,
                                onStart: startTemplateImmediately,
                                onEdit: { templateToEdit = $0 }
                            )

                            MediaLibraryView(
                                userId: id, service: mediaLibraryService,
                                onAddWorkoutGroup: { showTemplateGroupPicker = true }
                            )
                        }
                    }
                    .padding(.horizontal, Theme.Spacing.md)
                    .padding(.top, Theme.Spacing.md)
                    .padding(.bottom, 100)
                }
            }
            .atlasBackground()
            .refreshable {
                guard let id = userId else { return }
                await vm.refresh(userId: id)
            }
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $templateToEdit) { template in
                if let id = userId {
                    TemplateDetailView(templateId: template.id, userId: id)
                }
            }
            .sheet(isPresented: $showSettings) {
                if let id = userId {
                    ProfileSettingsView(userId: id)
                        .presentationBackground(Theme.background)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                logWorkoutButton
            }
            .fullScreenCover(isPresented: $showWorkoutPicker, onDismiss: { initialTemplateId = nil }) {
                if let id = userId {
                    WorkoutPickerSheet(userId: id, initialTemplateId: initialTemplateId)
                        .presentationBackground(Theme.background)
                }
            }
            .sheet(isPresented: $showMealLog, onDismiss: {
                mealLogInitialPhoto = nil
                mealLogStartsWithCamera = false
            }) {
                if let id = userId {
                    MealLogSheet(
                        userId: id,
                        initialPhoto: mealLogInitialPhoto,
                        startWithCamera: mealLogStartsWithCamera
                    ) {
                        Task { await vm.nutritionService.loadToday(userId: id) }
                    }
                    .presentationBackground(Theme.background)
                }
            }
            .sheet(isPresented: $showTemplateGroupPicker) {
                if let id = userId {
                    HomeTemplateGroupPickerSheet(
                        userId: id,
                        selectedGroupIds: Binding(
                            get: { selectedHomeTemplateGroupIds },
                            set: { setHomeTemplateGroups($0) }
                        )
                    )
                    .presentationBackground(Theme.background)
                }
            }
            .sheet(item: $deepLinkedMetric) { metric in
                MetricDetailSheet(
                    metric: metric,
                    currentValue: currentMetricValue(metric),
                    extended: vm.extendedMetrics
                )
                .presentationBackground(Color.black)
            }
            .task {
                guard !previewMode else { return }
                guard let id = userId else { return }

                await vm.loadAll(userId: id)
                await exerciseService.loadTemplates(userId: id)
                await prewarmSelectedGroup()
                consumeHealthMetricDeepLink()
            }
            .task(id: selectedHomeTemplateGroupIds) {
                guard !previewMode else { return }
                await prewarmSelectedGroup()
            }
            .onChange(of: showMealLogOnAppear) { _, show in
                guard show else { return }
                // If the Shortcut stashed a photo, attach it before presenting.
                if let data = deepLinkRouter.pendingMealPhoto {
                    mealLogInitialPhoto = UIImage(data: data)
                    deepLinkRouter.pendingMealPhoto = nil
                    mealLogStartsWithCamera = false
                } else if deepLinkRouter.pendingMealCameraCapture {
                    mealLogStartsWithCamera = true
                    deepLinkRouter.pendingMealCameraCapture = false
                }
                showMealLog = true
                showMealLogOnAppear = false
            }
            .onChange(of: deepLinkRouter.pendingHealthMetric) { _, _ in
                consumeHealthMetricDeepLink()
            }
        }
    }

    private func setHomeTemplateGroups(_ ids: [String]) {
        var seen = Set<String>()
        selectedHomeTemplateGroupIds = ids.filter { seen.insert($0).inserted }
        UserDefaults.standard.set(selectedHomeTemplateGroupIds, forKey: "home.templateGroupIds")
        UserDefaults.standard.removeObject(forKey: "home.templateGroupId")
    }

    private func removeHomeTemplateGroup(_ id: UUID) {
        setHomeTemplateGroups(
            selectedHomeTemplateGroupIds.filter { UUID(uuidString: $0) != id }
        )
    }

    private func consumeHealthMetricDeepLink() {
        guard let metric = deepLinkRouter.pendingHealthMetric else { return }
        deepLinkRouter.pendingHealthMetric = nil
        switch metric {
        case "sleep": deepLinkedMetric = .sleep
        case "hrv": deepLinkedMetric = .hrv
        case "rhr": deepLinkedMetric = .rhr
        default: break
        }
    }

    private func currentMetricValue(_ metric: MetricDetailSheet.Metric) -> String {
        switch metric {
        case .sleep: return vm.todayMetrics?.sleepHours.map { String(format: "%.1f hrs", $0) } ?? "--"
        case .hrv: return vm.todayMetrics?.hrvMS.map { "\(Int($0)) ms" } ?? "--"
        case .rhr: return vm.todayMetrics?.restingHeartRate.map { "\(Int($0)) bpm" } ?? "--"
        default: return "--"
        }
    }

    // MARK: - Floating Log Button

    private var logWorkoutButton: some View {
        Button {
            handleLogTap()
        } label: {
            HStack(spacing: Theme.Spacing.xs) {
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .semibold))
                Text("Log")
                    .font(Theme.Font.rounded(15, weight: .semibold))
            }
            .foregroundStyle(Theme.textPrimary)
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.vertical, Theme.Spacing.sm)
            .frame(minHeight: 44)
        }
        .buttonStyle(.glassProminent)
        .tint(Theme.accent)
        .disabled(showWorkoutPicker)
        .padding(.trailing, Theme.Spacing.md)
        .padding(.bottom, max(Theme.Spacing.xl, mainTabBarClearance))
    }

    private func handleLogTap() {
        initialTemplateId = nil
        showWorkoutPicker = true
    }

    private func startTemplateImmediately(_ template: WorkoutTemplate) {
        if sessionManager.isSessionActive {
            sessionManager.resume()
            return
        }
        if climbingSessionManager.isSessionActive {
            climbingSessionManager.resume()
            return
        }
        guard let id = userId else { return }

        let logger = WorkoutLoggerService(
            name: template.name,
            workoutType: template.workout_type,
            workoutSubtype: template.workout_subtype,
            templateId: template.id
        )
        logger.startTimer()
        sessionManager.startSession(logger)
        Task {
            await logger.loadTemplateExercises(templateId: template.id, userId: id)
        }
    }

    private func prewarmSelectedGroup() async {
        let groupsByID = Dictionary(uniqueKeysWithValues: exerciseService.templateGroups.map { ($0.id, $0) })
        let groups = selectedHomeTemplateGroupIds.compactMap { rawID in
            UUID(uuidString: rawID).flatMap { groupsByID[$0] }
        }
        for group in groups {
            for template in exerciseService.templates(in: group) {
                _ = await exerciseService.loadTemplateDetail(templateId: template.id)
            }
        }
    }

}

private struct HomeTemplateGroupsContent: View {
    @Binding var selectedGroupIds: [String]
    let onChange: () -> Void
    let onRemove: (UUID) -> Void
    let onStart: (WorkoutTemplate) -> Void
    let onEdit: (WorkoutTemplate) -> Void
    private var service = ExerciseService.shared

    private var selectedGroups: [TemplateGroup] {
        let groupsByID = Dictionary(uniqueKeysWithValues: service.templateGroups.map { ($0.id, $0) })
        return selectedGroupIds.compactMap { rawID in
            UUID(uuidString: rawID).flatMap { groupsByID[$0] }
        }
    }

    var body: some View {
        ForEach(selectedGroups) { group in
            HomeTemplateGroupSection(
                group: group,
                templates: service.templates(in: group),
                onChange: onChange,
                onRemove: { onRemove(group.id) },
                onStart: onStart,
                onEdit: onEdit
            )
        }
    }
}

#Preview {
    HomeView(vm: HomeViewModel(), showMealLogOnAppear: .constant(false))
        .environment(AuthViewModel())
}
