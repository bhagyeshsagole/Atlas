import SwiftUI

// MARK: - MealScoreDetailView
// Full-day nutrition analysis opened by tapping the Meal Score card.

struct MealScoreDetailView: View {

    let summary: DailyNutritionSummary
    let goals: NutritionGoals?

    @Environment(\.dismiss) private var dismiss

    @State private var showCopiedTotals   = false
    @State private var showCopiedTomorrow = false

    private var score: NutritionScoring.MealScore {
        NutritionScoring.mealScore(summary: summary, goals: goals)
    }

    private var checks: [NutritionScoring.NutritionCheck] {
        NutritionScoring.nutritionChecks(summary: summary, goals: goals)
    }

    private var offenders: [String] {
        NutritionScoring.topOffenders(summary: summary, goals: goals)
    }

    private var daySummary: NutritionScoring.DaySummary {
        NutritionScoring.daySummary(summary: summary, goals: goals)
    }

    private var calTarget: Int   { goals?.daily_calorie_target ?? 2200 }
    private var calFloor: Int    { goals?.calorieFloor ?? (calTarget - 200) }
    private var proTarget: Int   { goals?.daily_protein_target_g ?? 160 }
    private var fiberTarget: Int { goals?.daily_fiber_target_g ?? 30 }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.Spacing.lg) {
                    Spacer().frame(height: Theme.Spacing.xs)

                    if summary.logs.isEmpty {
                        Text("No meals logged.")
                    } else if goals == nil {
                        LoggedNutrients(logs: summary.logs)
                        Text("Set your nutrition goals in Settings to compare them with these meals.")
                    } else {
                        scoreHeroSection

                        daySummarySection

                        macrosSection

                        if summary.totalSodiumMg > 0 || summary.totalSaturatedFatG > 0 {
                            extraNutrientsSection
                        }

                        dailyGoalsSection

                        nutritionChecksSection

                        nextMealSection

                        if !offenders.isEmpty {
                            topContributorsSection
                        }

                    }
                    if !summary.logs.isEmpty { dailyLogEndingSection }

                    Spacer().frame(height: 40)
                }
                .padding(.horizontal, Theme.Spacing.md)
            }
            .atlasBackground()
            .navigationTitle("Day Analysis")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Done") { dismiss() }
                        .tint(Theme.accent)
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    // MARK: - Score Hero

    private var scoreHeroSection: some View {
        GlassEffectContainer {
            HStack(spacing: Theme.Spacing.lg) {
                ZStack {
                    Circle()
                        .stroke(Theme.textSecondary.opacity(0.12), lineWidth: 7)
                        .frame(width: 80, height: 80)
                    Circle()
                        .trim(from: 0, to: CGFloat(score.value) / 100)
                        .stroke(
                            LinearGradient(colors: [score.color, score.color.opacity(0.6)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                            style: StrokeStyle(lineWidth: 7, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .frame(width: 80, height: 80)
                    VStack(spacing: 1) {
                        Text("\(score.value)")
                            .font(Theme.Font.rounded(26, weight: .bold))
                            .foregroundStyle(score.color)
                            .monospacedDigit()
                        Text("/ 100")
                            .font(Theme.Font.rounded(9, weight: .medium))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text(score.label)
                        .font(Theme.Font.rounded(22, weight: .bold))
                        .foregroundStyle(Theme.textPrimary)
                    Text(score.suggestion)
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(3)
                    Text(todayDateString)
                        .font(Theme.Font.micro)
                        .foregroundStyle(Theme.textSecondary)
                }

                Spacer()
            }
            .padding(Theme.Spacing.md)
            .atlasCard()
        }
    }

    // MARK: - Day Summary (wins / misses)

    private var daySummarySection: some View {
        let hasContent = !daySummary.wins.isEmpty || !daySummary.misses.isEmpty
        guard summary.totalCalories > 0, hasContent else { return AnyView(EmptyView()) }

        return AnyView(
            analysisSectionCard(title: "DAY SUMMARY") {
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    if !daySummary.wins.isEmpty {
                        ForEach(daySummary.wins, id: \.self) { win in
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: "checkmark")
                                    .font(Theme.Font.rounded(11, weight: .bold))
                                    .foregroundStyle(Theme.readinessGreen)
                                    .frame(width: 16)
                                    .padding(.top, 1)
                                Text(win)
                                    .font(Theme.Font.caption)
                                    .foregroundStyle(Theme.textPrimary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }

                    if !daySummary.wins.isEmpty && !daySummary.misses.isEmpty {
                        thinDivider.padding(.vertical, 2)
                    }

                    if !daySummary.misses.isEmpty {
                        ForEach(daySummary.misses, id: \.self) { miss in
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: "xmark")
                                    .font(Theme.Font.rounded(11, weight: .bold))
                                    .foregroundStyle(Theme.readinessRed)
                                    .frame(width: 16)
                                    .padding(.top, 1)
                                Text(miss)
                                    .font(Theme.Font.caption)
                                    .foregroundStyle(Theme.textPrimary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }
        )
    }

    // MARK: - Macros Section

    private var macrosSection: some View {
        analysisSectionCard(title: "MACROS") {
            let carbsTarget = Int(Double(calTarget) * 0.4 / 4)
            let fatTarget   = Int(Double(calTarget) * 0.3 / 9)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: Theme.Spacing.sm) {
                macroTile(
                    value: "\(summary.totalCalories)",
                    unit: "kcal",
                    label: "Calories",
                    color: Theme.metricCalories,
                    fraction: min(Double(summary.totalCalories) / Double(max(calTarget, 1)), 1.2)
                )
                macroTile(
                    value: "\(Int(summary.totalProteinG))",
                    unit: "g",
                    label: "Protein",
                    color: Theme.metricProtein,
                    fraction: min(summary.totalProteinG / Double(max(proTarget, 1)), 1.2)
                )
                macroTile(
                    value: "\(Int(summary.totalCarbsG))",
                    unit: "g",
                    label: "Carbs",
                    color: Theme.metricCarbs,
                    fraction: min(summary.totalCarbsG / Double(max(carbsTarget, 1)), 1.2)
                )
                macroTile(
                    value: "\(Int(summary.totalFatG))",
                    unit: "g",
                    label: "Fat",
                    color: Theme.metricFat,
                    fraction: min(summary.totalFatG / Double(max(fatTarget, 1)), 1.2)
                )
                if summary.totalFiberG > 0 {
                    macroTile(
                        value: "\(Int(summary.totalFiberG))",
                        unit: "g",
                        label: "Fiber",
                        color: Theme.readinessGreen,
                        fraction: min(summary.totalFiberG / Double(max(fiberTarget, 1)), 1.2)
                    )
                }
                if summary.totalSugarG > 0 {
                    macroTile(
                        value: "\(Int(summary.totalSugarG))",
                        unit: "g",
                        label: "Sugar",
                        color: Theme.readinessYellow,
                        fraction: min(summary.totalSugarG / 25.0, 1.2)
                    )
                }
            }
        }
    }

    private func macroTile(value: String, unit: String, label: String, color: Color, fraction: Double) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(Theme.Font.rounded(24, weight: .bold))
                    .foregroundStyle(fraction > 1.05 ? Theme.readinessRed : color)
                    .monospacedDigit()
                Text(unit)
                    .font(Theme.Font.micro)
                    .foregroundStyle(Theme.textSecondary)
            }
            Text(label)
                .font(Theme.Font.micro)
                .foregroundStyle(Theme.textSecondary)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(Theme.textSecondary.opacity(0.10))
                        .frame(height: 4)
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(fraction > 1.05 ? Theme.readinessRed : color)
                        .frame(width: max(3, geo.size.width * min(fraction, 1.0)), height: 4)
                }
            }
            .frame(height: 4)
        }
        .padding(Theme.Spacing.sm)
        .background(color.opacity(0.06), in: RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous))
    }

    // MARK: - Extra Nutrients Section (sodium, saturated fat)

    private var extraNutrientsSection: some View {
        analysisSectionCard(title: "FATS & SODIUM") {
            HStack(spacing: Theme.Spacing.sm) {
                if summary.totalSaturatedFatG > 0 {
                    let satCap = Double(calTarget) * 0.10 / 9.0
                    macroTile(
                        value: "\(Int(summary.totalSaturatedFatG))",
                        unit: "g",
                        label: "Saturated Fat",
                        color: Theme.metricFat,
                        fraction: summary.totalSaturatedFatG / max(satCap, 1)
                    )
                }
                if summary.totalSodiumMg > 0 {
                    macroTile(
                        value: "\(Int(summary.totalSodiumMg))",
                        unit: "mg",
                        label: "Sodium",
                        color: Theme.readinessYellow,
                        fraction: summary.totalSodiumMg / 2300.0
                    )
                }
                Spacer()
            }
        }
    }

    // MARK: - Daily Goals Section

    private var dailyGoalsSection: some View {
        analysisSectionCard(title: "DAILY GOALS") {
            VStack(spacing: Theme.Spacing.sm) {
                goalRow(
                    label: "Calories",
                    current: summary.totalCalories,
                    target: calTarget,
                    unit: "kcal",
                    isOver: summary.totalCalories > calTarget
                )

                thinDivider

                goalRow(
                    label: "Protein",
                    current: Int(summary.totalProteinG),
                    target: proTarget,
                    unit: "g",
                    isOver: false
                )

                if let tomorrowLabel = NutritionScoring.tomorrowTargetLabel(summary: summary, goals: goals),
                   let tomorrowKcal  = NutritionScoring.tomorrowTarget(summary: summary, goals: goals) {
                    thinDivider
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Tomorrow's suggested target")
                                .font(Theme.Font.caption)
                                .foregroundStyle(Theme.textSecondary)
                            Text(tomorrowLabel)
                                .font(Theme.Font.micro)
                                .foregroundStyle(Theme.textSecondary)
                        }
                        Spacer()
                        Button {
                            UIPasteboard.general.string = "\(tomorrowKcal) kcal"
                            withAnimation(.easeOut(duration: 0.2)) { showCopiedTomorrow = true }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                                withAnimation(.easeIn(duration: 0.2)) { showCopiedTomorrow = false }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: showCopiedTomorrow ? "checkmark" : "doc.on.doc")
                                    .font(Theme.Font.rounded(11, weight: .medium))
                                Text(showCopiedTomorrow ? "Copied" : "\(tomorrowKcal) kcal")
                                    .font(Theme.Font.rounded(13, weight: .semibold))
                                    .monospacedDigit()
                            }
                            .foregroundStyle(showCopiedTomorrow ? Theme.readinessGreen : Theme.accent)
                            .animation(.easeInOut(duration: 0.18), value: showCopiedTomorrow)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func goalRow(label: String, current: Int, target: Int, unit: String, isOver: Bool) -> some View {
        let diff = current - target
        let diffText: String
        let diffColor: Color
        if diff > 0 {
            diffText = "+\(diff)\(unit) over"
            diffColor = isOver ? Theme.readinessRed : Theme.readinessGreen
        } else if diff < 0 {
            diffText = "\(abs(diff))\(unit) to go"
            diffColor = Theme.readinessYellow
        } else {
            diffText = "exactly on target"
            diffColor = Theme.readinessGreen
        }

        return HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(label)
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.textPrimary)
                Text(diffText)
                    .font(Theme.Font.micro)
                    .foregroundStyle(diffColor)
            }
            Spacer()
            Text("\(current) / \(target)\(unit)")
                .font(Theme.Font.rounded(13, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .monospacedDigit()
        }
    }

    // MARK: - Nutrition Checks Section

    private var nutritionChecksSection: some View {
        analysisSectionCard(title: "NUTRITION CHECK") {
            VStack(spacing: Theme.Spacing.xs) {
                ForEach(checks.indices, id: \.self) { i in
                    checkRow(checks[i])
                    if i < checks.count - 1 { thinDivider }
                }
                if checks.isEmpty {
                    Text("Log more meals to see your nutrition check.")
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
        }
    }

    private func checkRow(_ check: NutritionScoring.NutritionCheck) -> some View {
        HStack(spacing: Theme.Spacing.sm) {
            statusDot(check.status)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
                Text(check.label)
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.textPrimary)
                Text(check.detail)
                    .font(Theme.Font.micro)
                    .foregroundStyle(Theme.textSecondary)
            }

            Spacer()

            statusBadge(check.status)
        }
    }

    private func statusDot(_ status: NutritionScoring.CheckStatus) -> some View {
        Circle()
            .fill(statusColor(status))
            .frame(width: 8, height: 8)
    }

    private func statusBadge(_ status: NutritionScoring.CheckStatus) -> some View {
        let (text, color) = statusTextColor(status)
        return Text(text)
            .font(Theme.Font.rounded(10, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(color.opacity(0.12), in: Capsule())
    }

    private func statusColor(_ status: NutritionScoring.CheckStatus) -> Color {
        switch status {
        case .good:  return Theme.readinessGreen
        case .watch: return Theme.readinessYellow
        case .high:  return Theme.readinessRed
        case .low:   return Theme.readinessYellow
        }
    }

    private func statusTextColor(_ status: NutritionScoring.CheckStatus) -> (String, Color) {
        switch status {
        case .good:  return ("Good",  Theme.readinessGreen)
        case .watch: return ("Watch", Theme.readinessYellow)
        case .high:  return ("High",  Theme.readinessRed)
        case .low:   return ("Low",   Theme.readinessYellow)
        }
    }

    // MARK: - Next Meal Section

    private var nextMealSection: some View {
        analysisSectionCard(title: "NEXT MEAL") {
            HStack(alignment: .top, spacing: Theme.Spacing.sm) {
                Image(systemName: "fork.knife")
                    .font(Theme.Font.rounded(13, weight: .medium))
                    .foregroundStyle(Theme.accent)
                    .padding(.top, 1)
                Text(NutritionScoring.nextMealIdea(summary: summary, goals: goals))
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Top Contributors

    private var topContributorsSection: some View {
        analysisSectionCard(title: "TOP CONTRIBUTORS") {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                ForEach(offenders, id: \.self) { item in
                    HStack(spacing: Theme.Spacing.sm) {
                        Circle()
                            .fill(Theme.readinessRed.opacity(0.7))
                            .frame(width: 5, height: 5)
                        Text(item)
                            .font(Theme.Font.caption)
                            .foregroundStyle(Theme.textPrimary)
                    }
                }
            }
        }
    }

    // MARK: - Daily Log Ending

    private var dailyLogEndingSection: some View {
        GlassEffectContainer {
            VStack(spacing: Theme.Spacing.sm) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(logEndingDateString)
                            .font(Theme.Font.rounded(15, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                        Text("\(summary.totalCalories) kcal · \(Int(summary.totalProteinG))g protein · \(Int(summary.totalCarbsG))g carbs · \(Int(summary.totalFatG))g fat")
                            .font(Theme.Font.micro)
                            .foregroundStyle(Theme.textSecondary)
                            .monospacedDigit()
                    }
                    Spacer()
                    Button {
                        let text = "Today: \(summary.totalCalories) kcal, \(Int(summary.totalProteinG))g protein, \(Int(summary.totalCarbsG))g carbs, \(Int(summary.totalFatG))g fat"
                        UIPasteboard.general.string = text
                        withAnimation(.easeOut(duration: 0.2)) { showCopiedTotals = true }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                            withAnimation(.easeIn(duration: 0.2)) { showCopiedTotals = false }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: showCopiedTotals ? "checkmark" : "doc.on.doc")
                                .font(Theme.Font.rounded(11, weight: .medium))
                            Text(showCopiedTotals ? "Copied!" : "Copy")
                                .font(Theme.Font.caption)
                        }
                        .foregroundStyle(showCopiedTotals ? Theme.readinessGreen : Theme.accent)
                        .animation(.easeInOut(duration: 0.18), value: showCopiedTotals)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Theme.accent.opacity(0.10), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.Spacing.md)
            .atlasCard()
        }
    }

    // MARK: - Section Card Builder

    private func analysisSectionCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        GlassEffectContainer {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                Text(title)
                    .font(Theme.Font.micro)
                    .foregroundStyle(Theme.textSecondary)
                content()
            }
            .padding(Theme.Spacing.md)
            .atlasCard()
        }
    }

    private var thinDivider: some View {
        Divider().background(Theme.textSecondary.opacity(0.10))
    }

    // MARK: - Date Helpers

    private var todayDateString: String {
        let f = DateFormatter.cached("EEEE, d MMM yyyy")
        return f.string(from: Date())
    }

    private var logEndingDateString: String {
        let f = DateFormatter.cached("MMMM d, yyyy")
        return f.string(from: Date())
    }
}

#Preview {
    MealScoreDetailView(
        summary: DailyNutritionSummary(
            totalCalories: 2848, totalProteinG: 214, totalCarbsG: 240,
            totalFatG: 123, totalFiberG: 39, totalSugarG: 70, totalSodiumMg: 6200,
            totalSaturatedFatG: 44,
            logs: []
        ),
        goals: nil
    )
    .environment(AuthViewModel())
}
