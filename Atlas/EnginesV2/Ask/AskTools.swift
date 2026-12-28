import Foundation

/// JSON as it came. The assistant's own blocks go back unchanged, so nothing here may be lost.
enum JSONValue: Codable, Equatable, Sendable {
    case null, bool(Bool), int(Int), number(Double), string(String), array([JSONValue]), object([String: JSONValue])

    init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() { self = .null }
        else if let found = try? value.decode(Bool.self) { self = .bool(found) }
        else if let found = try? value.decode(Int.self) { self = .int(found) }
        else if let found = try? value.decode(Double.self) { self = .number(found) }
        else if let found = try? value.decode(String.self) { self = .string(found) }
        else if let found = try? value.decode([JSONValue].self) { self = .array(found) }
        else { self = .object(try value.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: any Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .null: try value.encodeNil()
        case .bool(let found): try value.encode(found)
        case .int(let found): try value.encode(found)
        case .number(let found): try value.encode(found)
        case .string(let found): try value.encode(found)
        case .array(let found): try value.encode(found)
        case .object(let found): try value.encode(found)
        }
    }

    subscript(_ key: String) -> JSONValue? { if case .object(let values) = self { values[key] } else { nil } }
    var text: String? { if case .string(let value) = self { value } else { nil } }
    var list: [JSONValue]? { if case .array(let value) = self { value } else { nil } }
    var amount: Double? {
        switch self {
        case .int(let value): Double(value)
        case .number(let value): value.isFinite ? value : nil
        default: nil
        }
    }
}

/// Everything the tools read, taken once for a question, so that two rounds can't see different numbers.
struct AskData: Sendable {
    struct Series: Sendable {
        /// By the start of the day.
        var days: [Date: Double]
        /// The first day Atlas knows on this phone. Earlier days are unknown and not zero.
        var since: Date?
    }
    struct Workout: Sendable { let id: UUID, date: Date, type: String; var title: String?; var minutes: Double?, meters: Double?, sets: Int? }
    struct Lift: Sendable { let id: UUID, names: [String], points: [StrengthPoint] }

    let now: Date
    var calendar = Calendar.current
    var series: [AskMetric: Series] = [:]
    var workouts: [Workout] = []
    var lifts: [Lift] = []
    var plans: [GoalPlan] = []
    var standing: [StandingGoal] = []
    /// What usually follows a tag, for the metrics that have such a pattern.
    var patterns: [AskMetric: [TagPattern]] = [:]
    /// False keeps everything that was measured on the body here.
    var sharesHealth = false
    var mass = MassUnit.lb
    var miles = true

    var today: Date { calendar.startOfDay(for: now) }
    func day(_ back: Int, from date: Date? = nil) -> Date { calendar.date(byAdding: .day, value: -back, to: date ?? today) ?? today }
}

/// The tools of the set "atlas-1". They run on the phone, they do all the math, and every number they return has an ID.
struct AskTools {
    static let set = "atlas-1"
    enum Name: String, CaseIterable { case query, day, workouts, exercise, goals, compare, explain = "explain_change", propose = "propose_entries", care = "needs_care" }

    var data: AskData
    private(set) var facts: [AskFact] = []
    /// Where the facts of the current question begin.
    var firstFact = 0
    var missing: [AskAnswer.Missing] = []
    var entries: [AskEntry] = []
    var care: AskCare?
    /// Names and days that an answer may repeat.
    private(set) var names: [String] = []
    private(set) var spans: [DateInterval] = []

    /// What was asked for so far, for "Reading your sleep".
    var reading: [AskFact.Subject] = []

    init(_ data: AskData) { self.data = data }

    /// The text of a tool result. `isError` tells the assistant to try again in another way.
    mutating func run(_ name: String, _ input: JSONValue) -> (text: String, isError: Bool) {
        var result = Result()
        do {
            guard let tool = Name(rawValue: name) else { throw Refusal("There is no tool with this name.") }
            switch tool {
            case .query: try query(input, &result)
            case .day: try day(input, &result)
            case .workouts: try workouts(input, &result)
            case .exercise: try exercise(input, &result)
            case .goals: goals(&result)
            case .compare: try compare(input, &result)
            case .explain: try explain(input, &result)
            case .propose: try propose(input, &result)
            case .care:
                guard let topic = input["topic"]?.text.flatMap(AskCare.init(rawValue:)) else { throw Refusal("Unknown topic.") }
                care = topic
            }
        } catch { return ((error as? Refusal)?.text ?? "This didn't work.", true) }
        return (result.text, false)
    }

