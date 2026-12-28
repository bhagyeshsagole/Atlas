import Foundation

/// What an answer shows beside its sentence. Every value comes from the person's own days or from a fact of the answer.
struct AskPicture: Codable, Equatable, Identifiable, Sendable {
    struct Point: Codable, Equatable, Sendable {
        let date: Date
        /// Nil for a time without an entry, which is never zero.
        let value: Double?
    }

    enum Step: String, Codable, Sendable { case day, week, month }

    struct Stretch: Codable, Equatable, Sendable {
        let step: Step
        let points: [Point]
        /// The mean of the points with a value.
        var mean: Double? {
            let known = points.compactMap(\.value)
            return known.isEmpty ? nil : known.reduce(0, +) / Double(known.count)
        }
        var hasEnough: Bool { points.count { ($0.value ?? 0) > 0 } > 1 }
    }

    enum Content: Codable, Equatable, Sendable {
        /// One metric over time. The page starts with `shown`, and the person can pick another stretch.
        case series(AskMetric, [Stretch], shown: Int)
        /// Two periods side by side.
        case versus(AskMetric, AskFact, AskFact)
        /// The pentagon of one day.
        case day(Date)
        /// Estimated maximums, one for each session.
        case lift(UUID, name: String, [Point])
        case goal(UUID)
        /// How much of a target is there.
        case share(now: AskFact, of: AskFact)
    }

    var id = UUID()
    let content: Content
}

/// Chooses the pictures of an answer. The assistant has no say in it.
enum AskPictures {
    static let most = 2

    /// `read` holds everything the tools returned. The assistant often names one number of a target or of a day, and the picture needs the others too.
    static func make(_ facts: [AskFact], read: [AskFact] = [], question: String, isGeneral: Bool = false, data: AskData) -> [AskPicture] {
        // "What did I do yesterday?" is about the whole day, whatever the answer names first.
        if AskMetric(in: question) == nil, let one = facts.first, one.figure == .value, let days = one.days, days.start == days.end,
           read.contains(where: { $0.figure == .value && $0.days == days && $0.subject != one.subject }) { return [AskPicture(content: .day(days.start))] }
        var found: [AskPicture.Content] = [], seen: [AskFact.Subject] = []
        for fact in facts where found.count < most && !seen.contains(fact.subject) {
            let all = facts.filter { $0.subject == fact.subject }
            guard let content = content(fact, all, facts, read, data), !found.contains(content) else { continue }
            seen.append(fact.subject)
            found.append(content)
        }
        // An answer without numbers still shows what the question was about, when Atlas has it.
        if facts.isEmpty, let metric = AskMetric(in: question), let series = series(metric, around: nil, data) { found = [series] }
        return found.map { AskPicture(content: $0) }
    }

    private static func content(_ fact: AskFact, _ all: [AskFact], _ facts: [AskFact], _ read: [AskFact], _ data: AskData) -> AskPicture.Content? {
        switch fact.subject {
        case .metric(let metric):
            // Several numbers of one day are the day itself.
            if fact.figure == .value, let day = fact.days?.start, facts.count(where: { $0.figure == .value && $0.days?.start == day && $0.subject != fact.subject }) >= 1 { return .day(day) }
            let periods = all.filter { ($0.figure == .mean || $0.figure == .total) && $0.days != nil }
            if let one = periods.first, let other = periods.first(where: { $0.figure == one.figure && $0.days != one.days }), let a = one.days, let b = other.days, a.end < b.start || b.end < a.start {
                return a.start < b.start ? .versus(metric, one, other) : .versus(metric, other, one)
            }
            return series(metric, around: fact.days, data)
        case .exercise(let id, let name):
            guard let lift = data.lifts.first(where: { $0.id == id }) else { return nil }
            let points = lift.points.sorted { $0.date < $1.date }.compactMap { point in point.oneRepMax.map { AskPicture.Point(date: point.date, value: $0) } }.suffix(16)
            return points.count > 1 ? .lift(id, name: name, Array(points)) : nil
        case .goal(let id, _): return data.plans.contains { $0.id == id } ? .goal(id) : nil
        case .target:
            let known = all + read.reversed().filter { $0.subject == fact.subject }
            guard let now = known.first(where: { $0.figure == .now }), let target = known.first(where: { $0.figure == .target }), target.value.amount > 0 else { return nil }
            return .share(now: now, of: target)
        case .workout: return fact.days.map { .day($0.start) }
        }
    }

