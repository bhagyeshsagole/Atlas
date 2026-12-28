import Foundation

/// The week, month or year on a trends screen. Weeks start on Monday.
struct TrainingPeriod: Equatable {
    enum Length: String, Codable, CaseIterable, Identifiable {
        case week, month, year
        /// The last 12 calendar months with the current one. The app doesn't load older training.
        case overall
        var id: Self { self }
    }

    var length: Length
    var anchor: Date
    var calendar: Calendar = .current

    /// The end is the start of the next period.
    func interval(now: Date = .now) -> DateInterval {
        let found = switch length {
        case .week: calendar.mondayWeek(of: anchor)
        case .month: calendar.dateInterval(of: .month, for: anchor)
        case .year: calendar.dateInterval(of: .year, for: anchor)
        case .overall:
            calendar.dateInterval(of: .month, for: now).flatMap { month in
                calendar.date(byAdding: .month, value: -11, to: month.start).map { DateInterval(start: $0, end: month.end) }
            }
        }
        return found ?? DateInterval(start: anchor, duration: 0)
    }

    /// One interval for each bar: days of a week, seven-day blocks from the first of a month, or months.
    func bars(now: Date = .now) -> [DateInterval] {
        let whole = interval(now: now)
        let step: DateComponents = switch length {
        case .week: DateComponents(day: 1)
        case .month: DateComponents(day: 7)
        case .year, .overall: DateComponents(month: 1)
        }
        var bars: [DateInterval] = []
        var start = whole.start
        while start < whole.end, let next = calendar.date(byAdding: step, to: start), next > start {
            bars.append(DateInterval(start: start, end: min(next, whole.end)))
            start = next
        }
        return bars
    }

    func moved(by count: Int) -> TrainingPeriod {
        let unit: Calendar.Component? = switch length {
        case .week: .weekOfYear
        case .month: .month
        case .year: .year
        case .overall: nil
        }
        guard let unit, let date = calendar.date(byAdding: unit, value: count, to: interval().start) else { return self }
        var next = self
        next.anchor = date
        return next
    }

    func canGoForward(now: Date = .now) -> Bool { length != .overall && interval(now: now).end <= now }

    /// False when nothing before this period was loaded, so an empty chart can't pass for a year without training.
    func canGoBack(loadedFrom: Date) -> Bool { length != .overall && interval().start > loadedFrom }
}

extension DateInterval {
    /// `contains` counts the end as inside, which would put midnight in two bars.
    func covers(_ date: Date) -> Bool { start <= date && date < end }
}

extension Calendar {
    /// The days of a month for a grid whose first column is Monday, with the empty cells before the first day.
    func monthGrid(of date: Date) -> (blanks: Int, days: [Date]) {
        guard let month = dateInterval(of: .month, for: date),
              let count = range(of: .day, in: .month, for: date)?.count else { return (0, []) }
        let blanks = (component(.weekday, from: month.start) + 5) % 7
        return (blanks, (0..<count).compactMap { self.date(byAdding: .day, value: $0, to: month.start) })
    }
}

// MARK: - Totals

/// What the athlete did in one kind of training, for a day, a month or any other set of workouts.
struct ActivityTotal: Identifiable, Equatable {
    /// `run`, `lift` and so on, as in `ProgressWorkout.workoutType`.
    let type: String
    var workouts = 0
    var minutes = 0
    /// Nil when no workout of this kind has a distance.
    var distanceKm: Double?
    /// Total time over total distance, so a long run weighs more than a short one.
    var paceSecPerKm: Int?
    var sets = 0
    var exercises = 0
    var id: String { type }

    static let order = ["run", "lift", "climb", "swim", "cycle", "stretch", "walk"]
}

extension ProgressWorkout {
    /// The recorded duration, or else the time between start and end. Zero when neither is known.
    var minutes: Int {
        if let durationSeconds, durationSeconds > 0 { return max(1, durationSeconds / 60) }
        return endedAt.map { max(0, Int($0.timeIntervalSince(startedAt) / 60)) } ?? 0
    }
}

