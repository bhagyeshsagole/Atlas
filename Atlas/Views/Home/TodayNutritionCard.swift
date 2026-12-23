import SwiftUI

// MARK: - TodayNutritionCard

struct TodayNutritionCard: View {

    let summary: DailyNutritionSummary
    let goals: NutritionGoals?
    let isLoading: Bool
    let onLogMeal: (() -> Void)?

    var body: some View {
        GlassEffectContainer {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {

                // ── Header ────────────────────────────────────────────
                HStack {
                    Label("Today's Nutrition", systemImage: "fork.knife")
                        .font(Theme.Font.headline)
                        .foregroundStyle(Theme.textPrimary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary.opacity(0.6))
                }

                if isLoading {
                    ProgressView()
                        .tint(Theme.accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Theme.Spacing.sm)
                } else {
                    // ── Calorie range display ─────────────────────────
                    calorieDisplay

                    // ── Protein progress bar ──────────────────────────
                    proteinBar

                    // ── Logged Meals ──────────────────────────────────
                    if !summary.logs.isEmpty {
                        Divider()
                            .background(Theme.textSecondary.opacity(0.15))

                        VStack(spacing: Theme.Spacing.xs) {
                            ForEach(summary.logs.prefix(3)) { log in
                                mealRow(log)
                            }
                            if summary.logs.count > 3 {
                                Text("+\(summary.logs.count - 3) more")
                                    .font(Theme.Font.micro)
                                    .foregroundStyle(Theme.textSecondary)
                                    .frame(maxWidth: .infinity, alignment: .trailing)
                            }
                        }
                    }

                    // ── Log Meal Button (optional) ─────────────────────
                    if let onLogMeal {
                        Button(action: onLogMeal) {
                            Label("Log Meal", systemImage: "plus.circle.fill")
                                .font(Theme.Font.rounded(15, weight: .semibold))
                                .foregroundStyle(Theme.accentSecondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, Theme.Spacing.sm)
                        }
                        .buttonStyle(.glassProminent)
                        .tint(Theme.accent)
                    }
                }
            }
            .padding(Theme.Spacing.md)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
        }
    }

    // MARK: - Calorie Range Display

    private var calorieDisplay: some View {
        let floor  = goals?.calorieFloor ?? 1600
        let target = goals?.daily_calorie_target ?? 2200
        let current = summary.totalCalories
        let color = calorieColor(current: current, floor: floor, ceiling: target)
        let rangeText = "\(floor) to \(target) kcal"

        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(current)")
                    .font(Theme.Font.rounded(28, weight: .bold))
                    .foregroundStyle(color)
                    .contentTransition(.numericText())
                Text("kcal")
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                Text(calorieStatusLabel(current: current, floor: floor, ceiling: target))
                    .font(Theme.Font.micro)
                    .foregroundStyle(color)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(color.opacity(0.12), in: Capsule())
            }
            Text("Goal: \(rangeText)")
                .font(Theme.Font.micro)
                .foregroundStyle(Theme.textSecondary)
        }
    }

    private func calorieColor(current: Int, floor: Int, ceiling: Int) -> Color {
        if current < floor - 100 || current > ceiling + 100 { return Theme.readinessRed }
        if current < floor || current > ceiling              { return Theme.readinessYellow }
        return Theme.readinessGreen
    }

    private func calorieStatusLabel(current: Int, floor: Int, ceiling: Int) -> String {
        if current == 0             { return "No meals" }
        if current < floor          { return "Under" }
        if current > ceiling        { return "Over" }
        return "On track"
    }

    // MARK: - Protein Bar

    private var proteinBar: some View {
        let target   = goals?.daily_protein_target_g ?? 160
        let consumed = Int(summary.totalProteinG)
        let fraction = min(Double(consumed) / Double(target), 1.0)

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(consumed) / \(target)g protein")
                    .font(Theme.Font.rounded(13, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .minimumScaleFactor(0.75)
                    .lineLimit(1)
                Spacer()
                Text("\(Int(fraction * 100))%")
                    .font(Theme.Font.micro)
                    .foregroundStyle(Theme.textSecondary)
            }
            AnimatedProgressBar(
                fraction: fraction,
                colors: [Theme.metricProtein, Theme.metricProtein.opacity(0.7)]
            )
        }
    }

    // MARK: - Meal Row

    private func mealRow(_ log: FoodLog) -> some View {
        HStack(spacing: Theme.Spacing.sm) {
            Text(log.mealTypeLabel)
                .font(Theme.Font.micro)
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, Theme.Spacing.xs)
                .padding(.vertical, 3)
                .background(Capsule().fill(Theme.accent.opacity(0.12)))
                .lineLimit(1)

            Text(log.description)
                .font(Theme.Font.caption)
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer()

            if let cal = log.calories {
                Text("\(cal) kcal")
                    .font(Theme.Font.micro)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - AnimatedProgressBar

private struct AnimatedProgressBar: View {

    let fraction: Double
    let colors: [Color]

    @State private var displayFraction: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Theme.cardBackgroundElevated)
                    .frame(height: 14)
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
                    .frame(width: geo.size.width * max(0.02, displayFraction), height: 14)
            }
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .frame(height: 14)
        .onAppear {
            if reduceMotion {
                displayFraction = fraction
            } else {
                withAnimation(.easeOut(duration: 0.6)) { displayFraction = fraction }
            }
        }
        .onChange(of: fraction) { _, newVal in
            if reduceMotion {
                displayFraction = newVal
            } else {
                withAnimation(.easeOut(duration: 0.4)) { displayFraction = newVal }
            }
        }
    }
}

#Preview {
    ZStack {
        Theme.background.ignoresSafeArea()
        TodayNutritionCard(
            summary: DailyNutritionSummary(
                totalCalories: 1450,
                totalProteinG: 95,
                totalCarbsG: 180,
                totalFatG: 45,
                totalFiberG: 12,
                totalSugarG: 0,
                totalSodiumMg: 0,
                totalSaturatedFatG: 0,
                logs: []
            ),
            goals: nil,
            isLoading: false,
            onLogMeal: nil
        )
        .padding()
    }
}
