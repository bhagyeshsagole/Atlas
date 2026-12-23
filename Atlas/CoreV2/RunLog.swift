import Foundation

/// The athlete's runs, each one once, and what they add up to.
struct RunLog {
    struct Run: Identifiable, Equatable {
        let id: UUID
        let start: Date
        var seconds: Int?
        /// Nil when neither Apple Health nor Atlas has a distance.
        var km: Double?
        var paceSecPerKm: Int?
        /// `easy`, `tempo` and so on.
        var subtype: String?
    }

    /// Newest first.
    let runs: [Run]
    var calendar: Calendar = .current

    /// A watch and a phone can record one run with starts a few seconds apart. The one with a distance stays.
    init(_ runs: [Run], calendar: Calendar = .current) {
        self.calendar = calendar
        self.runs = runs.sorted { $0.start > $1.start }.reduce(into: []) { kept, run in
            guard let last = kept.last, last.start.timeIntervalSince(run.start) <= 90 else { return kept.append(run) }
            if last.km == nil, run.km != nil { kept[kept.count - 1] = run }
        }
    }

    func runs(in interval: DateInterval) -> [Run] { runs.filter { interval.covers($0.start) } }

    static func km(_ runs: [Run]) -> Double { runs.compactMap(\.km).reduce(0, +) }
    static func seconds(_ runs: [Run]) -> Int { runs.compactMap(\.seconds).reduce(0, +) }

    /// Total time over total distance.
    static func pace(_ runs: [Run]) -> Int? { ProgressViewModel.pace(of: runs.map { ($0.km ?? 0, $0.paceSecPerKm) }) }

    var longest: Run? { runs.filter { $0.km != nil }.max { ($0.km ?? 0) < ($1.km ?? 0) } }
    var longestTime: Run? { runs.filter { ($0.seconds ?? 0) > 0 }.max { ($0.seconds ?? 0) < ($1.seconds ?? 0) } }
    /// Best average pace over at least a kilometer.
    var fastest: Run? {
        runs.filter { ($0.km ?? 0) >= 1 && ($0.paceSecPerKm ?? 0) > 0 }.min { ($0.paceSecPerKm ?? 0) < ($1.paceSecPerKm ?? 0) }
    }

    // MARK: - Race distances

    enum Race: Double, CaseIterable, Identifiable {
        case m400 = 0.4, halfMile = 0.804672, k1 = 1, mile = 1.609344, miles2 = 3.218688, k5 = 5, k10 = 10, k15 = 15
        case miles10 = 16.09344, half = 21.0975, marathon = 42.195
        var id: Double { rawValue }
        var km: Double { rawValue }
    }

    struct RaceTime: Equatable {
        let run: Run
        /// For the race distance at the average pace of the run.
        let seconds: Int
        /// True when the run was more than 1% longer or shorter than the race. The time is then a projection, not a record.
        let isEstimate: Bool
    }

    /// From the runs that were 85% to 120% of the distance.
    func best(_ race: Race) -> RaceTime? {
        runs.compactMap { run -> RaceTime? in
            guard let km = run.km, let seconds = run.seconds, seconds > 0, (race.km * 0.85)...(race.km * 1.2) ~= km else { return nil }
            return RaceTime(run: run, seconds: Int((Double(seconds) * race.km / km).rounded()), isEstimate: abs(km / race.km - 1) > 0.01)
        }.min { $0.seconds < $1.seconds }
    }

    // MARK: - Goals

    struct Progress: Equatable {
        /// Kilometers, seconds or seconds per kilometer, as the goal has it.
        let current: Double
        let target: Double
        /// From 0 to 1.
        let fraction: Double
        var isMet: Bool { fraction >= 1 }
    }

    /// Distance and time count this week, this month or this year. Pace is the average of the last 28 days.
    /// Nil without a usable target, or without a recent run for a pace goal.
    func progress(toward goal: RunGoal, now: Date = .now) -> Progress? {
        func sum(_ length: TrainingPeriod.Length) -> [Run] {
            runs(in: TrainingPeriod(length: length, anchor: now, calendar: calendar).interval(now: now))
        }
        func reach(_ current: Double, _ target: Double?) -> Progress? {
            target.flatMap { $0 > 0 ? Progress(current: current, target: $0, fraction: min(max(current / $0, 0), 1)) : nil }
        }
        switch goal.type {
        case .distance: return reach(Self.km(sum(.week)), goal.targetDistanceKm)
        case .monthlyDistance: return reach(Self.km(sum(.month)), goal.targetDistanceKm)
        case .yearlyDistance: return reach(Self.km(sum(.year)), goal.targetDistanceKm)
        case .duration: return reach(Double(Self.seconds(sum(.week))), goal.targetDurationSeconds.map(Double.init))
        case .pace:
            guard let target = goal.targetPaceSecPerKm, target > 0,
                  let start = calendar.date(byAdding: .day, value: -28, to: now),
                  let pace = Self.pace(runs.filter { $0.start > start && $0.start <= now }) else { return nil }
            return Progress(current: Double(pace), target: Double(target), fraction: min(Double(target) / Double(pace), 1))
        }
    }
}

extension ProgressViewModel {
    var runLog: RunLog {
        RunLog(workouts.filter { $0.workoutType == "run" }.map { run in
            let stats = runStats(for: run.id)
            return .init(id: run.id, start: run.startedAt, seconds: run.durationSeconds,
                         km: stats.flatMap { $0.distanceKm > 0 ? $0.distanceKm : nil },
                         paceSecPerKm: stats?.avgPaceSecPerKm, subtype: run.workoutSubtype)
        })
    }
}

// MARK: - Typed goals

/// What an athlete types for a running goal, in the units they chose. Nil means it can't be saved as it is.
enum RunGoalInput {
    private static func kmPerUnit(_ unit: String) -> Double { unit == "mi" ? 1.609344 : 1 }

    static func distanceKm(_ text: String, unit: String, locale: Locale = .current) -> Double? {
        TypedNumber.value(text, locale: locale).flatMap { $0 > 0 ? $0 * kmPerUnit(unit) : nil }
    }

    static func seconds(minutes text: String, locale: Locale = .current) -> Int? {
        TypedNumber.value(text, locale: locale).flatMap { (1..<100_000) ~= $0 ? Int(($0 * 60).rounded()) : nil }
    }

    /// Minutes and seconds for one mile or kilometer, such as 8:30.
    static func paceSecPerKm(_ text: String, unit: String) -> Int? {
        let parts = text.trimmed.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[1].count == 2, let minutes = Int(parts[0]), let seconds = Int(parts[1]),
              (0..<60) ~= seconds, (1..<100) ~= minutes else { return nil }
        return Int((Double(minutes * 60 + seconds) / kmPerUnit(unit)).rounded())
    }

    /// The pace per mile or kilometer. Two mile paces can share one saved value, because goals are kept in whole seconds
    /// per kilometer. The one that ends in 0 or 5 wins, so 7:30 doesn't come back as 7:31.
    static func pace(_ secPerKm: Int, unit: String) -> String {
        let exact = Int((Double(secPerKm) * kmPerUnit(unit)).rounded())
        let seconds = [exact, exact - 1, exact + 1].first {
            $0 % 5 == 0 && Int((Double($0) / kmPerUnit(unit)).rounded()) == secPerKm
        } ?? exact
        return "\(seconds / 60):" + String(format: "%02d", seconds % 60)
    }
}
