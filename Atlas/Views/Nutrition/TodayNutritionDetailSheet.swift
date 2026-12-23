import SwiftUI

// MARK: - TodayNutritionDetailSheet
// Opens when user taps TodayNutritionCard. Shows today's meal history
// with delete support and a Log Meal button at the bottom.

struct TodayNutritionDetailSheet: View {

    let userId: UUID
    var onLogMeal: () -> Void
    private let previewSummary: DailyNutritionSummary?
    private let previewGoals: NutritionGoals?

    // @Observable — accesses inside body are tracked automatically by SwiftUI
    private let service = NutritionService.shared

    @Environment(\.dismiss) private var dismiss

    // Local state for deletion flow
    @State private var mealToDelete: FoodLog? = nil
    @State private var showDeleteAlert = false

    private var summary: DailyNutritionSummary { previewSummary ?? service.todaySummary }
    private var goals: NutritionGoals? { previewGoals ?? service.goals }

    init(
        userId: UUID,
        onLogMeal: @escaping () -> Void,
        previewSummary: DailyNutritionSummary? = nil,
        previewGoals: NutritionGoals? = nil
    ) {
        self.userId = userId
        self.onLogMeal = onLogMeal
        self.previewSummary = previewSummary
        self.previewGoals = previewGoals
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.Spacing.lg) {
                    Spacer().frame(height: Theme.Spacing.xs)

                    // ── Summary card ──────────────────────────────────────
                    summarySection

                    // ── Meal list ─────────────────────────────────────────
                    if summary.logs.isEmpty {
                        emptyState
                    } else {
                        mealListSection
                    }

                    Spacer().frame(height: Theme.Spacing.xxl)
                }
                .padding(.horizontal, Theme.Spacing.md)
            }
            .atlasBackground()
            .navigationTitle("Today's Meals")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Done") { dismiss() }
                        .tint(Theme.accent)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        dismiss()
                        // Brief delay so sheet dismisses before MealLogSheet opens
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            onLogMeal()
                        }
                    } label: {
                        Label("Log Meal", systemImage: "plus")
                    }
                    .buttonStyle(.glass)
                    .tint(Theme.accent)
                }
            }
            .alert(
                "Delete Meal?",
                isPresented: $showDeleteAlert
            ) {
                Button("Delete", role: .destructive) {
                    guard let log = mealToDelete else { return }
                    Task { await deleteMeal(log) }
                    mealToDelete = nil
                }
                Button("Cancel", role: .cancel) { mealToDelete = nil }
            } message: {
                if let log = mealToDelete {
                    Text("Remove \"\(log.description)\"? This cannot be undone.")
                }
            }
        }
        .presentationBackground(Theme.background)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    // MARK: - Summary Section

    private var summarySection: some View {
        VStack(spacing: Theme.Spacing.sm) {
            let calTarget = goals?.daily_calorie_target ?? 2200
            let proTarget = goals?.daily_protein_target_g ?? 160
            let calFraction = min(Double(summary.totalCalories) / Double(calTarget), 1.0)
            let proFraction = min(summary.totalProteinG / Double(proTarget), 1.0)

            macroRow(
                label: "\(summary.totalCalories) / \(calTarget) kcal",
                percent: Int(calFraction * 100),
                fraction: calFraction,
                colors: [Theme.metricCalories, Theme.metricCalories.opacity(0.7)]
            )
            macroRow(
                label: "\(Int(summary.totalProteinG)) / \(proTarget)g protein",
                percent: Int(proFraction * 100),
                fraction: proFraction,
                colors: [Theme.metricProtein, Theme.metricProtein.opacity(0.7)]
            )
        }
        .padding(Theme.Spacing.md)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
    }

    private func macroRow(label: String, percent: Int, fraction: Double, colors: [Color]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(label)
                    .font(Theme.Font.rounded(13, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .minimumScaleFactor(0.75)
                    .lineLimit(1)
                Spacer()
                Text("\(percent)%")
                    .font(Theme.Font.micro)
                    .foregroundStyle(Theme.textSecondary)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Theme.cardBackgroundElevated)
                        .frame(height: 14)
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
                        .frame(width: geo.size.width * max(0.02, fraction), height: 14)
                }
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .frame(height: 14)
        }
    }

    // MARK: - Meal List

    private var mealListSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text("Logged Meals")
                .font(Theme.Font.callout)
                .foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, Theme.Spacing.xs)

            VStack(spacing: Theme.Spacing.xs) {
                ForEach(summary.logs) { log in
                    mealRow(log)
                }
            }
        }
    }

    private func macroSummary(for log: FoodLog) -> String? {
        guard let cal = log.calories else { return nil }
        var parts = ["\(cal) kcal"]
        if let p = log.protein_g { parts.append("\(Int(p))g protein") }
        return parts.joined(separator: " · ")
    }

    private func mealRow(_ log: FoodLog) -> some View {
        HStack(spacing: Theme.Spacing.sm) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(log.mealTypeLabel)
                        .font(Theme.Font.micro)
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, Theme.Spacing.xs)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Theme.accent.opacity(0.12)))
                        .lineLimit(1)

                    if let date = log.loggedAtDate {
                        Text(date, style: .time)
                            .font(Theme.Font.micro)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                Text(log.description)
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)

                if let summary = macroSummary(for: log) {
                    Text(summary)
                        .font(Theme.Font.micro)
                        .foregroundStyle(Theme.textSecondary)
                }
            }

            Spacer()

            Button {
                mealToDelete = log
                showDeleteAlert = true
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 14))
                    .foregroundStyle(.red.opacity(0.7))
            }
            .buttonStyle(.plain)
        }
        .padding(Theme.Spacing.md)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                .fill(Theme.textSecondary.opacity(0.06))
        )
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "fork.knife")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(Theme.textSecondary)
            Text("No meals logged today")
                .font(Theme.Font.headline)
                .foregroundStyle(Theme.textSecondary)
            Text("Tap + to log your first meal.")
                .font(Theme.Font.caption)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Theme.Spacing.xl)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
    }

    // MARK: - Delete

    private func deleteMeal(_ log: FoodLog) async {
        await NutritionService.shared.deleteMeal(id: log.id, userId: userId)
    }
}
