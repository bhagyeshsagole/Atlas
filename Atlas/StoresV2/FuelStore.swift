import Foundation
import Observation

/// Food, drinks, body weight and the energy the athlete uses.
@MainActor @Observable
final class FuelStore {
    private(set) var state = ViewState<[IntakeDay]>.loading
    private(set) var meals: [MealMemory.Item] = []
    private(set) var drinks: [IntakeEntry] = []
    private(set) var weighings: [Weighing] = []
    private(set) var saved: GoalRow?
    /// The share of energy from fat. Atlas stores only energy and protein, so fat and carbohydrate follow from this choice.
    var fatShare: Double { didSet { context.set(fatShare, "fatShare") } }
    private(set) var lastLoaded: Date?

    /// The answer of the server with this device's changes. A copy on the device covers a start without a connection.
    private struct Rows: Codable, Equatable, Sendable {
        var food: [Tables.MealRow] = [], intake: [Tables.IntakeRow] = [], weights: [Tables.WeightRow] = [], days: [Tables.FoodDayRow] = [], goal: GoalRow?
    }
    private var rows = Rows()
    private var measured: [Weighing] = []
    /// What the values on screen were worked out from.
    @ObservationIgnored private var shown: (rows: Rows, measured: [Weighing], calendar: Calendar)?
    private var isOpen = false
    @ObservationIgnored private let cache: DiskCache<Rows>
    private var complete: [DayStamp: Bool] = [:]
    private let context: AthleteContext
    private let history: HistoryStore

    init(_ context: AthleteContext, history: HistoryStore) {
        self.context = context
        self.history = history
        cache = DiskCache("fuel", context)
        fatShare = context.setting("fatShare", 0.3)
    }

    /// The athlete's own daily goal. Nil until they set one, and nothing is invented instead.
    var goal: MacroTargets? {
        saved.map { row in
            let kcal = Double(row.dailyCalorieTarget), fat = kcal * min(max(fatShare, 0.15), 0.6) / 9
            let carbs = max(0, kcal - fat * 9 - Double(row.dailyProteinTargetG) * 4) / 4
            return MacroTargets(kcal: row.dailyCalorieTarget, proteinG: row.dailyProteinTargetG, carbsG: Int(carbs.rounded()), fatG: Int(fat.rounded()))
        }
    }

    /// Every food target with the day it began.
    var targets: [FoodTarget] { context.records.list(.foodTarget) }

    /// The one that counts today. A screen that changes the goal calls `load`, and that is when a new one begins.
    var target: FoodTarget? {
        guard let saved else { return nil }
        let last = targets.max { $0.since < $1.since }
        if let last, last.kcal == saved.dailyCalorieTarget, last.proteinG == saved.dailyProteinTargetG, last.floor == saved.dailyCalorieFloor { return last }
        let day = context.day(context.now())
        return FoodTarget(id: EnduranceStore.linked(context.account, "food-\(day.text)"), since: day, kcal: saved.dailyCalorieTarget, proteinG: saved.dailyProteinTargetG, floor: saved.dailyCalorieFloor)
    }

    /// The server keeps one goal and writes over it, so its first day is kept here. Only after the server answered, because an old copy isn't news.
    private func keepTarget() {
        let all = targets
        guard let target, !all.contains(target) else { return }
        // Atlas saw the first target today and it changes today. It was in force before, so it stays with the days before.
        let today = context.calendar.startOfDay(for: context.now())
        if all.count == 1, let first = all.first, first.id == target.id, let made = rows.goal?.createdAt, made < today, let before = context.calendar.date(byAdding: .day, value: -1, to: today).map(context.day) {
            context.records.save(FoodTarget(id: EnduranceStore.linked(context.account, "food-\(before.text)"), since: before, kcal: first.kcal, proteinG: first.proteinG, floor: first.floor), .foodTarget)
        }
        context.records.save(target, .foodTarget)
    }

