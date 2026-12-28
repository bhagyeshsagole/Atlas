import SwiftUI

/// The rarer parts of the first tab: weekly targets, the older health history and saved media.
struct HomeView: View {
    var vm: HomeViewModel
    let account: UUID
    @State private var history = false
    @State private var picks = false
    @State private var pinned: [String] = []
    @State private var media = MediaLibraryService.shared
    @Environment(AppShell.self) private var shell: AppShell?

    var body: some View {
        AtlasPage {
            HomeSnapshotCard(weeklyWorkouts: vm.weeklyWorkouts, userId: account, nutritionGoals: vm.nutritionService.goals, onSetupTracking: { shell?.sheet = .profile },
                             nutritionSummary: vm.nutritionService.todaySummary, isLoadingNutrition: vm.nutritionService.isLoading, onNutritionTap: { shell?.sheet = .logMeal },
                             weekUnavailable: vm.failed.contains(.week) && vm.weeklyWorkouts.isEmpty,
                             mealsUnavailable: vm.nutritionService.failed.contains(.meals) && vm.nutritionService.todaySummary.logs.isEmpty)
            if let text = vm.insightText, !text.isEmpty { AtlasSection("Written for today") { Text(text).font(.body) } }
            Button { history = true } label: { AtlasRow("Health history", detail: "Sleep, HRV, pulse, steps and more", opens: true) }.buttonStyle(PressStyle())
            MediaLibraryView(userId: account, service: media, onAddWorkoutGroup: { picks = true })
        }
        .navigationTitle("Your week").navigationBarTitleDisplayMode(.inline)
        .refreshable { await vm.refresh(userId: account) }
        .sheet(isPresented: $history) { HealthDashboardSheet(metrics: vm.todayMetrics, extended: vm.extendedMetrics) }
        .sheet(isPresented: $picks) {
            HomeTemplateGroupPickerSheet(userId: account, selectedGroupIds: Binding { pinned } set: { pin($0) }).presentationBackground { AtlasRoom(isCalm: true) }
        }
        .onAppear { pinned = PinnedTemplateGroups(account: account).pinned(among: ExerciseService.shared.templateGroups).map(\.id.atlasId) }
    }

    private func pin(_ new: [String]) {
        PinnedTemplateGroups(account: account).pin(new.compactMap(UUID.init).compactMap { id in ExerciseService.shared.templateGroups.first { $0.id == id } })
        pinned = new
    }
}
