import SwiftUI

// MARK: - NutritionDashboardView

struct NutritionDashboardView: View {

    let userId: UUID
    var showsCloseButton: Bool = true

    @Environment(\.dismiss) private var dismiss
    @Environment(\.atlasPreviewMode) private var previewMode
    private let service = NutritionService.shared

    @State private var selectedDate: Date = Calendar.current.startOfDay(for: Date())

    @State private var dayLogs: [FoodLog] = []
    @State private var isLoadingDay = false
    @State private var displayedDay: Date?
    @State private var failedDay: Date?
    @State private var dayRequest = UUID()

    private var hasDay: Bool { previewMode || displayedDay == selectedDate }
    @State private var insights = false
    private var stores: AthleteStores? {
        guard let stores = AthleteSession.shared.stores, stores.account == userId, stores.sharing.scope.canEdit else { return nil }
        return stores
    }
    private var hasTargets: Bool { service.goals != nil && stores?.fuel.goal != nil }
    @State private var showMealLog = false
    @State private var showMonthly = false
    @State private var editingLog: FoodLog? = nil
    @State private var editNext: FoodLog?
    @State private var mealPopup: MealGroup? = nil
    @State private var macroPopup: Nutrient? = nil
    @State private var showShareSheet = false

    private let cal = Calendar.current

    init(
        userId: UUID,
        showsCloseButton: Bool = true,
        previewLogs: [FoodLog]? = nil
    ) {
        self.userId = userId
        self.showsCloseButton = showsCloseButton
        if let previewLogs {
            _dayLogs = State(initialValue: previewLogs)
        }
    }

    // MARK: - Body

