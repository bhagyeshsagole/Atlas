import Foundation

/// What is known about one day, small enough to keep every day on the phone. The shape follows from it.
struct DayFacts: Codable, Equatable, Sendable {
    let day: DayStamp
    /// Where the day happened. A meal stays on its day when the person flies home.
    var zone: String
    var sleepHours: Double?
    /// The person typed the hours and can take them back.
    var isSleepTyped = false
    var sleepNeed: Double
    var tracksFood: Bool
    var kcal: Double?
    var proteinG: Double?
    var target: FoodTarget?
    var isTargetAssumed = false
    /// Sessions the person wanted in a week at that time.
    var weeklyTarget: Int
    var isSick = false
    /// Sick, injured or on vacation.
    var mustRest = false
    var goal = DayShape.Input.Goal.invitation
    var body: BodyResponse?

    /// `sessions` counts them by the start of their day.
    func input(at date: Date, sessions: [Date: Int], calendar: Calendar) -> DayShape.Input {
        var input = DayShape.Input(day: date, sleepHours: sleepHours, sleepNeed: sleepNeed, tracksFood: tracksFood, kcal: kcal, proteinG: proteinG, target: target, isTargetAssumed: isTargetAssumed)
        input.training = .of(date, counts: sessions, target: weeklyTarget, mustRest: mustRest, calendar: calendar)
        input.goal = goal
        input.isSick = isSick
        input.body = body.map(ViewState.ready) ?? .empty
        return input
    }
}

/// A copy of everything the days are made of, so they can be worked out away from the screen.
struct DaySources: Equatable, Sendable {
    var calendar: Calendar
    var now: Date
    var readings: [Reading] = []
    var sleepingPulse: [Reading] = []
    var choices: [Vital: DataSource] = [:]
    var meals: [MealMemory.Item] = []
    var targets: [FoodTarget] = []
    var currentTarget: FoodTarget?
    var modes: [AthleteMode] = []
    var sleepNeed = 8.0
    var weeklyTarget = 0
    var tracksFood = true
    var hidesGoal = false
    /// False until the stores have read them. Then a missing value says nothing.
    var hasFood = true, hasBody = true
    /// Steps of the goal by day, for days that had one.
    var steps: [DayStamp: DayShape.Input.Goal] = [:]

    /// The day of an entry, in the time zone that was in use then.
    func day(of date: Date, zones: [DayStamp: String]) -> DayStamp {
        let here = DayStamp(date, calendar: calendar)
        guard !zones.isEmpty else { return here }
        for back in [-1, 0, 1] {
            guard let near = calendar.date(byAdding: .day, value: back, to: date) else { continue }
            let stamp = DayStamp(near, calendar: calendar)
            guard let zone = zones[stamp], let there = TimeZone(identifier: zone) else { continue }
            var local = calendar
            local.timeZone = there
            if DayStamp(date, calendar: local) == stamp { return stamp }
        }
        return here
    }

    /// The meals of each day. `facts` say where a day happened.
    func meals(_ facts: [DayStamp: DayFacts]) -> [DayStamp: [MealMemory.Item]] {
        let home = calendar.timeZone.identifier, away = facts.values.filter { $0.zone != home }
        let zones = Dictionary(away.map { ($0.day, $0.zone) }, uniquingKeysWith: { first, _ in first })
        return Dictionary(grouping: meals) { day(of: $0.date, zones: zones) }
    }

