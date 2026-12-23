import Foundation

/// One question to the assistant, answered from the whole period it names. A failed read throws, so the assistant
/// never explains numbers that are missing.
@MainActor
struct TrainingAnalysis {
    enum Topic: CaseIterable { case lifting, running, nutrition, recovery }

    enum Scope: CaseIterable {
        /// The last 7 or 30 days with today, or everything the app has loaded, which is about a year.
        case week, month, overall
    }

    /// Nothing was logged in the period. Offer to log something instead of asking the assistant.
    struct NoData: Error {}
    /// Recovery needs health numbers, and the athlete hasn't let them go to the assistant. Offer `AIHealthConsent`.
    struct HealthNotAllowed: Error {}

    let progress: ProgressViewModel
    let account: UUID
    var nutrition: NutritionService = .shared
    var ai: AIService = .shared
    var weightUnit = UserPreferences.shared.weightUnit
    var distanceUnit = UserPreferences.shared.distanceUnit
    var recovery: (DateInterval) async -> RecoveryTrend = { await RecoveryTrend.load(in: $0) }
    /// Nil reads the athlete's choice.
    var mayUseHealth: Bool?
    var now = Date.now
    var calendar = Calendar.current

    /// `question` is the choice the athlete tapped.
    func answer(_ question: String, about topic: Topic, in scope: Scope) async throws -> String {
        let facts = try await facts(about: topic, in: scope)
        let period = switch scope {
        case .week: "the last 7 days"
        case .month: "the last 30 days"
        case .overall: "since \(day(days(in: scope).start))"
        }
        return try await ai.analysis("""
        Answer this question from an athlete: \(question)
        Their data for \(period):
        \(facts.joined(separator: "\n"))
        Start with the answer and the numbers behind it. Then give what stands out and two or three next steps.
        Use only these numbers. If they can't answer the question, say what is missing. Stay under 200 words.
        """)
    }

