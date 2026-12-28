import SwiftUI

/// Food over a week, a month or a year: energy, protein and how the days went.
struct NutritionDetailScreen: View {
    let userId: UUID?
    let vm: ProgressViewModel
    @State private var service = NutritionService.shared
    @State private var trend: NutritionTrend?
    @State private var failed = false
    @State private var isLoading = true
    @State private var period = StatsPeriod.week
    @State private var anchor = Date.now
    @State private var chosen: Int?

    private var wanted: TrainingPeriod { period.trainingPeriod(anchor: anchor) }
    private var shown: NutritionTrend? { trend?.period == wanted ? trend : nil }

    var body: some View {
        let shown = shown, goals = service.goals, logged = shown?.logged ?? []
        AtlasPage {
            if failed { LoadRetry("Couldn’t load meals for this period.") { await load() } }
            if let userId, service.failed.contains(.goals) { LoadRetry("Couldn’t load your food goals.") { await service.loadToday(userId: userId) } }
            TrendLead(period: $period, anchor: $anchor, chosen: $chosen, figure: shown?.average(\.calories).map(Words.whole), note: "kcal a day", sentence: sentence(shown, goals),
                      bars: bars(shown, \.calories) { "\(Words.whole($0)) kcal" + (period == .week ? "" : " a day") }, role: .energy, usual: goal(goals?.daily_calorie_target), name: "Energy over time")
            if let shown, let chosen { days(shown, goals, chosen) }
            if let shown, !logged.isEmpty {
                AtlasSection("Protein") {
                    if let average = shown.average(\.totalProteinG) { Figure(value: "\(Words.whole(average)) g", note: goals.map { "a day, goal \($0.daily_protein_target_g) g" } ?? "a day", isSmall: true) }
                    DotChart(bars: bars(shown, \.totalProteinG) { "\(Words.whole($0)) g" + (period == .week ? "" : " a day") }, role: .protein, usual: goal(goals?.daily_protein_target_g), name: "Protein over time", tallest: 150, chosen: $chosen)
                }
                Facts([.init("Days logged", logged.count.formatted()), .init("Carbs", shown.average(\.totalCarbsG).map { "\(Words.whole($0)) g" }), .init("Fat", shown.average(\.totalFatG).map { "\(Words.whole($0)) g" }),
                       .init("Fiber", shown.average(\.totalFiberG).flatMap { $0 > 0 ? "\(Words.whole($0)) g" : nil })])
                recent(shown)
            }
            if let goals {
                AtlasSection("Your daily goals") {
                    Facts([.init("Energy", "\(goals.daily_calorie_target.formatted()) kcal"), .init("Protein", "\(goals.daily_protein_target_g) g"), .init("Fiber", goals.daily_fiber_target_g.map { "\($0) g" })])
                }
            }
            if let shown, shown.meals.isEmpty, !failed { Button("Log a meal") { AppDeepLinkRouter.shared.pendingAction = .logMeal }.buttonStyle(AtlasActionStyle(emphasis: .primary)) }
            AskRow(vm: vm, account: userId, topic: .nutrition)
        }
        .navigationTitle("Food").navigationBarTitleDisplayMode(.inline)
        .task { if let userId { await service.loadToday(userId: userId) } }
        .task(id: wanted) { await load() }
    }

    private func load() async {
        guard let userId else { return }
        let request = wanted
        (isLoading, failed) = (true, false)
        defer { if request == wanted { isLoading = false } }
        do {
            let value = try await NutritionTrend.load(request, for: userId)
            guard !Task.isCancelled, request == wanted else { return }
            trend = value
        } catch {
            if !error.isCancellation && request == wanted { failed = true }
        }
    }

    /// A thin band just under the goal, so the columns can be read against it.
    private func goal(_ target: Int?) -> ClosedRange<Double>? { target.flatMap { $0 > 0 ? Double($0) * 0.93...Double($0) : nil } }

    private func bars(_ trend: NutritionTrend?, _ value: KeyPath<DailyNutritionSummary, Double>, text: (Double) -> String) -> [DotChart.Bar] {
        guard let trend else { return period.bars(anchor).map { DotChart.Bar(nil, name: TrendWords.bar($0, period), text: "") } }
        return trend.bars(value).map { bar in DotChart.Bar(bar.perDay, name: TrendWords.bar(bar.interval, period), text: bar.perDay.map(text) ?? "") }
    }

    private func sentence(_ trend: NutritionTrend?, _ goals: NutritionGoals?) -> String {
        guard let trend else { return failed ? "This period didn’t load." : isLoading ? "Reading your meals" : "No meals in this period." }
        let days = trend.logged
        guard !days.isEmpty else { return "No meals in this period." }
        guard let goals else { return "The average of \(TrendWords.count(days.count, "day", "days")) with meals." }
        let done = days.filter { trend.status(of: $0.day, goals: goals) == .green }.count
        return "\(done) of \(TrendWords.count(days.count, "logged day", "logged days")) met both goals."
    }

    @ViewBuilder private func days(_ trend: NutritionTrend, _ goals: NutritionGoals?, _ index: Int) -> some View {
        let bars = period.bars(anchor)
        if bars.indices.contains(index) {
            let days = trend.logged.filter { bars[index].covers($0.day) }
            if !days.isEmpty {
                AtlasSection(TrendWords.bar(bars[index], period)) {
                    VStack(spacing: 0) {
                        ForEach(days, id: \.day) { day, summary in
                            AtlasRow(Words.day(day), detail: ["\(Words.whole(summary.totalProteinG)) g protein, \(Words.whole(summary.totalCarbsG)) g carbs, \(Words.whole(summary.totalFatG)) g fat", goals.flatMap { words(trend.status(of: day, goals: $0)) }]
                                .compactMap(\.self).joined(separator: ". "), value: "\(summary.totalCalories.formatted()) kcal")
                        }
                    }
                }
            }
        }
    }

    private func words(_ status: NutritionDayStatus) -> String? {
        switch status {
        case .green: "Both goals met"
        case .yellow: "One goal met"
        case .red: "Neither goal met"
        case .inProgress: "Today so far"
        case .noData: nil
        }
    }

    private func recent(_ trend: NutritionTrend) -> some View {
        let meals = trend.meals.values.joined().sorted { ($0.loggedAtDate ?? .distantPast) > ($1.loggedAtDate ?? .distantPast) }.prefix(10)
        return AtlasSection("Latest meals") {
            VStack(spacing: 0) {
                ForEach(Array(meals)) { meal in
                    AtlasRow(meal.description, detail: [meal.loggedAtDate.map(WorkoutLook.when), meal.protein_g.map { "\(Words.whole($0)) g protein" }].compactMap(\.self).joined(separator: ", "), value: meal.calories.map { "\($0.formatted()) kcal" })
                }
            }
        }
    }
}