    /// The facts of a day. What was decided on that day stays, and so does a measurement that this phone can't read any more.
    func facts(_ stamp: DayStamp, meals: [MealMemory.Item], keeping old: DayFacts?) -> DayFacts? {
        guard let date = stamp.date(calendar: calendar) else { return nil }
        let isToday = calendar.isDate(date, inSameDayAs: now)
        var facts = old ?? DayFacts(day: stamp, zone: calendar.timeZone.identifier, sleepNeed: sleepNeed, tracksFood: tracksFood, weeklyTarget: weeklyTarget)
        if isToday { (facts.zone, facts.sleepNeed, facts.tracksFood, facts.weeklyTarget) = (calendar.timeZone.identifier, sleepNeed, tracksFood, weeklyTarget) }

        if hasFood || !meals.isEmpty {
            let kcal = meals.compactMap(\.kcal), protein = meals.compactMap(\.proteinG)
            facts.kcal = kcal.isEmpty ? nil : Double(kcal.reduce(0, +))
            facts.proteinG = protein.isEmpty ? nil : protein.reduce(0, +)
        }
        if isToday {
            if hasFood || currentTarget != nil { (facts.target, facts.isTargetAssumed) = (currentTarget, false) }
        } else if let found = targets.on(stamp, current: currentTarget) {
            (facts.target, facts.isTargetAssumed) = (found.target, found.isAssumed)
        }
        let active = modes.filter { $0.covers(date, calendar: calendar) }
        facts.isSick = active.contains { $0.kind == .sick }
        facts.mustRest = active.contains { if case .travel = $0.kind { false } else { true } }
        facts.goal = steps[stamp] ?? (isToday ? (hidesGoal ? .hidden : .invitation) : facts.goal)

        let recent = calendar.date(byAdding: .day, value: -29, to: date) ?? date
        func daily(_ all: [Reading], _ vital: Vital) -> DailyVital {
            DailyVital(all.filter { $0.vital == vital && $0.day >= recent && $0.day <= date }, of: vital, preferring: choices[vital], asOf: date, calendar: calendar)
        }
        let vitals = Vital.allCases.map { daily(readings, $0) }
        // A phone that is locked or new can't read a night that is known already. A typed one is gone when the person removed it.
        if let slept = vitals.first(where: { $0.vital == .sleepHours })?.days.last(where: { $0.day == date }) {
            facts.sleepHours = slept.value
            facts.isSleepTyped = readings.contains { $0.vital == .sleepHours && $0.source == .manual && $0.day == date }
        } else if facts.isSleepTyped, hasBody { (facts.sleepHours, facts.isSleepTyped) = (nil, false) }
        let pulse = sleepingPulse.isEmpty ? nil : daily(sleepingPulse, .restingHeartRate)
        if case .ready(let body) = BodyResponse.of(vitals, sleepingPulse: pulse, on: date, excluding: modes.baselineGaps(through: date, calendar: calendar), isSick: facts.isSick, calendar: calendar) {
            facts.body = body
        }
        return facts
    }

    /// Where the person normally is at this hour. Each part needs seven days of its own.
    func usual(before today: Date, facts: [DayStamp: DayFacts], meals: [DayStamp: [MealMemory.Item]], sessions: [Date: [Date]]) -> [DayShape.Kind: Double]? {
        let passed = now.timeIntervalSince(calendar.startOfDay(for: now))
        var values: [DayShape.Kind: [Double]] = [:]
        for back in 1...28 {
            guard let date = calendar.date(byAdding: .day, value: -back, to: calendar.startOfDay(for: today)) else { continue }
            let stamp = DayStamp(date, calendar: calendar)
            guard let known = facts[stamp] else { continue }
            if let hours = known.sleepHours, known.sleepNeed > 0 { values[.sleep, default: []].append(min(hours / known.sleepNeed, 1)) }
            if let items = meals[stamp], !items.isEmpty, known.tracksFood, let target = known.target {
                let early = items.filter { $0.date.timeIntervalSince(date) <= passed }
                if target.kcal > 0 { values[.energy, default: []].append(DayShape.energy(Double(early.compactMap(\.kcal).reduce(0, +)) / Double(target.kcal))) }
                if target.proteinG > 0 { values[.protein, default: []].append(min(early.compactMap(\.proteinG).reduce(0, +) / Double(target.proteinG), 1)) }
            }
            values[.training, default: []].append(sessions[date]?.contains { $0.timeIntervalSince(date) <= passed } == true ? 1 : 0)
        }
        let known = values.filter { $0.value.count >= 7 }.mapValues { list in
            let sorted = list.sorted(), middle = sorted.count / 2
            return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
        }
        // Training alone says nothing about someone who only just started.
        return known.keys.contains { $0 != .training } ? known : nil
    }
}