    struct GoalRow: Codable, Equatable, Sendable {
        var id: UUID?
        var dailyCalorieTarget: Int, dailyProteinTargetG: Int, dailyCalorieFloor: Int?
        /// A changed target stays in its row, so this is when the person first set one.
        var createdAt: Date?
        enum CodingKeys: String, CodingKey { case id, dailyCalorieTarget = "daily_calorie_target", dailyProteinTargetG = "daily_protein_target_g", dailyCalorieFloor = "daily_calorie_floor", createdAt = "created_at" }
    }
    static let goals = RemoteTable<GoalRow>(name: "nutrition_goals", columns: "id,daily_calorie_target,daily_protein_target_g,daily_calorie_floor,created_at", order: "created_at.desc,id",
                                                   older: "id,daily_calorie_target,daily_protein_target_g,created_at")

    private struct GoalWrite: Codable, Equatable, Sendable {
        var id: UUID, userId: UUID, dailyCalorieTarget: Int, dailyProteinTargetG: Int, isActive = true
        enum CodingKeys: String, CodingKey { case id, userId = "user_id", dailyCalorieTarget = "daily_calorie_target", dailyProteinTargetG = "daily_protein_target_g", isActive = "is_active" }
    }
    private static let goalWrites = RemoteTable<GoalWrite>(name: "nutrition_goals", columns: "id,user_id,daily_calorie_target,daily_protein_target_g,is_active", order: "id")

    /// Runs after the food target was set here, for the pages that still read `NutritionService`.
    @ObservationIgnored var targetSaved: (() -> Void)?

    /// Sets the daily food target, with or without a connection. It counts from today, and older days keep theirs.
    func setTarget(kcal: Int, proteinG: Int) {
        let row = GoalWrite(id: rows.goal?.id ?? EnduranceStore.linked(context.account, "food-goal"), userId: context.account, dailyCalorieTarget: kcal, dailyProteinTargetG: proteinG)
        rows.goal = GoalRow(id: row.id, dailyCalorieTarget: kcal, dailyProteinTargetG: proteinG, dailyCalorieFloor: rows.goal?.dailyCalorieFloor, createdAt: rows.goal?.createdAt ?? context.now())
        context.sync.save(row, in: Self.goalWrites, id: row.id)
        changed()
        keepTarget()
        targetSaved?()
    }

    func load() async {
        await openCache()
        let start = context.sync.mark, since = context.daysAgo(60)
        measured = await context.health.weighings(in: DateInterval(start: since, end: context.now()))
        do {
            await context.sync.settle()
            let backend = context.backend, mine = context.mine
            async let food = backend.rows(Tables.meals, [mine, .atLeast("logged_at", since)])
            async let goals = backend.rows(Self.goals, [mine, .equals("is_active", "true")], limit: 1)
            async let intake = HistoryStore.optional { try await backend.rows(Tables.intake, [mine, .atLeast("logged_at", since)]) }
            async let weights = HistoryStore.optional { try await backend.rows(Tables.weights, [mine]) }
            async let days = HistoryStore.optional { try await backend.rows(Tables.foodDays, [mine]) }
            let found = try await Rows(food: food, intake: intake, weights: weights, days: days, goal: goals.first)
            await take(found, since: start)
            lastLoaded = context.now()
            keepTarget()
        } catch {
            guard let problem = Problem(error) else { return }
            await take(rows, since: start)
            state = state.failing(with: problem, lastUpdated: lastLoaded)
        }
    }

    private func openCache() async {
        guard !isOpen else { return }
        isOpen = true
        guard let saved = await cache.read() else { return }
        lastLoaded = saved.date
        // The file is what was just read, so it isn't written again.
        await take(saved.value, since: 0, keeping: false)
        state = state.value.map { .stale($0, lastUpdated: saved.date) } ?? state
    }