    // MARK: - Results

    private struct Refusal: Error { let text: String; init(_ text: String) { self.text = text } }

    private struct Result {
        var rows: [[String: JSONValue]] = [], notes: [String] = []
        var text: String {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            var all: [String: JSONValue] = ["facts": .array(rows.map(JSONValue.object))]
            if !notes.isEmpty { all["notes"] = .array(notes.map(JSONValue.string)) }
            return (try? encoder.encode(JSONValue.object(all))).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        }
    }

    @discardableResult
    /// The words may not contain a number, because the assistant repeats them and `AskText` refuses numbers.
    private mutating func add(_ what: String, _ subject: AskFact.Subject, _ figure: AskFact.Figure, _ amount: Double?, _ unit: AskValue.Unit, _ days: DateInterval? = nil, _ direction: AskFact.Direction? = nil, to result: inout Result) -> Bool {
        guard let amount, amount.isFinite else { return false }
        let fact = AskFact(id: "f\(facts.count + 1)", subject: subject, figure: figure, value: AskValue(amount: amount, unit: unit), days: days, direction: direction)
        facts.append(fact)
        var row: [String: JSONValue] = ["id": .string(fact.id), "what": .string(what), "value": .string(fact.value.text(mass: data.mass, miles: data.miles, locale: Locale(identifier: "en_US")).replacingOccurrences(of: "\u{A0}", with: " "))]
        if let days { row["from"] = .string(stamp(days.start)); row["to"] = .string(stamp(days.end)) }
        if let direction { row["direction"] = .string(direction.rawValue) }
        result.rows.append(row)
        return true
    }

    private func stamp(_ date: Date) -> String { DayStamp(date, calendar: data.calendar).text }
    private mutating func note(_ gap: AskAnswer.Missing) { if !missing.contains(gap) { missing.append(gap) } }
    private mutating func read(_ subject: AskFact.Subject) { if !reading.contains(subject) { reading.append(subject) } }

    // MARK: - Input

    private func metric(_ input: JSONValue) throws -> AskMetric {
        guard let metric = input["metric"]?.text.flatMap(AskMetric.init(rawValue:)) else { throw Refusal("Unknown metric.") }
        return metric
    }

    /// First and last day, both included. The end can't lie ahead, because nothing was measured there.
    private mutating func span(_ input: JSONValue, _ from: String = "from", _ to: String = "to") throws -> DateInterval {
        func day(_ key: String) -> Date? { input[key]?.text.flatMap { DayStamp(text: $0)?.date(calendar: data.calendar) } }
        guard let start = day(from), let end = day(to) else { throw Refusal("Dates look like 2026-01-31.") }
        guard start <= end else { throw Refusal("The first day is after the last day.") }
        guard start <= data.today else { throw Refusal("This is in the future. Today is \(stamp(data.today)).") }
        let span = DateInterval(start: start, end: min(end, data.today))
        spans.append(span)
        return span
    }

    private func days(in span: DateInterval) -> [Date] {
        var found: [Date] = [], day = span.start
        while day <= span.end, found.count < 4_000 {
            found.append(day)
            guard let next = data.calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = data.calendar.startOfDay(for: next)
        }
        return found
    }