    var body: some View {
        AtlasPage {
            dayStrip
            if failedDay == selectedDate { LoadRetry("Couldn’t load meals for this day.") { await loadDay() } }
            if service.failed.contains(.goals) { LoadRetry("Couldn’t load nutrition goals.") { await initialLoad() } }
            if hasDay && !dayLogs.isEmpty {
                lead
                mealsList
                if hasTargets {
                    nutrientList
                    insightView
                } else {
                    LoggedNutrients(logs: dayLogs)
                }
            } else if !hasDay, isLoadingDay {
                DotView(picture: .meals([], target: nil, protein: [], proteinTarget: nil, palette: Look.shared.palette)).frame(maxHeight: 120).accessibilityLabel("Loading meals")
            } else if hasDay && failedDay != selectedDate {
                EmptyPicture(picture: .meals([], target: nil, protein: [], proteinTarget: nil, palette: Look.shared.palette),
                             sentence: cal.isDateInToday(selectedDate) ? "Nothing logged yet today." : "Nothing was logged on this day.", action: "Log a meal") { showMealLog = true }
            }
            if let stores { moreFood(stores) }
        }
        .navigationTitle("Food")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsCloseButton { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            ToolbarItemGroup(placement: .topBarTrailing) {
                if !showsCloseButton { Button("Share this day", systemImage: "square.and.arrow.up") { showShareSheet = true }.disabled(!hasDay || dayLogs.isEmpty) }
                Button("Month", systemImage: "calendar") { showMonthly = true }
                Button("Log a meal", systemImage: "plus") { showMealLog = true }
            }
        }
        .task {
            guard !previewMode else { return }
            await initialLoad()
        }
        .onChange(of: selectedDate) { _, _ in
            guard !previewMode else { return }
            Task { await loadDay() }
        }
        .fullScreenCover(isPresented: $showMonthly) {
            MonthlyNutritionView(userId: userId)
                .presentationBackground { AtlasRoom() }
        }
        .fullScreenCover(isPresented: $showShareSheet) {
            NutritionSnapshotPreviewSheet(
                dateLabel:    snapshotDateLabel,
                dateSubtitle: nil,
                calories:     totals.calories,
                calorieGoal:  service.goals?.daily_calorie_target,
                protein:      totals.protein,
                carbs:        totals.carbs,
                fat:          totals.fat,
                fiber:        totals.fiber,
                sugar:        totals.sugar,
                sodium:       totals.sodium,
                scoreValue:   dayLogs.isEmpty || !hasTargets ? nil : blueprintScore.value,
                scoreLabel:   dayLogs.isEmpty || !hasTargets ? nil : blueprintScore.label,
                scoreColor:   dayLogs.isEmpty || !hasTargets ? nil : blueprintScore.color,
                statusPhrases: snapshotPhrases
            )
            .presentationBackground { AtlasRoom() }
        }
        .sheet(isPresented: $insights, onDismiss: { Task { await initialLoad() } }) {
            if let stores {
                NavigationStack {
                    FoodInsights(stores: stores).toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Close") { insights = false } }
                    }
                }
            }
        }
        .sheet(isPresented: $showMealLog) {
            MealLogSheet(userId: userId, targetDate: selectedDate) {
                Task { await loadDay() }
            }
            .presentationBackground { AtlasRoom() }
        }
        .sheet(item: $mealPopup, onDismiss: { if let next = editNext { editNext = nil; editingLog = next } }) { group in mealSheet(group) }
        .sheet(item: $macroPopup) { info in nutrientSheet(info) }
        .sheet(item: $editingLog) { log in
            MealEditSheet(log: log, userId: userId) {
                Task { await initialLoad() }
            }
            .presentationBackground { AtlasRoom() }
        }
    }

    // MARK: - The day

    private var dayStrip: some View {
        HStack(spacing: 0) {
            ForEach(-3...3, id: \.self) { offset in
                let date = cal.date(byAdding: .day, value: offset, to: selectedDate) ?? selectedDate
                dateCell(date, isSelected: offset == 0).frame(maxWidth: .infinity)
            }
        }
        .contentShape(Rectangle())
        // Swipe sideways to change the day.
        .highPriorityGesture(DragGesture(minimumDistance: 24).onEnded { drag in
            guard abs(drag.translation.width) > max(30, abs(drag.translation.height)) else { return }
            shiftDay(drag.translation.width < 0 ? 1 : -1)
        })
    }

    private func dateCell(_ date: Date, isSelected: Bool) -> some View {
        let isFuture = cal.startOfDay(for: date) > cal.startOfDay(for: .now)
        return Button { select(date) } label: {
            VStack(spacing: 2) {
                Text(date, format: .dateTime.weekday(.narrow)).font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
                Text(date, format: .dateTime.day()).font(isSelected ? .title2.weight(.semibold) : .body).monospacedDigit()
                Capsule().fill(isSelected ? AtlasDesign.Ink.primary : .clear).frame(width: 18, height: 3)
            }
            .frame(maxWidth: .infinity, minHeight: 56)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(date.formatted(date: .complete, time: .omitted))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .disabled(isFuture)
    }

    private func shiftDay(_ delta: Int) { if let date = cal.date(byAdding: .day, value: delta, to: selectedDate) { select(date) } }

    private func select(_ date: Date) {
        let day = cal.startOfDay(for: date)
        guard day <= cal.startOfDay(for: .now), day != selectedDate else { return }
        withAnimation(.smooth(duration: 0.25)) { selectedDate = day }
        Haptics.selection()
    }

    @ViewBuilder private var lead: some View {
        let kcal = stores?.fuel.goal?.kcal ?? (hasTargets ? service.goals?.daily_calorie_target : nil)
        let protein = stores?.fuel.goal?.proteinG ?? (hasTargets ? service.goals?.daily_protein_target_g : nil), groups = mealGroups
        PageLead(picture: .meals(groups.map(\.calories), target: kcal, protein: groups.map(\.protein), proteinTarget: protein, palette: Look.shared.palette),
                 meaning: "The upper rows are energy, the lower ones protein. Each meal is a block",
                 figure: Words.whole(Double(totals.calories)), note: kcal.map { "of \(Words.whole(Double($0))) kcal" } ?? "kcal", sentence: left(kcal: kcal, protein: protein), tallest: 120)
    }

    private func left(kcal: Int?, protein: Int?) -> String? {
        guard let kcal else { return nil }
        let energy = kcal - totals.calories, grams = protein.map { $0 - Int(totals.protein.rounded()) } ?? 0
        guard cal.isDateInToday(selectedDate) else { return "\(Int(totals.protein.rounded())) g of protein." }
        let more = grams > 0 ? "\(grams) g of protein to go" : "protein reached"
        return energy >= 0 ? "\(Words.whole(Double(energy))) kcal left, \(more)." : "\(Words.whole(Double(-energy))) kcal over your target, \(more)."
    }

    @ViewBuilder private func moreFood(_ stores: AthleteStores) -> some View {
        Button { insights = true } label: {
            AtlasRow("Food and training", detail: stores.fuel.goal == nil && !service.failed.contains(.goals) ? "Trends, weight and drinks, and where you set your targets" : "Trends, targets, weight and drinks", opens: true)
        }
        .buttonStyle(PressStyle())
    }

    private var totals: MacroTotals { MacroTotals(dayLogs) }

    // MARK: - Nutrients

    private var nutrientList: some View {
        AtlasSection("Nutrients") {
            VStack(spacing: 0) {
                ForEach(nutrients) { one in
                    Button { macroPopup = one } label: { AtlasRow(one.title, detail: one.message, value: "\(one.value) of \(one.limit) \(one.unit)", opens: true) { GoalBar(share: one.share, role: one.role) } }.buttonStyle(PressStyle())
                }
            }
        }
    }

    private var nutrients: [Nutrient] {
        guard let goal = stores?.fuel.goal else { return [] }
        return [
            Nutrient(title: "Protein", amount: totals.protein, target: Double(goal.proteinG), role: .protein),
            Nutrient(title: "Carbs", amount: totals.carbs, target: Double(goal.carbsG), role: .energy),
            Nutrient(title: "Fat", amount: totals.fat, target: Double(goal.fatG), role: .energy, isLimit: true),
            Nutrient(title: "Fiber", amount: totals.fiber, target: Double(service.goals?.daily_fiber_target_g ?? 30), role: .training),
            Nutrient(title: "Sugar", amount: totals.sugar, target: 50, role: .energy, isLimit: true),
            Nutrient(title: "Sodium", amount: totals.sodium, target: 2300, role: .energy, isLimit: true, unit: "mg"),
        ]
    }

    private func nutrientSheet(_ one: Nutrient) -> some View {
        let from = macroContributions(for: one.title)
        return AtlasSheet(one.title) {
            PageLead(picture: .bar(one.share, one.role, dots: 28, rows: 4, palette: Look.shared.palette), meaning: one.message, figure: "\(one.value) \(one.unit)", note: "of \(one.limit) \(one.unit)", sentence: one.message + ".", tallest: 80)
            if !from.rows.isEmpty {
                AtlasSection("Where it came from") {
                    VStack(spacing: 0) { ForEach(from.rows, id: \.id) { AtlasRow($0.description, value: formatContribution($0.value, macro: one.title)) } }
                    if from.more > 0 { Text("And \(from.more) more with smaller amounts.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary) }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: - Meals

    private var sortedLogs: [FoodLog] {
        dayLogs.sorted { ($0.loggedAtDate ?? .distantPast) < ($1.loggedAtDate ?? .distantPast) }
    }

    // MARK: Meals — grouped by meal, macros shown, long-press for detail

    /// Group the day's logs into one row per meal type (Breakfast, Lunch …).
    private var mealGroups: [MealGroup] {
        let grouped = Dictionary(grouping: dayLogs, by: { $0.meal_type })
        return grouped.map { type, logs in
            let sorted = logs.sorted { ($0.loggedAtDate ?? .distantPast) < ($1.loggedAtDate ?? .distantPast) }
            return MealGroup(id: type, label: sorted.first?.mealTypeLabel ?? type.capitalized,
                             date: sorted.first?.loggedAtDate, logs: sorted)
        }
        .sorted { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
    }

    private var mealsList: some View {
        AtlasSection("Meals") {
            VStack(spacing: 0) {
                ForEach(mealGroups) { group in
                    Button { mealPopup = group } label: {
                        AtlasRow(group.label, detail: ([group.date.map(Words.time)] + [group.logs.map(\.description).formatted(.list(type: .and, width: .narrow))]).compactMap(\.self).joined(separator: ", "), value: "\(Words.whole(Double(group.calories))) kcal", opens: true)
                    }
                    .buttonStyle(PressStyle())
                }
            }
        } more: { Button("Log a meal") { showMealLog = true } }
    }

    private func mealSheet(_ group: MealGroup) -> some View {
        AtlasSheet(group.label, subtitle: group.date.map(Words.time)) {
            Facts([.init("Energy", "\(Words.whole(Double(group.calories))) kcal"), .init("Protein", "\(Int(group.protein.rounded())) g"), .init("Carbs", "\(Int(group.carbs.rounded())) g"), .init("Fat", "\(Int(group.fat.rounded())) g")])
            AtlasSection("What you had") {
                VStack(spacing: 0) {
                    ForEach(group.logs) { log in
                        Button {
                            editNext = log
                            mealPopup = nil
                        } label: { AtlasRow(log.description, detail: "Tap to edit", value: log.calories.map { "\(Words.whole(Double($0))) kcal" }, opens: true) }
                        .buttonStyle(PressStyle())
                        if let stores { ThreadButton(stores: stores, owner: userId, anchor: .meal(log.id)) }
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func macroContributions(for macro: String) -> (rows: [(id: UUID, description: String, value: Double)], more: Int) {
        let valued = dayLogs.compactMap { log -> (UUID, String, Double)? in
            let value: Double?
            switch macro {
            case "Protein": value = log.protein_g
            case "Carbs": value = log.carbs_g
            case "Fat": value = log.fat_g
            case "Fiber": value = log.fiber_g
            case "Sugar": value = log.sugar_g
            case "Sodium": value = log.sodium_mg
            default: value = nil
            }
            guard let value, value > 0 else { return nil }
            return (log.id, log.description, value)
        }.sorted { $0.2 > $1.2 }
        return (valued.prefix(4).map { (id: $0.0, description: $0.1, value: $0.2) }, max(0, valued.count - 4))
    }

    private func formatContribution(_ value: Double, macro: String) -> String {
        if macro == "Sodium" { return "\(Int(value.rounded()).formatted()) mg" }
        return value >= 10 ? "\(Int(value.rounded())) g" : String(format: "%.1f g", value)
    }

    // MARK: Insight — score, status phrases, and rotating guidance

    private var daySummaryModel: DailyNutritionSummary {
        let t = totals
        return DailyNutritionSummary(
            totalCalories: t.calories, totalProteinG: t.protein, totalCarbsG: t.carbs,
            totalFatG: t.fat, totalFiberG: t.fiber, totalSugarG: t.sugar,
            totalSodiumMg: t.sodium, totalSaturatedFatG: t.saturatedFat, logs: dayLogs)
    }

    private var blueprintScore: NutritionScoring.MealScore {
        NutritionScoring.mealScore(summary: daySummaryModel, goals: service.goals)
    }

    // Goal helpers
    private var goalCalTarget: Int { service.goals?.daily_calorie_target ?? 2200 }
    private var goalCalFloor: Int  { service.goals?.calorieFloor ?? max(0, goalCalTarget - 200) }
    private var goalProtein: Int   { service.goals?.daily_protein_target_g ?? 160 }
    private var goalFiber: Int     { service.goals?.daily_fiber_target_g ?? 30 }

    /// Day-stable seed so copy varies day-to-day and as meals are logged.
    private var insightSeed: Int {
        (cal.ordinality(of: .day, in: .year, for: selectedDate) ?? 1) + dayLogs.count
    }
    // MARK: Why the score is what it is

    private struct StatusPhrase: Identifiable {
        let id = UUID(); let text: String; let color: Color
    }

    private var statusPhrases: [StatusPhrase] {
        let t = totals
        var out: [StatusPhrase] = []

        if t.calories < goalCalFloor {
            out.append(.init(text: "Less energy than your target", color: Theme.readinessYellow))
        } else if t.calories > goalCalTarget + 200 {
            out.append(.init(text: "More energy than your target", color: Theme.readinessRed))
        } else {
            out.append(.init(text: "Energy on target", color: Theme.readinessGreen))
        }
        out.append(Double(t.protein) < Double(goalProtein) * 0.85 ? .init(text: "Protein below target", color: Theme.readinessYellow) : .init(text: "Protein reached", color: Theme.readinessGreen))
        out.append(t.fiber < Double(goalFiber) * 0.6 ? .init(text: "Little fiber", color: Theme.readinessYellow) : .init(text: "Enough fiber", color: Theme.readinessGreen))
        return out
    }

    private var insightView: some View {
        AtlasSection("How the day looks") {
            HStack(alignment: .center, spacing: 16) {
                Figure(value: "\(blueprintScore.value)", note: "of 100, \(blueprintScore.label.lowercased())", isSmall: true)
                Spacer(minLength: 0)
                GoalBar(share: Double(blueprintScore.value) / 100, role: .energy)
            }
            Text(statusPhrases.enumerated().map { $0 == 0 ? $1.text : $1.text.lowercasedFirst }.formatted(.list(type: .and)) + ".").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
            Text(insightGuidance).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var insightGuidance: AttributedString {
        let md = guidanceMarkdown()
        return (try? AttributedString(markdown: md)) ?? AttributedString(md)
    }

    /// The one thing that would help most for the rest of the day, with foods that change from day to day.
    private func guidanceMarkdown() -> String {
        let t = totals, protein = goalProtein - Int(t.protein.rounded()), energy = goalCalTarget - t.calories, fiber = goalFiber - Int(t.fiber.rounded())
        if protein >= 20 { return "\(loggedFoodNudge())Another **\(protein) g** of protein would reach your target, for example \(sources(proteinPool))." }
        if t.calories < goalCalFloor - 150 { return "There is room for a full meal of about **\(max(0, energy)) kcal**, with \(sources(proteinPool)) and a starchy side." }
        if fiber >= 8 { return "About **\(fiber) g** of fiber is missing. You could add \(sources(fiberPool))." }
        if t.sugar > 50 { return "Sugar is above **50 g** today. Fruit covers a craving with less of it." }
        if t.calories > goalCalTarget + 200 { return "You ate more than your target. One day changes little, so there is nothing to make up for tomorrow." }
        return "Energy, protein and fiber are where you wanted them."
    }

    // Broad, varied vocab (omnivore + veg + vegan) so advice never feels canned.
    private let proteinPool = [
        "chicken", "eggs", "Greek yogurt", "tofu", "tempeh", "lentils", "paneer",
        "cottage cheese", "fish", "edamame", "chickpeas", "a whey scoop", "seitan",
        "turkey", "shrimp", "black beans", "kidney beans", "peanut butter", "dal", "soy milk"
    ]
    private let fiberPool = [
        "beans", "oats", "berries", "apples", "lentils", "broccoli", "spinach",
        "chia seeds", "whole grain bread", "quinoa", "avocado", "carrots", "pears",
        "almonds", "chickpeas", "brown rice", "sweet potato", "flax seeds"
    ]

    /// Picks 3 varied items from a pool, rotating by day so it never repeats.
    private func sources(_ pool: [String]) -> String {
        guard !pool.isEmpty else { return "" }
        var picks: [String] = []
        var seen = Set<Int>()
        var i = insightSeed
        while picks.count < 3 && seen.count < pool.count {
            let idx = i % pool.count
            if seen.insert(idx).inserted { picks.append(pool[idx]) }
            i += 1
        }
        switch picks.count {
        case 1:  return picks[0]
        case 2:  return "\(picks[0]) or \(picks[1])"
        default: return "\(picks[0]), \(picks[1]), or \(picks[2])"
        }
    }

    /// If the user already logged a usable protein source, lead with it.
    private func loggedFoodNudge() -> String {
        let proteinFoods = ["milk", "eggs", "chicken", "paneer", "yogurt", "tofu", "fish",
                            "cheese", "whey", "dal", "lentils", "beans", "peanut butter", "tempeh"]
        let text = dayLogs.map { $0.description.lowercased() }.joined(separator: " ")
        guard let found = proteinFoods.first(where: { text.contains($0) }) else { return "" }
        return "You already had \(found) today. "
    }

    // MARK: - Snapshot helpers

    private var snapshotDateLabel: String {
        let f = DateFormatter.cached("EEE, d MMM yyyy")
        return f.string(from: selectedDate)
    }

    private var snapshotPhrases: [(String, Color)] {
        dayLogs.isEmpty || !hasTargets ? [] : statusPhrases.map { ($0.text, $0.color) }
    }

    // MARK: - Data

    private func initialLoad() async {
        if let fuel = stores?.fuel { await fuel.load() }
        if service.goals == nil || service.failed.contains(.goals) {
            await service.loadToday(userId: userId)
        }
        await loadDay()
    }

    private func loadDay() async {
        let day = selectedDate, request = UUID()
        dayRequest = request
        isLoadingDay = true
        defer { if request == dayRequest { isLoadingDay = false } }
        do {
            let rows = try await service.logs(on: day, userId: userId)
            guard request == dayRequest, !Task.isCancelled else { return }
            displayedDay = day
            dayLogs = rows
            failedDay = nil
        } catch {
            if request == dayRequest, !error.isCancellation { failedDay = day }
        }
    }

}

// MARK: - Supporting types

/// One nutrient against its target. Some are there to reach, others are limits.
private struct Nutrient: Identifiable {
    let title: String, amount: Double, target: Double, role: DotRole
    var isLimit = false
    var unit = "g"
    var id: String { title }
    var share: Double { target > 0 ? amount / target : 0 }
    var value: String { Words.whole(amount.rounded()) }
    var limit: String { Words.whole(target.rounded()) }

    var message: String {
        let gap = target - amount
        if isLimit { return gap >= 0 ? "Under the limit" : "\(Words.whole((-gap).rounded())) \(unit) over the limit" }
        return gap <= target * 0.02 ? "Reached" : "\(Words.whole(gap.rounded())) \(unit) to go"
    }
}

private struct MealGroup: Identifiable {
    let id: String          // meal_type
    let label: String
    let date: Date?
    let logs: [FoodLog]
    var calories: Int { logs.compactMap(\.calories).reduce(0, +) }
    var protein: Double { logs.compactMap(\.protein_g).reduce(0, +) }
    var carbs: Double { logs.compactMap(\.carbs_g).reduce(0, +) }
    var fat: Double { logs.compactMap(\.fat_g).reduce(0, +) }
}

private struct MacroTotals {
    let calories: Int
    let protein: Double
    let carbs: Double
    let fat: Double
    let fiber: Double
    let sugar: Double
    let sodium: Double
    let saturatedFat: Double

    init(_ logs: [FoodLog]) {
        calories     = logs.compactMap(\.calories).reduce(0, +)
        protein      = logs.compactMap(\.protein_g).reduce(0, +)
        carbs        = logs.compactMap(\.carbs_g).reduce(0, +)
        fat          = logs.compactMap(\.fat_g).reduce(0, +)
        fiber        = logs.compactMap(\.fiber_g).reduce(0, +)
        sugar        = logs.compactMap(\.sugar_g).reduce(0, +)
        sodium       = logs.compactMap(\.sodium_mg).reduce(0, +)
        saturatedFat = logs.compactMap(\.saturated_fat_g).reduce(0, +)
    }
}