    /// Shows the rows together with the ones that aren't on the server yet.
    private func take(_ found: Rows, since start: Int, keeping: Bool = true) async {
        let sync = context.sync
        var found = found
        found.food = await sync.merged(found.food, "food_logs", since: start) { $0.id }
        found.intake = await sync.merged(found.intake, "intake_logs", since: start) { $0.id }
        found.weights = await sync.merged(found.weights, "body_weights", since: start) { "\($0.day.text)-\($0.source)" }
        found.days = await sync.merged(found.days, "nutrition_days", since: start) { $0.day }
        let goal = found.goal
        found.goal = await sync.merged([found.goal].compactMap(\.self), "nutrition_goals", since: start) { $0.id }.last
        // A target that waits to be sent doesn't have these two.
        if found.goal?.dailyCalorieFloor == nil { found.goal?.dailyCalorieFloor = goal?.dailyCalorieFloor }
        if found.goal?.createdAt == nil { found.goal?.createdAt = goal?.createdAt }
        rows = found
        if let shown, shown.rows == found, shown.measured == measured, shown.calendar == context.calendar {
            // The server knows nothing new, so the values stay and only stop being old.
            state = state.value.map(ViewState.ready) ?? .empty
        } else { publish() }
        if keeping { await cache.write(rows, at: lastLoaded ?? context.now()) }
    }

    /// Only days with a meal. A day without one is unknown, not a fast.
    private func publish() {
        shown = (rows, measured, context.calendar)
        let eaten = Self.items(rows.food)
        if eaten != meals { meals = eaten }
        publishDrinks()
        let calendar = context.calendar
        let typed = rows.weights.filter { $0.source == "manual" }.compactMap { row in row.day.date(calendar: calendar).map { Weighing(day: $0, kg: row.kg) } }
        // The weight the athlete typed wins over the scale's on the same day.
        let typedDays = Set(typed.map(\.day))
        weighings = (typed + measured.filter { !typedDays.contains(calendar.startOfDay(for: $0.day)) }).sorted { $0.day < $1.day }
        complete = Dictionary(rows.days.map { ($0.day, $0.isComplete) }, uniquingKeysWith: { _, new in new })
        saved = rows.goal
        let days = Dictionary(grouping: meals.filter { $0.kcal != nil }) { context.calendar.startOfDay(for: $0.date) }.map { day, items in
            IntakeDay(day: day, kcal: Double(items.compactMap(\.kcal).reduce(0, +)), isComplete: complete[context.day(day)])
        }.sorted { $0.day < $1.day }
        state = days.isEmpty ? .empty : .ready(days)
    }

    private func publishDrinks() {
        drinks = rows.intake.compactMap { row in
            IntakeEntry.Kind(rawValue: row.kind).map { IntakeEntry(id: row.id, kind: $0, amount: row.amount, name: row.name, date: row.loggedAt) }
        }
    }

    /// A drink changes no meal and no weight.
    private func changedDrinks() {
        publishDrinks()
        keep()
    }

    nonisolated static func items(_ rows: [Tables.MealRow]) -> [MealMemory.Item] {
        rows.map {
            MealMemory.Item(id: $0.id, name: $0.description, mealType: $0.mealType, date: $0.loggedAt, kcal: $0.calories, proteinG: $0.proteinG, carbsG: $0.carbsG, fatG: $0.fatG, fiberG: $0.fiberG)
        }
    }

    /// After a change on this device. Without a connection the state keeps saying so.
    private func changed() {
        let isOffline = if case .offline = state { true } else { false }
        publish()
        if isOffline { state = .offline(state.value) }
        keep()
    }

    private func keep() { Task { [cache, rows, date = lastLoaded ?? context.now()] in await cache.write(rows, at: date) } }

    // MARK: - Energy