    /// The values of a metric in a period. Nil when nothing about it can be said, and then `result` says why.
    private mutating func values(_ metric: AskMetric, in span: DateInterval, wholeDays: Bool = true, _ result: inout Result) -> [(day: Date, value: Double)]? {
        read(.metric(metric))
        guard data.sharesHealth || !metric.isHealth else {
            note(.healthNotShared)
            result.notes.append("The person hasn't allowed Atlas to send \(metric.words) to the assistant. They can change that in the settings.")
            return nil
        }
        guard let series = data.series[metric], let since = series.since, since <= span.end else {
            note(.noEntries(metric))
            result.notes.append("No \(metric.words) in this period.")
            return nil
        }
        if since > span.start { result.notes.append("Atlas knows \(metric.words) only since {\(stamp(since))}."); spans.append(DateInterval(start: since, end: span.end)) }
        let leavesOutToday = wholeDays && metric.growsToday && span.start < data.today && span.end == data.today
        if leavesOutToday { result.notes.append("Today isn't over, so it isn't in the mean.") }
        let found = days(in: span).filter { $0 >= since && !(leavesOutToday && $0 == data.today) }.compactMap { day -> (Date, Double)? in
            if let value = series.days[day] { return (day, value) }
            return metric.addsUp ? (day, 0) : nil
        }
        guard !found.isEmpty else {
            note(.noEntries(metric))
            result.notes.append("No \(metric.words) in this period.")
            return nil
        }
        return found
    }

    private func mean(_ values: [Double]) -> Double { values.reduce(0, +) / Double(max(1, values.count)) }

    /// The number for a whole period, with how many days are behind it.
    private mutating func summary(_ metric: AskMetric, _ values: [(day: Date, value: Double)], _ span: DateInterval, to result: inout Result) {
        let numbers = values.map(\.value)
        if metric.addsUp { add("\(metric.words), total", .metric(metric), .total, numbers.reduce(0, +), metric.unit, span, to: &result) }
        else {
            add("\(metric.words), mean of the days with an entry", .metric(metric), .mean, mean(numbers), metric.unit, span, to: &result)
            add("days with \(metric.words)", .metric(metric), .daysWithData, Double(numbers.count), .count, span, to: &result)
        }
    }

    // MARK: - Tools

    private mutating func query(_ input: JSONValue, _ result: inout Result) throws {
        let metric = try metric(input), span = try span(input)
        guard let unit: Calendar.Component? = ["day": .day, "week": .weekOfYear, "month": .month, "total": nil][input["by"]?.text ?? ""] else { throw Refusal("Group by day, week, month or total.") }
        guard let values = values(metric, in: span, wholeDays: unit != .day, &result) else { return }
        summary(metric, values, span, to: &result)
        guard let unit else { return }
        let groups: [(start: Date, values: [Double])] = Dictionary(grouping: values) { value in
            unit == .weekOfYear ? data.calendar.mondayWeek(of: value.day)?.start ?? value.day : data.calendar.dateInterval(of: unit, for: value.day)?.start ?? value.day
        }.map { ($0.key, $0.value.map(\.value)) }.sorted { $0.start < $1.start }
        guard groups.count <= 31 else { throw Refusal("That is too many values. Use a longer group or a shorter period.") }
        for group in groups {
            let start = max(group.start, span.start), next = data.calendar.date(byAdding: unit, value: 1, to: group.start) ?? group.start
            let end = min(data.day(1, from: next), span.end)
            add("\(metric.words), \(unit == .day ? "value" : metric.addsUp ? "total" : "mean")", .metric(metric), unit == .day ? .value : metric.addsUp ? .total : .mean,
                metric.addsUp ? group.values.reduce(0, +) : mean(group.values), metric.unit, DateInterval(start: start, end: max(start, end)), to: &result)
        }
    }

    private mutating func day(_ input: JSONValue, _ result: inout Result) throws {
        guard let date = input["date"]?.text.flatMap({ DayStamp(text: $0)?.date(calendar: data.calendar) }) else { throw Refusal("Dates look like 2026-01-31.") }
        guard date <= data.today else { throw Refusal("This is in the future. Today is \(stamp(data.today)).") }
        let span = DateInterval(start: date, end: date)
        spans.append(span)
        if date == data.today { result.notes.append("Today isn't over.") }
        if !data.sharesHealth { note(.healthNotShared); result.notes.append("The person hasn't allowed Atlas to send sleep, weight and body signals to the assistant.") }
        var empty: [String] = []
        for metric in AskMetric.allCases where data.sharesHealth || !metric.isHealth {
            if let value = data.series[metric]?.days[date] { add(metric.words, .metric(metric), .value, value, metric.unit, span, to: &result) }
            // Most people wear no WHOOP, and that is nothing to mention.
            else if !metric.addsUp, !metric.isStrap || data.series[metric] != nil { empty.append(metric.words) }
        }
        if !empty.isEmpty { result.notes.append("Nothing for \(empty.joined(separator: ", ")).") }
        for workout in data.workouts where data.calendar.isDate(workout.date, inSameDayAs: date) { describe(workout, &result) }
    }