    /// Two weeks by day, eight weeks and six months. It starts with the one that fits the period of the answer.
    static func series(_ metric: AskMetric, around days: DateInterval?, _ data: AskData) -> AskPicture.Content? {
        guard let series = data.series[metric], let since = series.since else { return nil }
        let stretches = [stretch(metric, .day, 14), stretch(metric, .week, 8), stretch(metric, .month, 6)]
        let back = days.map { data.calendar.dateComponents([.day], from: $0.start, to: data.today).day ?? 0 } ?? 0
        let wanted = back <= 14 ? 0 : back <= 56 ? 1 : 2
        guard let shown = [wanted, 0, 1, 2].first(where: { stretches[$0].hasEnough }) else { return nil }
        return .series(metric, stretches, shown: shown)

        func stretch(_ metric: AskMetric, _ step: AskPicture.Step, _ count: Int) -> AskPicture.Stretch {
            let calendar = data.calendar, unit: Calendar.Component = step == .day ? .day : step == .week ? .weekOfYear : .month
            let current = step == .day ? data.today : step == .week ? calendar.mondayWeek(of: data.today)?.start ?? data.today : calendar.dateInterval(of: .month, for: data.today)?.start ?? data.today
            let points = (0..<count).reversed().map { back -> AskPicture.Point in
                let start = calendar.startOfDay(for: calendar.date(byAdding: unit, value: -back, to: current) ?? current), end = calendar.date(byAdding: unit, value: 1, to: start) ?? start
                let first = calendar.startOfDay(for: since)
                guard end > first else { return .init(date: start, value: nil) }
                let values = series.days.filter { $0.key >= start && $0.key < end }.map(\.value)
                if metric.addsUp { return .init(date: start, value: values.reduce(0, +)) }
                return .init(date: start, value: values.isEmpty ? nil : values.reduce(0, +) / Double(values.count))
            }
            return .init(step: step, points: points)
        }
    }
}

extension AskMetric {
    /// The first metric that a question names in plain words. Only used to pick a picture.
    init?(in question: String) {
        let words = " " + question.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") + " "
        guard let found = Self.names.compactMap({ metric, names in names.compactMap { words.range(of: " \($0)")?.lowerBound }.min().map { (metric, $0) } }).min(by: { $0.1 < $1.1 }) else { return nil }
        self = found.0
    }

    private static let names: [(AskMetric, [String])] = [
        (.sleep, ["sleep", "slept", "bed ", "bedtime", "night"]), (.hrv, ["hrv", "heart rate variability"]), (.restingPulse, ["resting heart", "resting pulse", "rhr", "pulse"]), (.breathing, ["breathing", "respiratory"]),
        (.weight, ["body weight", "bodyweight", "weigh ", "weight "]), (.strain, ["strain"]), (.strapRecovery, ["whoop recovery"]), (.energy, ["calorie", "kcal", "food", "eat ", "ate ", "eating"]), (.protein, ["protein"]),
        (.water, ["water", "hydrat"]), (.caffeine, ["caffeine", "coffee"]), (.load, ["load", "tired", "overtrain"]), (.sets, ["sets"]), (.lifted, ["volume"]), (.distance, ["run ", "running", "ran ", "mileage"]), (.climbs, ["climb"]),
        (.workouts, ["workout", "train"]),
    ]
}
