import SwiftUI

// MARK: - HomeSnapshotCard

struct HomeSnapshotCard: View {

    let weeklyWorkouts: [WorkoutRow]
    let userId: UUID
    let nutritionGoals: NutritionGoals?
    let onSetupTracking: () -> Void

    // Nutrition
    let nutritionSummary: DailyNutritionSummary
    let isLoadingNutrition: Bool
    let onNutritionTap: () -> Void

    @Environment(UserPreferences.self) private var prefs

    private func completedThisWeek(for type: WorkoutTrackType) -> Int {
        weeklyWorkouts.filter { $0.workout_type == type.rawValue }.count
    }

    var body: some View {
        GlassEffectContainer {
            VStack(spacing: 0) {
                thisWeekSection
                    .padding(Theme.Spacing.md)

                snapDivider

                Button(action: onNutritionTap) {
                    nutritionRow
                        .padding(Theme.Spacing.md)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Nutrition today")
                .accessibilityValue(nutritionAccessibilityValue)
                .accessibilityHint("Opens meal logging")
            }
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
        }
    }

    // MARK: - This Week Section

    @ViewBuilder
    private var thisWeekSection: some View {
        let entries = prefs.trackedWorkoutEntries

        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            HStack {
                Text("THIS WEEK")
                    .font(Theme.Font.micro)
                    .foregroundStyle(Theme.textSecondary)

                Spacer()

                Button(action: onSetupTracking) {
                    HStack(spacing: 3) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 10, weight: .semibold))
                        Text("Edit")
                            .font(Theme.Font.micro)
                    }
                    .foregroundStyle(Theme.accent)
                }
                .buttonStyle(.plain)
            }

            if entries.isEmpty {
                Button(action: onSetupTracking) {
                    HStack(spacing: Theme.Spacing.sm) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("No workout types tracked")
                                .font(Theme.Font.rounded(14, weight: .semibold))
                                .foregroundStyle(Theme.textPrimary)
                            Text("Tap Edit to choose what to track")
                                .font(Theme.Font.micro)
                                .foregroundStyle(Theme.textSecondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.accent)
                    }
                }
                .buttonStyle(.plain)
            } else {
                VStack(spacing: 10) {
                    ForEach(entries) { entry in
                        weekRow(entry: entry)
                    }
                }
            }
        }
    }

    private func weekRow(entry: TrackedWorkoutEntry) -> some View {
        let completed = completedThisWeek(for: entry.type)
        let total     = entry.weeklyTarget
        let fraction  = total > 0 ? Double(min(completed, total)) / Double(total) : 0.0
        let done      = completed >= total && total > 0
        let color     = entry.type.color

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: Theme.Spacing.sm) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(color.opacity(0.15))
                        .frame(width: 28, height: 28)
                    Image(systemName: entry.type.icon)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(color)
                }

                Text(entry.type.displayName)
                    .font(Theme.Font.rounded(14, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                Spacer(minLength: Theme.Spacing.xs)

                let blockSize: CGFloat = total > 5 ? 18 : 22
                HStack(spacing: total > 5 ? 4 : 5) {
                    ForEach(0..<max(total, 1), id: \.self) { i in
                        SnapSessionBlock(filled: i < completed, color: color, size: blockSize)
                    }
                }

                Text("\(completed)/\(total)")
                    .font(Theme.Font.caption)
                    .foregroundStyle(done ? color : Theme.textSecondary)
                    .monospacedDigit()
                    .frame(width: 32, alignment: .trailing)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Theme.textSecondary.opacity(0.1))
                        .frame(height: 3)
                    RoundedRectangle(cornerRadius: 3)
                        .fill(LinearGradient(colors: [color, color.opacity(0.7)], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(4, geo.size.width * fraction), height: 3)
                        .animation(.spring(response: 0.5, dampingFraction: 0.75), value: fraction)
                }
            }
            .frame(height: 3)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.type.displayName)
        .accessibilityValue("\(completed) of \(total) weekly sessions complete")
    }

    // MARK: - Nutrition

    private var nutritionRow: some View {
        let floor   = nutritionGoals?.calorieFloor ?? 1600
        let ceiling = nutritionGoals?.daily_calorie_target ?? 2200
        let calories = nutritionSummary.totalCalories
        let color = snapCalorieColor(current: calories, floor: floor, ceiling: ceiling)

        let proteinTarget   = nutritionGoals?.daily_protein_target_g ?? 160
        let proteinConsumed = Int(nutritionSummary.totalProteinG)
        let proteinFraction = min(Double(proteinConsumed) / Double(max(proteinTarget, 1)), 1.0)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 0) {
                HStack(spacing: 5) {
                    Image(systemName: "fork.knife")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                    Text("NUTRITION")
                        .font(Theme.Font.micro)
                        .foregroundStyle(Theme.textSecondary)
                }

                Spacer()

                if isLoadingNutrition {
                    ProgressView().scaleEffect(0.7).tint(Theme.accent)
                } else {
                    HStack(spacing: 6) {
                        Text("\(calories) kcal")
                            .font(Theme.Font.rounded(15, weight: .semibold))
                            .foregroundStyle(color)
                        Text(snapCalorieLabel(current: calories, floor: floor, ceiling: ceiling))
                            .font(Theme.Font.micro)
                            .foregroundStyle(color)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(color.opacity(0.12), in: Capsule())
                    }
                }

                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary.opacity(0.45))
                    .padding(.leading, 6)
            }

            if !isLoadingNutrition {
                HStack(spacing: 8) {
                    Text("\(proteinConsumed)/\(proteinTarget)g protein")
                        .font(Theme.Font.micro)
                        .foregroundStyle(Theme.textSecondary)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Theme.textSecondary.opacity(0.1))
                                .frame(height: 4)
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Theme.metricProtein)
                                .frame(width: max(4, geo.size.width * proteinFraction), height: 4)
                        }
                    }
                    .frame(height: 4)
                }
            }
        }
    }

    // MARK: - Helpers

    private var snapDivider: some View {
        Divider().background(Theme.textSecondary.opacity(0.12))
    }

    private var nutritionAccessibilityValue: String {
        guard !isLoadingNutrition else { return "Loading" }
        let calories = nutritionSummary.totalCalories
        let protein = Int(nutritionSummary.totalProteinG)
        let target = nutritionGoals?.daily_protein_target_g ?? 160
        return "\(calories) calories, \(protein) of \(target) grams protein"
    }

    private func snapCalorieColor(current: Int, floor: Int, ceiling: Int) -> Color {
        if current < floor - 100 || current > ceiling + 100 { return Theme.readinessRed }
        if current < floor || current > ceiling              { return Color(hex: "FF9F0A") }
        return Theme.readinessGreen
    }

    private func snapCalorieLabel(current: Int, floor: Int, ceiling: Int) -> String {
        if current == 0      { return "No meals" }
        if current < floor   { return "Under" }
        if current > ceiling { return "Over" }
        return "On track"
    }

}

// MARK: - SnapSessionBlock

private struct SnapSessionBlock: View {
    let filled: Bool
    let color: Color
    var size: CGFloat = 22

    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(filled ? color : Theme.textSecondary.opacity(0.15))
                .frame(width: size, height: size)
            if filled {
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.41, weight: .bold))
                    .foregroundStyle(Theme.background)
                    .scaleEffect(appeared ? 1.0 : 0.5)
                    .opacity(appeared ? 1 : 0)
            }
        }
        .scaleEffect(filled && !appeared ? 0.88 : 1.0)
        .onAppear {
            if filled { appeared = true }
        }
        .onChange(of: filled) { _, newValue in
            if newValue {
                if reduceMotion {
                    appeared = true
                } else {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.65)) { appeared = true }
                    Haptics.light()
                }
            } else {
                appeared = false
            }
        }
    }
}