extension ProgressViewModel {
    /// One entry for each kind of training, in the order the app always lists them.
    func totals(of workouts: [ProgressWorkout]) -> [ActivityTotal] {
        let groups = Dictionary(grouping: workouts, by: \.workoutType)
        let rank = { (type: String) in (ActivityTotal.order.firstIndex(of: type) ?? .max, type) }
        return groups.keys.sorted { rank($0) < rank($1) }.map { type in
            let group = groups[type] ?? []
            var total = ActivityTotal(type: type, workouts: group.count, minutes: group.map(\.minutes).reduce(0, +))
            let runs = group.compactMap { runStats(for: $0.id) }.filter { $0.distanceKm > 0 }
            total.distanceKm = runs.isEmpty ? nil : runs.map(\.distanceKm).reduce(0, +)
            total.paceSecPerKm = Self.pace(of: runs.map { ($0.distanceKm, $0.avgPaceSecPerKm) })
            let lifts = group.compactMap { liftStats(for: $0.id) }
            total.sets = lifts.map(\.totalSets).reduce(0, +)
            total.exercises = lifts.map(\.exerciseCount).reduce(0, +)
            return total
        }
    }

    nonisolated static func pace(of runs: [(km: Double, pace: Int?)]) -> Int? {
        let timed = runs.compactMap { run in run.pace.flatMap { $0 > 0 && run.km > 0 ? (km: run.km, pace: Double($0)) : nil } }
        guard !timed.isEmpty else { return nil }
        return Int((timed.map { $0.km * $0.pace }.reduce(0, +) / timed.map(\.km).reduce(0, +)).rounded())
    }

    /// Totals for each month that was loaded, newest first.
    func months(now: Date = .now, calendar: Calendar = .current) -> [(month: Date, totals: [ActivityTotal])] {
        var months: [(Date, [ActivityTotal])] = []
        var date = now
        while let month = calendar.dateInterval(of: .month, for: date), month.start >= Self.loadedFrom(now: now, calendar: calendar) {
            months.append((month.start, totals(of: workouts.filter { month.covers($0.startedAt) })))
            guard let previous = calendar.date(byAdding: .month, value: -1, to: month.start) else { break }
            date = previous
        }
        return months
    }
}

// MARK: - Streak

/// Weeks in a row with something logged, counted from Monday.
struct WeekStreak: Equatable {
    /// Ends with the current week. Zero until something is logged this week, as on the dashboard.
    private(set) var weeks = 0
    /// The Monday the streak began. Nil without a streak.
    private(set) var since: Date?
    /// The unbroken weeks up to last Sunday. When `weeks` is zero, one workout this week continues them.
    private(set) var weeksToContinue = 0
    /// Entries in the streak, and the most in one of its weeks.
    private(set) var entries = 0
    private(set) var bestWeek = 0

    var perWeek: Double { weeks == 0 ? 0 : Double(entries) / Double(weeks) }

    init(_ dates: [Date], now: Date = .now, calendar: Calendar = .current) {
        let counts = Dictionary(grouping: dates) { calendar.mondayWeek(of: $0)?.start ?? $0 }.mapValues(\.count)
        guard let current = calendar.mondayWeek(of: now)?.start else { return }
        func previous(_ week: Date) -> Date? { calendar.date(byAdding: .day, value: -7, to: week) }

        var week = previous(current)
        while let start = week, counts[start] != nil {
            weeksToContinue += 1
            week = previous(start)
        }
        guard counts[current] != nil else { return }
        weeks = weeksToContinue + 1
        since = calendar.date(byAdding: .day, value: -7 * weeksToContinue, to: current)
        let inStreak = counts.filter { $0.key >= since ?? current && $0.key <= current }.values
        entries = inStreak.reduce(0, +)
        bestWeek = inStreak.max() ?? 0
    }
}

// MARK: - Weekly targets

extension TrackedWorkoutEntry {
    /// Workouts of this kind in the list. A HIIT session from Apple Health counts as strength only
    /// while the athlete doesn't track HIIT by itself.
    func completed(in workouts: [WorkoutRow], tracked: [TrackedWorkoutEntry]) -> Int {
        completed(in: workouts.map { (type: $0.workout_type, subtype: $0.workout_subtype) }, tracked: tracked)
    }

    func completed(in workouts: [(type: String, subtype: String?)], tracked: [TrackedWorkoutEntry]) -> Int {
        let tracksHIIT = tracked.contains { $0.type == .hiit }
        return workouts.filter { workout in
            let isHIIT = workout.type == "hiit" || workout.subtype == "hiit"
            return switch type {
            case .hiit: isHIIT
            case .strength: workout.type == "lift" && !(isHIIT && tracksHIIT)
            case .cycling: ["cycle", "cycling"].contains(workout.type)
            default: workout.type == type.rawValue
            }
        }.count
    }
}