    /// Energy the athlete uses, from their own food and weight. It needs complete days and regular weighing.
    var expenditure: ViewState<Expenditure> {
        // Weight alone is not enough, and `estimate` says how many days are missing.
        state.then { Expenditure.estimate(intake: $0, weighings: weighings, asOf: context.now(), calendar: context.calendar) }
    }

    var weightTrend: WeightTrend { WeightTrend(weighings, calendar: context.calendar) }

    func setComplete(_ isComplete: Bool, on day: Date) {
        let row = Tables.FoodDayRow(day: context.day(day), isComplete: isComplete, editedAt: context.now())
        rows.days = rows.days.filter { $0.day != row.day } + [row]
        context.sync.save(row, in: Tables.foodDays, id: row.day.text)
        changed()
    }

    /// What today asks for, from the sessions already done.
    var demand: DayDemand {
        let today = history.current.loads.filter { context.calendar.isDate($0.start, inSameDayAs: context.now()) }
        let sports = Set(today.map(\.discipline))
        if sports.contains(.triathlon) || sports.intersection([.swimming, .cycling, .running]).count >= 2 { return .brick }
        if today.contains(where: { [.running, .cycling, .swimming].contains($0.discipline) && $0.minutes >= 90 }) { return .longEndurance }
        if today.contains(where: { $0.discipline == .lifting && $0.isHard }) { return .hardStrength }
        if today.contains(where: { [.bouldering, .ropeClimbing].contains($0.discipline) && $0.isHard }) { return .hardClimbing }
        return today.isEmpty ? .rest : .normal
    }

    /// The goal moved to the training day. The athlete turns this on, because it changes their numbers.
    func targets(for demand: DayDemand, trainingKcal: Double? = nil) -> MacroTargets? {
        goal.map { MacroTargets.forDay($0, demand: demand, trainingKcal: trainingKcal, floor: saved?.dailyCalorieFloor) }
    }

    /// The goal minus what was eaten today. Nil without a goal.
    var remaining: MacroTargets? {
        guard let goal else { return nil }
        let today = meals.filter { context.calendar.isDate($0.date, inSameDayAs: context.now()) }
        func sum(_ value: (MealMemory.Item) -> Double?) -> Int { Int(today.compactMap(value).reduce(0, +).rounded()) }
        return MacroTargets(kcal: goal.kcal - today.compactMap(\.kcal).reduce(0, +), proteinG: goal.proteinG - sum(\.proteinG),
                            carbsG: goal.carbsG - sum(\.carbsG), fatG: goal.fatG - sum(\.fatG))
    }

    // MARK: - Quick entries

    func log(_ kind: IntakeEntry.Kind, amount: Double, name: String? = nil, at date: Date? = nil, id: UUID = UUID()) {
        let row = Tables.IntakeRow(id: id, kind: kind.rawValue, amount: amount, name: name, loggedAt: date ?? context.now(), editedAt: context.now())
        rows.intake.append(row)
        context.sync.save(row, in: Tables.intake, id: row.id)
        changedDrinks()
    }

    func remove(_ entry: IntakeEntry) async throws {
        try await context.sync.delete(from: Tables.intake, id: entry.id, [context.mine, .equals("id", entry.id)])
        rows.intake.removeAll { $0.id == entry.id }
        changedDrinks()
    }

    func logWeight(kg: Double, on day: Date? = nil) {
        let row = Tables.WeightRow(id: UUID(), day: context.day(day ?? context.now()), kg: kg, source: "manual", editedAt: context.now())
        rows.weights = rows.weights.filter { $0.day != row.day || $0.source != row.source } + [row]
        context.sync.save(row, in: Tables.weights, id: "\(row.day.text)-manual")
        changed()
    }

    func total(_ kind: IntakeEntry.Kind, on day: Date? = nil) -> Double {
        drinks.filter { $0.kind == kind && context.calendar.isDate($0.date, inSameDayAs: day ?? context.now()) }.map(\.amount).reduce(0, +)
    }