    private mutating func describe(_ workout: AskData.Workout, _ result: inout Result) {
        let day = data.calendar.startOfDay(for: workout.date), span = DateInterval(start: day, end: day)
        let name = [workout.type, workout.title.map { "\"\($0)\"" }].compactMap(\.self).joined(separator: " ")
        let subject = AskFact.Subject.workout(workout.id, title: workout.title, type: workout.type)
        if let title = workout.title { names.append(title) }
        var found = add("\(name), length", subject, .minutes, workout.minutes, .minutes, span, to: &result)
        found = add("\(name), distance", subject, .distance, workout.meters, .meters, span, to: &result) || found
        found = add("\(name), sets", subject, .sets, workout.sets.map(Double.init), .count, span, to: &result) || found
        if !found { result.notes.append("\(name) on {\(stamp(day))}, without details.") }
    }

    private mutating func workouts(_ input: JSONValue, _ result: inout Result) throws {
        let span = try span(input), type = input["type"]?.text ?? "any"
        read(.metric(.workouts))
        let end = data.calendar.date(byAdding: .day, value: 1, to: span.end) ?? span.end
        let found = data.workouts.filter { $0.date >= span.start && $0.date < end && (type == "any" || $0.type == type) }.sorted { $0.date > $1.date }
        guard !found.isEmpty else { note(.noEntries(.workouts)); result.notes.append("No workouts of this kind in this period."); return }
        add(type == "any" ? "workouts" : "\(type) workouts", .metric(.workouts), .total, Double(found.count), .count, span, to: &result)
        for workout in found.prefix(12) { describe(workout, &result) }
        if found.count > 12 { result.notes.append("Only the newest ones are listed. Use query for totals.") }
    }

    private mutating func exercise(_ input: JSONValue, _ result: inout Result) throws {
        let span = try span(input), name = input["name"]?.text ?? "", key = ExerciseName.key(name)
        guard !key.isEmpty else { throw Refusal("Name an exercise.") }
        // The person's own word can be part of the name, such as "bench" for "Bench Press".
        let exact = data.lifts.filter { $0.names.contains { ExerciseName.key($0) == key } }
        let close = exact.isEmpty ? data.lifts.filter { $0.names.contains { ExerciseName.key($0).contains(key) } } : exact
        guard let lift = close.max(by: { $0.points.count < $1.points.count }), let title = lift.names.first else {
            note(.exerciseUnknown(name))
            result.notes.append("The person never logged an exercise with this name.")
            return
        }
        names += lift.names
        if close.count > 1 {
            let others = close.filter { $0.id != lift.id }.compactMap(\.names.first).prefix(5)
            names += others
            result.notes.append("This is \(title). Other lifts fit the name too: \(others.joined(separator: ", ")).")
        }
        let subject = AskFact.Subject.exercise(lift.id, name: title), end = data.calendar.date(byAdding: .day, value: 1, to: span.end) ?? span.end
        read(subject)
        let points = lift.points.filter { $0.date >= span.start && $0.date < end }.sorted { $0.date < $1.date }
        guard let last = points.last else { result.notes.append("No sets of \(title) in this period."); return }
        add("\(title), sessions", subject, .sessions, Double(points.count), .count, span, to: &result)
        if let best = points.max(by: { ($0.topKg, $0.topReps) < ($1.topKg, $1.topReps) }) {
            let day = data.calendar.startOfDay(for: best.date), on = DateInterval(start: day, end: day)
            add("\(title), heaviest set", subject, .heaviest, best.topKg, .kilograms, on, to: &result)
            add("\(title), reps in the heaviest set", subject, .reps, Double(best.topReps), .reps, on, to: &result)
        }
        let estimates = points.compactMap { point in point.oneRepMax.map { (day: data.calendar.startOfDay(for: point.date), kg: $0) } }
        guard let newest = estimates.last else { result.notes.append("No set supports an estimate of the maximum. Only sets with few reps do."); return }
        if let best = estimates.max(by: { $0.kg < $1.kg }) { add("\(title), best estimated maximum", subject, .oneRepMax, best.kg, .kilograms, DateInterval(start: best.day, end: best.day), to: &result) }
        add("\(title), estimated maximum in the last session of the period", subject, .oneRepMax, newest.kg, .kilograms, DateInterval(start: newest.day, end: newest.day), to: &result)
        _ = last
        let fit = StrengthFit(estimates.map { ($0.day.timeIntervalSince(estimates[0].day) / 604_800, $0.kg) })
        guard estimates.count >= MuscleMark.sessionsForTrend, let weeks = estimates.last.map({ $0.day.timeIntervalSince(estimates[0].day) / 604_800 }), weeks * 7 >= Double(MuscleMark.daysForTrend) - 0.5, let fit, let trend = StrengthFit.together([(fit, 1)]) else {
            result.notes.append("There are too few sessions to say whether it went up or down.")
            return
        }
        if trend.range.contains(0) { result.notes.append("The change over the period is too small to tell from good and bad days.") }
        else { add("\(title), change over the period, from the line through all sessions", subject, .changeInPercent, (exp(trend.slope * weeks) - 1) * 100, .percent, span, trend.slope > 0 ? .more : .less, to: &result) }
    }