    func days(in scope: Scope) -> DateInterval {
        let today = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: 1, to: today) ?? now
        let start = switch scope {
        case .week: calendar.date(byAdding: .day, value: -6, to: today)
        case .month: calendar.date(byAdding: .day, value: -29, to: today)
        case .overall: ProgressViewModel.loadedFrom(now: now, calendar: calendar)
        }
        return DateInterval(start: min(start ?? today, end), end: end)
    }

    private var allowsHealth: Bool { mayUseHealth ?? AIHealthConsent.isGiven(by: account) }

    // MARK: - Facts

    func facts(about topic: Topic, in scope: Scope) async throws -> [String] {
        let days = days(in: scope)
        let facts = switch topic {
        case .lifting: lifting(days)
        case .running: running(days)
        case .nutrition: try await food(days)
        case .recovery: try await rest(days)
        }
        guard !facts.isEmpty else { throw NoData() }
        return facts
    }

    private func lifting(_ days: DateInterval) -> [String] {
        let sessions = progress.workouts.filter { $0.workoutType == "lift" && days.covers($0.startedAt) }
        guard !sessions.isEmpty else { return [] }
        var facts = ["Strength sessions: \(sessions.count)"]
        let muscles = progress.setsByMuscleGroup(in: days)
        if !muscles.isEmpty { facts.append("Sets by muscle group: " + muscles.map { "\($0.name) \($0.sets)" }.joined(separator: ", ")) }
        let lifts = progress.exerciseProgress(for: .weightTraining).compactMap { exercise -> (count: Int, fact: String)? in
            let history = progress.exerciseHistory(exerciseId: exercise.id).filter { days.covers($0.date) }.sorted { $0.date < $1.date }
            guard let first = history.first, let last = history.last, let best = history.map(\.maxWeightLb).max() else { return nil }
            return (history.count, "\(exercise.name): \(history.count) sessions, heaviest set \(weight(best)), "
                + "first \(weight(first.maxWeightLb)), latest \(weight(last.maxWeightLb)), last four weeks \(exercise.trend.shortLabel)")
        }
        return facts + lifts.sorted { $0.count > $1.count }.prefix(8).map(\.fact)
    }

    private func running(_ days: DateInterval) -> [String] {
        let log = progress.runLog, runs = log.runs(in: days)
        guard !runs.isEmpty else { return [] }
        var facts = ["Runs: \(runs.count), \(distance(RunLog.km(runs))) and \(RunLog.seconds(runs) / 60) minutes in total"]
        if let pace = RunLog.pace(runs) { facts.append("Average pace: \(self.pace(pace))") }
        if let longest = runs.compactMap(\.km).max() { facts.append("Longest run: \(distance(longest))") }
        facts.append("Distance by week, oldest first: " + weeks(8).map { distance(RunLog.km(log.runs(in: $0))) }.joined(separator: ", "))
        facts += runs.prefix(12).map { run in
            [day(run.start), run.subtype, run.km.map(distance), run.paceSecPerKm.map(pace),
             allowsHealth ? progress.runStats(for: run.id)?.avgHeartRate.map { "\($0) bpm" } : nil].compactMap { $0 }.joined(separator: ", ")
        }
        return facts
    }

    /// Totals by day. What the athlete ate stays out.
    private func food(_ days: DateInterval) async throws -> [String] {
        let meals = try await nutrition.logsByDay(from: days.start, to: now, userId: account)
        let trend = NutritionTrend(period: TrainingPeriod(length: .overall, anchor: now, calendar: calendar), meals: meals)
        let logged = trend.logged
        guard !logged.isEmpty else { return [] }
        func average(_ value: KeyPath<DailyNutritionSummary, Double>) -> Int { Int((trend.average(value) ?? 0).rounded()) }
        var facts = ["Days with meals logged: \(logged.count) of \(calendar.dateComponents([.day], from: days.start, to: days.end).day ?? 0)",
                     "Average of those days: \(average(\.calories)) kcal, \(average(\.totalProteinG)) g protein, \(average(\.totalCarbsG)) g carbs, "
                         + "\(average(\.totalFatG)) g fat, \(average(\.totalFiberG)) g fiber"]
        if let goals = nutrition.goals {
            let met = logged.filter { $0.summary.totalProteinG >= Double(goals.daily_protein_target_g) }.count
            facts.append("Daily goal: \(goals.daily_calorie_target) kcal and \(goals.daily_protein_target_g) g protein. Protein goal met on \(met) days")
        }
        facts += logged.suffix(14).map { entry in
            "\(day(entry.day)): \(entry.summary.totalCalories) kcal, \(Int(entry.summary.totalProteinG.rounded())) g protein"
                + (calendar.isDate(entry.day, inSameDayAs: now) ? ", today and not finished" : "")
        }
        return facts
    }

    /// Averages only. Single nights and mornings stay on the phone.
    private func rest(_ days: DateInterval) async throws -> [String] {
        guard allowsHealth else { throw HealthNotAllowed() }
        let trend = await recovery(days)
        let middle = DateInterval(start: days.start, end: days.start.addingTimeInterval(days.duration / 2))
        func fact(_ name: String, _ unit: String, _ digits: Int, _ values: [(date: Date, value: Double)]) -> String? {
            guard let average = RecoveryTrend.average(values) else { return nil }
            func text(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(digits)).locale(Self.english)) + " " + unit }
            var fact = "\(name): average \(text(average)) from \(values.count) days"
            if let first = RecoveryTrend.average(values.filter { middle.covers($0.date) }),
               let second = RecoveryTrend.average(values.filter { !middle.covers($0.date) }) {
                fact += ", first half \(text(first)), second half \(text(second))"
            }
            return fact
        }
        let measured = [fact("Sleep", "hours", 1, trend.sleep), fact("Heart rate variability", "ms", 0, trend.hrv),
                        fact("Resting heart rate", "bpm", 0, trend.restingHeartRate)].compactMap { $0 }
        guard !measured.isEmpty else { return [] }
        let workouts = progress.workouts.filter { days.covers($0.startedAt) }
        return measured + ["Workouts: \(workouts.count), \(workouts.map(\.minutes).reduce(0, +)) minutes in total"]
    }

    // MARK: - Chart

    /// The bars above the answer, oldest first: sessions or distance by week, or calories or hours of sleep by day.
    /// Nil is a day without a value.
    func chart(for topic: Topic) async throws -> [(start: Date, value: Double?)] {
        let week = days(in: .week)
        switch topic {
        case .lifting:
            let lifts = progress.workouts.filter { $0.workoutType == "lift" }
            return weeks(8).map { week in (week.start, Double(lifts.filter { week.covers($0.startedAt) }.count)) }
        case .running:
            let log = progress.runLog
            return weeks(8).map { ($0.start, RunLog.km(log.runs(in: $0)) / kmPerUnit) }
        case .nutrition:
            let meals = try await nutrition.logsByDay(from: week.start, to: now, userId: account)
            return dates(in: week).map { day in (day, meals[day].map { DailyNutritionSummary($0).calories }.flatMap { $0 > 0 ? $0 : nil }) }
        case .recovery:
            let sleep = await recovery(week).sleep
            return dates(in: week).map { day in (day, sleep.first { calendar.isDate($0.date, inSameDayAs: day) }?.value) }
        }
    }

    // MARK: - Calendar and units

    private func weeks(_ count: Int) -> [DateInterval] {
        (0..<count).reversed().compactMap { back in
            calendar.date(byAdding: .day, value: -7 * back, to: now).flatMap { calendar.mondayWeek(of: $0) }
        }
    }

    private func dates(in days: DateInterval) -> [Date] {
        (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: days.start) }.filter(days.covers)
    }

    /// The prompt is in English, whatever the phone uses.
    private static let english = Locale(identifier: "en_US_POSIX")
    private var kmPerUnit: Double { distanceUnit == "mi" ? 1.609344 : 1 }

    private func day(_ date: Date) -> String { date.formatted(Date.ISO8601FormatStyle(timeZone: calendar.timeZone).year().month().day()) }
    private func distance(_ km: Double) -> String { String(format: "%.1f %@", km / kmPerUnit, distanceUnit) }
    private func pace(_ secPerKm: Int) -> String { RunGoalInput.pace(secPerKm, unit: distanceUnit) + " min/" + distanceUnit }
    private func weight(_ lb: Double) -> String {
        weightUnit == "kg" ? String(format: "%.1f kg", WeightConversion.kg(fromLb: lb)) : String(format: "%.0f lb", lb)
    }
}
