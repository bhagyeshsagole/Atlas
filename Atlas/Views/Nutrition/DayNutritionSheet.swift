import OSLog
import SwiftUI
import Supabase

// MARK: - DayNutritionSheet
// Shows all food logs for a specific past day, with delete support.

struct DayNutritionSheet: View {

    let date: Date
    let userId: UUID
    let goals: NutritionGoals?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.atlasPreviewMode) private var previewMode

    @State private var logs: [FoodLog] = []
    @State private var isLoading = true
    @State private var mealToDelete: FoodLog? = nil
    @State private var showDeleteAlert = false
    @State private var showLogMeal = false

    init(
        date: Date,
        userId: UUID,
        goals: NutritionGoals?,
        previewLogs: [FoodLog]? = nil
    ) {
        self.date = date
        self.userId = userId
        self.goals = goals
        if let previewLogs {
            _logs = State(initialValue: previewLogs)
            _isLoading = State(initialValue: false)
        }
    }

    private var calorieFloor:  Int { goals?.calorieFloor ?? 1600 }
    private var calorieCeiling: Int { goals?.daily_calorie_target ?? 2200 }
    private var proteinTarget:  Int { goals?.daily_protein_target_g ?? 160 }

    private var totalCalories: Int  { logs.compactMap(\.calories).reduce(0, +) }
    private var totalProteinG: Double { logs.compactMap(\.protein_g).reduce(0, +) }

    private var isToday: Bool { Calendar.current.isDateInToday(date) }

    private var dayTitle: String {
        let f = DateFormatter.cached("EEEE, MMM d")
        return f.string(from: date)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.Spacing.lg) {
                    Spacer().frame(height: Theme.Spacing.xs)

                    if isLoading {
                        ProgressView().tint(Theme.accent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, Theme.Spacing.xl)
                    } else {
                        summarySection
                        if logs.isEmpty { emptyState } else { mealListSection }
                    }

                    Spacer().frame(height: Theme.Spacing.xxl)
                }
                .padding(.horizontal, Theme.Spacing.md)
            }
            .atlasBackground()
            .navigationTitle(dayTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Done") { dismiss() }.tint(Theme.accent)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showLogMeal = true
                    } label: {
                        Label("Log Meal", systemImage: "plus")
                    }
                    .buttonStyle(.glass)
                    .tint(Theme.accent)
                }
            }
            .alert("Delete Meal?", isPresented: $showDeleteAlert) {
                Button("Delete", role: .destructive) {
                    guard let log = mealToDelete else { return }
                    Task { await deleteMeal(log) }
                    mealToDelete = nil
                }
                Button("Cancel", role: .cancel) { mealToDelete = nil }
            } message: {
                if let log = mealToDelete {
                    Text("Remove \"\(log.description)\"?")
                }
            }
            .sheet(isPresented: $showLogMeal) {
                MealLogSheet(userId: userId, targetDate: date) {
                    Task { await loadLogs() }
                }
                .presentationBackground(Theme.background)
            }
            .task {
                guard !previewMode else { return }
                await loadLogs()
            }
        }
        .presentationBackground(Theme.background)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    // MARK: - Summary

    private var summarySection: some View {
        let calColor = calorieColor(totalCalories)
        let proFraction = min(totalProteinG / Double(proteinTarget), 1.0)

        return VStack(spacing: Theme.Spacing.sm) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(totalCalories)")
                    .font(Theme.Font.rounded(28, weight: .bold))
                    .foregroundStyle(calColor)
                Text("kcal")
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                Text("Goal: \(calorieFloor)–\(calorieCeiling)")
                    .font(Theme.Font.micro)
                    .foregroundStyle(Theme.textSecondary)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("\(Int(totalProteinG)) / \(proteinTarget)g protein")
                        .font(Theme.Font.rounded(13, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Spacer()
                    Text("\(Int(proFraction * 100))%")
                        .font(Theme.Font.micro)
                        .foregroundStyle(Theme.textSecondary)
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Theme.cardBackgroundElevated).frame(height: 10)
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(LinearGradient(
                                colors: [Theme.metricProtein, Theme.metricProtein.opacity(0.7)],
                                startPoint: .leading, endPoint: .trailing))
                            .frame(width: geo.size.width * max(0.02, proFraction), height: 10)
                    }
                }
                .frame(height: 10)
            }
        }
        .padding(Theme.Spacing.md)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
    }

    private func calorieColor(_ cal: Int) -> Color {
        if cal == 0 { return Theme.textSecondary }
        if cal < calorieFloor - 100 || cal > calorieCeiling + 100 { return Theme.readinessRed }
        if cal < calorieFloor || cal > calorieCeiling { return Theme.readinessYellow }
        return Theme.readinessGreen
    }

    // MARK: - Meal List

    private var mealListSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text("Meals")
                .font(Theme.Font.callout)
                .foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, Theme.Spacing.xs)

            VStack(spacing: Theme.Spacing.xs) {
                ForEach(logs) { log in
                    mealRow(log)
                }
            }
        }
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
                    if let d = log.loggedAtDate {
                        Text(d, style: .time)
                            .font(Theme.Font.micro)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                Text(log.description)
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                macroLine(log)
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
        .background(Theme.textSecondary.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
    }

    @ViewBuilder
    private func macroLine(_ log: FoodLog) -> some View {
        let parts = macroString(log)
        if !parts.isEmpty {
            Text(parts)
                .font(Theme.Font.micro)
                .foregroundStyle(Theme.textSecondary)
        }
    }

    private func macroString(_ log: FoodLog) -> String {
        var parts: [String] = []
        if let c = log.calories { parts.append("\(c) kcal") }
        if let p = log.protein_g { parts.append("\(Int(p))g protein") }
        return parts.joined(separator: " · ")
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "fork.knife")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(Theme.textSecondary)
            Text("No meals logged")
                .font(Theme.Font.headline)
                .foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Theme.Spacing.xl)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
    }

    // MARK: - Data

    private func loadLogs() async {
        isLoading = true
        defer { isLoading = false }

        let cal = Calendar.current
        let startOfDay = cal.startOfDay(for: date)
        let endOfDay   = cal.date(byAdding: .day, value: 1, to: startOfDay) ?? startOfDay

        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        do {
            let rows: [FoodLog] = try await SupabaseService.shared.client
                .from("food_logs")
                .select()
                .eq("user_id", value: userId.atlasId)
                .gte("logged_at", value: f.string(from: startOfDay))
                .lt("logged_at", value: f.string(from: endOfDay))
                .order("logged_at", ascending: true)
                .execute()
                .value
            logs = rows
        } catch {
            AppLogger.nutrition.error("[DayNutrition] load error: \(error)")
        }
    }

    private func deleteMeal(_ log: FoodLog) async {
        do {
            try await SupabaseService.shared.client
                .from("food_logs")
                .delete()
                .eq("id", value: log.id.uuidString.lowercased())
                .execute()
            logs.removeAll { $0.id == log.id }
            // Also refresh shared service if viewing today
            if isToday {
                await NutritionService.shared.loadToday(userId: userId)
            }
        } catch {
            AppLogger.nutrition.error("[DayNutrition] delete error: \(error)")
        }
    }
}