    private mutating func goals(_ result: inout Result) {
        var hidden = false
        for plan in data.plans {
            let name: String, unit: AskValue.Unit
            switch plan.kind {
            case .sleep: (name, unit) = ("sleep goal, a night", .hours); hidden = hidden || !data.sharesHealth
            case .weight: (name, unit) = ("weight goal", .kilograms); hidden = hidden || !data.sharesHealth
            case .run: (name, unit) = ("running goal", .seconds)
            case .lift(let id):
                let title = data.lifts.first { $0.id == id }?.names.first ?? "lift"
                names.append(title)
                (name, unit) = ("\(title) goal, one rep", .kilograms)
            }
            if !data.sharesHealth, plan.kind == .sleep || plan.kind == .weight { continue }
            let subject = AskFact.Subject.goal(plan.id, plan.kind)
            read(subject)
            if case .run(let meters) = plan.kind { add("\(name), distance", subject, .distance, meters, .meters, to: &result) }
            add("\(name), target", subject, .target, plan.target, unit, to: &result)
            if !add("\(name), measured now", subject, .now, plan.now, unit, to: &result) { result.notes.append("Nothing was measured for the \(name) yet.") }
            if let week = plan.current {
                add("\(name), week", subject, .week, Double(week.number), .count, to: &result)
                add("\(name), weeks in the plan", subject, .weeks, Double(plan.weeks.count), .count, to: &result)
                add("\(name), steps done this week", subject, .done, Double(week.done), .count, to: &result)
                add("\(name), steps needed this week", subject, .needed, Double(week.needed), .count, to: &result)
            }
            if case .paused = plan.state { result.notes.append("The \(name) is on a break.") }
        }
        for goal in data.standing where !goal.isPlanned {
            let name: String, unit: AskValue.Unit, scale: Double
            switch goal.kind {
            case .sessions(let type): (name, unit, scale) = ("\(type.rawValue) sessions this week", .count, 1)
            case .distance(let length): (name, unit, scale) = ("running distance this \(length)", .meters, 1_000)
            case .runTime: (name, unit, scale) = ("running time this week", .minutes, 1 / 60)
            case .pace: (name, unit, scale) = ("running pace", .secondsPerKilometer, 1)
            case .lift(let id, _):
                let title = data.lifts.first { $0.id == id }?.names.first ?? "lift"
                names.append(title)
                (name, unit, scale) = ("\(title) on the bar", .kilograms, 1)
            }
            let subject = AskFact.Subject.target(goal.kind)
            read(subject)
            add("\(name), target", subject, .target, goal.target * scale, unit, to: &result)
            if !add("\(name), now", subject, .now, goal.current.map { $0 * scale }, unit, to: &result) { result.notes.append("Nothing was logged for \(name) yet.") }
        }
        if hidden { note(.healthNotShared); result.notes.append("There are goals for sleep or weight that the person hasn't allowed Atlas to send.") }
        if result.rows.isEmpty, !hidden { note(.noGoals); result.notes.append("There are no goals.") }
    }