    /// Nil without caffeine in the last two days.
    func caffeine(at date: Date) -> CaffeineEstimate? {
        let recent = drinks.filter { $0.kind == .caffeine && $0.date <= date && date.timeIntervalSince($0.date) < 48 * 3_600 }
        return recent.isEmpty ? nil : .left(recent, at: date)
    }

    // MARK: - Meals again

    var memory: MealMemory { MealMemory(items: meals) }
    var templates: [MealTemplate] { context.records.list(.mealTemplate).sorted { ($0.isFavorite ? 0 : 1, $0.name) < ($1.isFavorite ? 0 : 1, $1.name) } }
    func save(_ template: MealTemplate) { context.records.save(template, .mealTemplate) }
    func remove(_ template: MealTemplate) { context.records.remove(template.id, .mealTemplate) }

    /// Meals the athlete knows that fit what is left. An empty list means that none fits.
    var ideas: [MealMemory.Frequent] { remaining.map { memory.ideas(remaining: $0, now: context.now()) } ?? [] }

    /// Saves confirmed meals, now or when the connection returns. Each keeps its ID, so nothing is saved twice.
    func save(_ items: [MealMemory.Item]) {
        write(items.map { item in
            .init(id: item.id, userId: context.account, mealType: item.mealType, description: item.name, calories: item.kcal, proteinG: item.proteinG, carbsG: item.carbsG,
                  fatG: item.fatG, fiberG: item.fiberG, loggedAt: item.date)
        })
    }

    /// Saves the meal form without waiting for the server. The draft keeps its IDs, so a second tap can't add a food twice.
    func log(_ draft: MealDraft) {
        let date = draft.date(now: context.now(), calendar: context.calendar), type = NutritionService.normalizedMealType(draft.mealType)
        write(draft.entries.map { entry in
            let item = entry.item, typed = draft.macros
            return .init(id: entry.id, userId: context.account, mealType: type, description: entry.name, calories: item?.calories ?? typed.calories, proteinG: item?.protein_g ?? typed.proteinG,
                         carbsG: item?.carbs_g ?? typed.carbsG, fatG: item?.fat_g ?? typed.fatG, fiberG: item?.fiber_g ?? typed.fiberG, sugarG: item?.sugar_g, sodiumMg: item?.sodium_mg,
                         saturatedFatG: item?.saturated_fat_g, aiAnalysis: item == nil && !draft.note.isEmpty ? draft.note : nil, loggedAt: date)
        })
    }

    /// Runs after meals were saved here, for reminders, search and the pages that still read `NutritionService`.
    @ObservationIgnored var mealsSaved: (([Tables.MealWrite]) -> Void)?

    /// Deletes a meal. One that is still waiting to be sent leaves the queue.
    func remove(meal id: UUID) async throws {
        try await context.sync.delete(from: Tables.meals, id: id, [context.mine, .equals("id", id)])
        rows.food.removeAll { $0.id == id }
        changed()
    }

    private func write(_ meals: [Tables.MealWrite]) {
        guard !meals.isEmpty else { return }
        Speed.begin(.save)
        for meal in meals {
            context.sync.save(meal, in: Tables.mealWrites, id: meal.id)
            Task { await context.health.save(meal) }
        }
        let ids = Set(meals.map(\.id))
        rows.food = rows.food.filter { !ids.contains($0.id) } + meals.map {
            .init(id: $0.id, mealType: $0.mealType, description: $0.description, calories: $0.calories, proteinG: $0.proteinG, carbsG: $0.carbsG, fatG: $0.fatG, fiberG: $0.fiberG, loggedAt: $0.loggedAt)
        }
        changed()
        mealsSaved?(meals)
    }

    func patterns(for vital: DailyVital) -> ViewState<FuelPattern> {
        guard let goal else { return .empty }
        return state.then { FuelPattern.find($0, target: Double(goal.kcal), against: vital, calendar: context.calendar) }
    }
}
