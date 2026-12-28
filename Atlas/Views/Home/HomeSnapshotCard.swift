import SwiftUI

/// The weekly targets and the food of today.
struct HomeSnapshotCard: View {
    let weeklyWorkouts: [WorkoutRow]
    let userId: UUID
    let nutritionGoals: NutritionGoals?
    let onSetupTracking: () -> Void
    let nutritionSummary: DailyNutritionSummary
    let isLoadingNutrition: Bool
    let onNutritionTap: () -> Void
    var weekUnavailable = false
    var mealsUnavailable = false
    @Environment(UserPreferences.self) private var prefs

    private var entries: [TrackedWorkoutEntry] {
        let sports = AthleteSession.shared.stores?.today.disciplines ?? .all
        return sports.home(prefs.trackedWorkoutEntries) { entry -> Discipline? in
            switch entry.type {
            case .cycling: .cycling
            case .rockClimbing: sports.shows(.ropeClimbing) ? .ropeClimbing : .bouldering
            default: Discipline(workoutType: entry.type.rawValue)
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AtlasDesign.Space.section) {
            AtlasSection("Workouts this week") {
                if weekUnavailable {
                    Text("Weekly totals unavailable")
                } else if entries.isEmpty {
                    Button(action: onSetupTracking) { AtlasRow("No targets yet", detail: "Choose which workouts to count each week", opens: true) }.buttonStyle(PressStyle())
                } else {
                    VStack(spacing: 0) { ForEach(entries) { row($0) } }
                    Button("Change targets", action: onSetupTracking).buttonStyle(ChipStyle())
                }
            }
            AtlasSection("Food today") {
                Button(action: onNutritionTap) { AtlasRow("Log a meal", detail: food, opens: true) }.buttonStyle(PressStyle())
                    .accessibilityElement(children: .ignore).accessibilityLabel("Food today").accessibilityValue(food).accessibilityHint("Opens meal logging").accessibilityAddTraits(.isButton)
            }
        }
    }

    private func row(_ entry: TrackedWorkoutEntry) -> some View {
        let done = entry.completed(in: weeklyWorkouts, tracked: prefs.trackedWorkoutEntries), total = max(entry.weeklyTarget, 1)
        return AtlasRow(entry.type.displayName, value: "\(done) of \(total)") { EmptyView() }
            .overlay(alignment: .trailing) {
                DotView(picture: .counted(done, of: total, palette: Look.shared.palette)).frame(width: min(CGFloat(total) * 20, 130), height: 16).padding(.trailing, 62)
            }
            .accessibilityElement(children: .ignore).accessibilityLabel(entry.type.displayName).accessibilityValue("\(done) of \(total) weekly sessions complete")
    }

    private var food: String {
        guard !isLoadingNutrition else { return "Loading meals" }
        guard !mealsUnavailable else { return "Totals unavailable" }
        guard !nutritionSummary.logs.isEmpty else { return "No meals yet" }
        let energy = "\(nutritionSummary.totalCalories.formatted())\(nutritionGoals.map { " of \($0.daily_calorie_target.formatted())" } ?? "") kcal"
        let protein = "\(Words.whole(nutritionSummary.totalProteinG))\(nutritionGoals.map { " of \($0.daily_protein_target_g)" } ?? "") g protein"
        return energy + ", " + protein
    }
}

extension DotPicture {
    /// One block of dots for each planned session, filled when it is done.
    static func counted(_ done: Int, of total: Int, palette: DotPalette) -> DotPicture {
        grid(columns: total * 4 - 1, rows: 3, palette: palette) { x, _ in x % 4 == 3 ? nil : Cell(.training, lit: x / 4 < done ? 1 : 0) }
    }
}