    private mutating func compare(_ input: JSONValue, _ result: inout Result) throws {
        let metric = try metric(input), first = try span(input), second = try span(input, "against_from", "against_to")
        guard let one = values(metric, in: first, &result), let other = values(metric, in: second, &result) else { return }
        // Two months are compared by their totals, also when one is a day or three longer. A week and a month become a mean for each day.
        let isPerDay = !metric.addsUp || Double(min(one.count, other.count)) / Double(max(one.count, other.count)) < 0.9
        if metric.addsUp, !isPerDay, one.count != other.count { result.notes.append("One period is a little longer than the other.") }
        func figure(_ values: [(day: Date, value: Double)]) -> Double { isPerDay ? mean(values.map(\.value)) : values.map(\.value).reduce(0, +) }
        let words = "\(metric.words), \(metric.addsUp ? (isPerDay ? "mean a day" : "total") : "mean of the days with an entry")"
        let a = figure(one), b = figure(other), direction: AskFact.Direction = a > b ? .more : a < b ? .less : .same
        add(words, .metric(metric), isPerDay ? .mean : .total, a, metric.unit, first, to: &result)
        add(words, .metric(metric), isPerDay ? .mean : .total, b, metric.unit, second, to: &result)
        add("\(metric.words), difference of the first period to the second", .metric(metric), .change, a - b, metric.unit, first, direction, to: &result)
        if b > 0 { add("\(metric.words), difference in percent", .metric(metric), .changeInPercent, (a - b) / b * 100, .percent, first, direction, to: &result) }
        guard one.count >= TagPattern.minimum, other.count >= TagPattern.minimum else { result.notes.append("There are too few days to call this a change."); return }
        if AskChange.distance(one.map(\.value), other.map(\.value)).map({ abs($0) < 2 }) ?? true { result.notes.append("The difference is within the usual change from day to day.") }
    }

    private mutating func explain(_ input: JSONValue, _ result: inout Result) throws {
        let metric = try metric(input), span = try span(input), before = DateInterval(start: data.day(28, from: span.start), end: data.day(1, from: span.start))
        spans.append(before)
        guard let one = values(metric, in: span, &result), let other = values(metric, in: before, &result) else { return }
        guard one.count >= TagPattern.minimum, other.count >= TagPattern.minimum else {
            result.notes.append("There are too few days with \(metric.words) to look for what moved with it.")
            return
        }
        func tell(_ metric: AskMetric, _ now: [Double], _ then: [Double], to result: inout Result) {
            let a = mean(now), b = mean(then), direction: AskFact.Direction = a > b ? .more : a < b ? .less : .same
            add("\(metric.words), mean a day", .metric(metric), .mean, a, metric.unit, span, to: &result)
            add("\(metric.words), mean a day in the weeks before", .metric(metric), .mean, b, metric.unit, before, to: &result)
            add("\(metric.words), difference", .metric(metric), .change, a - b, metric.unit, span, direction, to: &result)
        }
        tell(metric, one.map(\.value), other.map(\.value), to: &result)
        let own = AskChange.distance(one.map(\.value), other.map(\.value)).map(abs) ?? 0
        if own < 2 { result.notes.append("The difference in \(metric.words) is within the usual change from day to day.") }

        var changes: [AskChange] = [], same: [String] = []
        for other in AskMetric.allCases where other != metric && (data.sharesHealth || !other.isHealth) {
            var ignored = Result()
            let gaps = missing, seen = reading, spans = spans
            let now = values(other, in: span, &ignored), then = values(other, in: before, &ignored)
            // What isn't tracked is no gap in this answer.
            (missing, reading, self.spans) = (gaps, seen, spans)
            guard let now, let then, now.count >= TagPattern.minimum, then.count >= TagPattern.minimum else { continue }
            let change = AskChange(metric: other, now: now.map(\.value), before: then.map(\.value))
            if change.isClear { changes.append(change) } else { same.append(other.words) }
        }
        for change in AskChange.leading(changes) {
            read(.metric(change.metric))
            tell(change.metric, change.now, change.before, to: &result)
        }
        if changes.isEmpty { result.notes.append("Nothing else that Atlas tracks changed clearly.") }
        if !same.isEmpty { result.notes.append("As usual: \(same.joined(separator: ", ")).") }
        for pattern in (data.patterns[metric] ?? []).filter(\.isClear).sorted(by: { abs($0.difference) > abs($1.difference) }).prefix(3) {
            add("\(metric.words) on mornings after \"\(pattern.tag.rawValue)\", difference to other mornings", .metric(metric), .change, pattern.difference, metric.unit, nil, pattern.difference > 0 ? .more : .less, to: &result)
        }
        result.notes.append("These moved at the same time. That is no proof that one caused the other, and the answer has to say so.")
    }

    private mutating func propose(_ input: JSONValue, _ result: inout Result) throws {
        let found = try (input["entries"]?.list ?? []).map(entry)
        guard !found.isEmpty else { throw Refusal("There is no entry.") }
        entries += found.prefix(max(0, 12 - entries.count))
        result.notes.append("Atlas shows these entries to the person. Nothing is saved before they tap. Answer with one short sentence and without numbers.")
    }

    func entry(_ input: JSONValue) throws -> AskEntry {
        guard let day = input["date"]?.text.flatMap({ DayStamp(text: $0)?.date(calendar: data.calendar) }), day <= data.today, day >= data.day(60) else { throw Refusal("An entry needs a day in the last two months, such as \(stamp(data.today)).") }
        func amount(_ key: String, _ range: ClosedRange<Double>) throws -> Double {
            guard let amount = input[key]?.amount, range.contains(amount) else { throw Refusal("\(key) is missing or can't be right.") }
            return amount
        }
        let what: AskEntry.What
        switch input["kind"]?.text {
        case "food":
            guard let name = input["name"]?.text?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { throw Refusal("Food needs a name.") }
            what = try .food(name: String(name.prefix(120)), kcal: amount("calories", 0...5_000), proteinG: amount("protein_g", 0...400), carbsG: amount("carbs_g", 0...1_000), fatG: amount("fat_g", 0...500))
        case "water": what = try .drink(.water, amount: amount("amount", 1...5_000))
        case "caffeine": what = try .drink(.caffeine, amount: amount("amount", 1...1_000))
        case "workout": what = try .workout(workout(input))
        case "weight":
            let kg = try amount("amount", 1...900) * (input["unit"]?.text == "lb" ? Units.kgPerPound : 1)
            guard (25...350).contains(kg) else { throw Refusal("This weight can't be right.") }
            what = .weight(kg: kg)
        case "sleep": what = try .night(hours: input["amount"]?.amount == nil ? nil : amount("amount", 0...20))
        case "tag":
            guard let tag = input["tag"]?.text.flatMap(JournalTag.init(rawValue:)) else { throw Refusal("Unknown tag.") }
            what = .tag(tag)
        default: throw Refusal("Unknown kind of entry.")
        }
        var entry = AskEntry(what: what, day: day)
        entry.minute = input["time"]?.text.flatMap(Self.minute)
        entry.meal = input["meal"]?.text.flatMap { ["breakfast", "lunch", "dinner", "snack"].contains($0) ? $0 : nil }
        return entry
    }

    /// "07:30" as minutes after midnight.
    private static func minute(_ text: String) -> Int? {
        let parts = text.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2, (0..<24).contains(parts[0]), (0..<60).contains(parts[1]) else { return nil }
        return parts[0] * 60 + parts[1]
    }

    /// The tool set of the server doesn't know workouts. They only come from the reader of logs, in the units the person wrote.
    private func workout(_ input: JSONValue) throws -> AskWorkout {
        func text(_ value: JSONValue?, _ length: Int = 60) -> String? {
            value?.text.map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(length)) }.flatMap { $0.isEmpty ? nil : $0 }
        }
        /// A number outside its range was read wrong, so Atlas asks instead of keeping it.
        func number(_ value: JSONValue?, _ range: ClosedRange<Double>) -> Double? { value?.amount.flatMap { range.contains($0) ? $0 : nil } }
        let sports: [String: Discipline] = ["lifting": .lifting, "bouldering": .bouldering, "rope_climbing": .ropeClimbing, "running": .running, "swimming": .swimming, "cycling": .cycling]
        guard let sport = input["sport"]?.text.flatMap({ sports[$0] }) else { throw Refusal("Unknown sport.") }
        var workout = AskWorkout(discipline: sport, title: text(input["title"]) ?? "Workout")
        workout.seconds = number(input["minutes"], 0.5...1_440).map { Int(($0 * 60).rounded()) }
        workout.meters = number(input["distance"], 0.01...500_000).flatMap { distance in
            let meters: Double? = switch input["distance_unit"]?.text { case "km": distance * 1_000; case "mi": Units.km(miles: distance) * 1_000; case "yd": Units.meters(yards: distance); case "m": distance; default: nil }
            return meters.flatMap { (1...500_000).contains($0) ? $0 : nil }
        }
        workout.lifts = (input["exercises"]?.list ?? []).prefix(30).compactMap { row in
            guard let name = text(row["name"]) else { return nil }
            let sets = (row["sets"]?.list ?? []).prefix(30).flatMap { set -> [AskWorkout.LiftSet] in
                let kg = number(set["weight"], 0.1...2_000).map { set["unit"]?.text == "lb" ? Units.kg(pounds: $0) : $0 }
                let count = Int(number(set["count"], 1...20) ?? 1), reps = number(set["reps"], 1...500).map { Int($0.rounded()) }
                return (0..<count).map { _ in .init(reps: reps, kg: kg, rir: number(set["rir"], 0...10), seconds: number(set["seconds"], 1...3_600).map { Int($0.rounded()) }) }
            }
            return .init(name: name, muscle: text(row["muscle"], 30), sets: sets.isEmpty ? [.init()] : Array(sets.prefix(30)))
        }
        workout.climbs = (input["climbs"]?.list ?? []).prefix(40).compactMap { row in
            guard let grade = text(row["grade"], 10), let scale = GradeScale.allCases.first(where: { $0.isBouldering == (sport == .bouldering) && $0.level(of: grade) != nil }) ?? GradeScale.allCases.first(where: { $0.level(of: grade) != nil }) else { return nil }
            return .init(scale: scale, grade: scale == .vScale ? grade.uppercased() : grade.lowercased(), count: Int(number(row["count"], 1...60) ?? 1), outcome: row["outcome"]?.text.flatMap(ClimbOutcome.init(rawValue:)) ?? .send)
        }
        return workout
    }
}

/// How far a metric moved from the four weeks before.
struct AskChange: Sendable {
    let metric: AskMetric
    let now: [Double], before: [Double]

    /// In standard errors. Nil with too little to say.
    static func distance(_ one: [Double], _ other: [Double]) -> Double? {
        guard one.count > 1, other.count > 1 else { return nil }
        func mean(_ values: [Double]) -> Double { values.reduce(0, +) / Double(values.count) }
        func error(_ values: [Double]) -> Double {
            let middle = mean(values)
            return values.map { ($0 - middle) * ($0 - middle) }.reduce(0, +) / Double(values.count - 1) / Double(values.count)
        }
        let difference = mean(one) - mean(other)
        // Values that never differ would make every step infinite, so one percent of the mean is the least.
        let least = 0.01 * abs(mean(other))
        let error = max((error(one) + error(other)).squareRoot(), least)
        return error > 0 ? difference / error : nil
    }

    var distance: Double { Self.distance(now, before) ?? 0 }
    /// A dozen metrics are compared at once, and a day resembles the one before it. With this limit chance names a reason in
    /// about one of eleven weeks. With the usual limit of two it would be most weeks.
    var isClear: Bool { abs(distance) > 4.5 }

    /// At most three, the clearest first.
    static func leading(_ changes: [AskChange]) -> [AskChange] { Array(changes.sorted { abs($0.distance) > abs($1.distance) }.prefix(3)) }
}
