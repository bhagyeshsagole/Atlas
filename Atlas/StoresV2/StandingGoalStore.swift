import Foundation
import Observation

/// Targets without weeks: distance, running time, pace, a weight on the bar and sessions in a week.
/// They stay the rows of earlier versions, so an installed older version shows the same ones and nothing had to be copied.
@MainActor @Observable
final class StandingGoalStore {
    private(set) var goals: [StandingGoal] = []
    /// Nil until the server or the copy on this phone answered.
    private(set) var lastLoaded: Date?
    /// Why the last load or removal didn't work. The goals on screen stay.
    private(set) var problem: Problem?

    struct RunRow: Codable, Equatable, Sendable {
        var id: UUID, goalType: String, distanceKm: Double? = nil, seconds: Int? = nil, pace: Int? = nil, basis: String? = nil, basisValue: Double? = nil
        enum CodingKeys: String, CodingKey {
            case id, goalType = "goal_type", distanceKm = "target_distance_km", seconds = "target_duration_seconds", pace = "target_pace_sec_per_km", basis = "pace_basis", basisValue = "pace_basis_value"
        }
    }
    static let runs = RemoteTable<RunRow>(name: "run_goals", columns: "id,goal_type,target_distance_km,target_duration_seconds,target_pace_sec_per_km,pace_basis,pace_basis_value", order: "updated_at.desc,id")

    struct LiftRow: Codable, Equatable, Sendable {
        var id: UUID, exerciseId: UUID, pounds: Double, reps: Int, startPounds: Double, startedAt: DayStamp, achievedAt: DayStamp? = nil
        enum CodingKeys: String, CodingKey {
            case id, exerciseId = "exercise_id", pounds = "target_weight_lb", reps = "target_reps", startPounds = "starting_weight_lb", startedAt = "started_at", achievedAt = "achieved_at"
        }
    }
    static let lifts = RemoteTable<LiftRow>(name: "pr_goals", columns: "id,exercise_id,target_weight_lb,target_reps,starting_weight_lb,started_at,achieved_at", order: "started_at.desc,id")

    private struct RunWrite: Codable, Sendable {
        var id: UUID, userId: UUID, goalType: String, distanceKm: Double?, seconds: Int?, pace: Int?
        enum CodingKeys: String, CodingKey { case id, userId = "user_id", goalType = "goal_type", distanceKm = "target_distance_km", seconds = "target_duration_seconds", pace = "target_pace_sec_per_km" }
    }
    private static let runWrites = RemoteTable<RunWrite>(name: "run_goals", columns: "id,user_id,goal_type,target_distance_km,target_duration_seconds,target_pace_sec_per_km", order: "id", key: "user_id,goal_type")

    private struct LiftWrite: Codable, Sendable {
        var id: UUID, userId: UUID, exerciseId: UUID, pounds: Double, reps: Int, startPounds: Double, startedAt: DayStamp
        enum CodingKeys: String, CodingKey { case id, userId = "user_id", exerciseId = "exercise_id", pounds = "target_weight_lb", reps = "target_reps", startPounds = "starting_weight_lb", startedAt = "started_at" }
    }
    private static let liftWrites = RemoteTable<LiftWrite>(name: "pr_goals", columns: "id,user_id,exercise_id,target_weight_lb,target_reps,starting_weight_lb,started_at", order: "id", key: "user_id,exercise_id")

    private struct Rows: Codable, Equatable, Sendable { var runs: [RunRow] = [], lifts: [LiftRow] = [] }
    private var rows = Rows()
    private var isOpen = false
    @ObservationIgnored private let cache: DiskCache<Rows>
    @ObservationIgnored private var shown: [StandingGoal] = []
    /// The older pages ask the server themselves, so they hear about a change once it arrived there.
    @ObservationIgnored var changed: (() -> Void)?

    private let context: AthleteContext
    private let history: HistoryStore
    private let plans: GoalStore
    private let sessions: Sessions

    /// The weekly targets that the phone keeps. They belong to the device and have no row on the server.
    struct Sessions {
        var read: @MainActor () -> [TrackedWorkoutEntry]
        var write: @MainActor ([TrackedWorkoutEntry]) -> Void
        static var saved: Sessions { .init(read: { UserPreferences.shared.trackedWorkoutEntries }, write: { UserPreferences.shared.trackedWorkoutEntries = $0 }) }
    }

    init(_ context: AthleteContext, history: HistoryStore, plans: GoalStore, sessions: Sessions) {
        self.context = context
        self.history = history
        self.plans = plans
        self.sessions = sessions
        cache = DiskCache("standingGoals", context)
        follow()
    }

    // MARK: - Loading

    func load() async {
        if !isOpen {
            isOpen = true
            if let saved = await cache.read() { (rows, lastLoaded) = (saved.value, saved.date) }
        }
        let start = context.sync.mark
        do {
            await context.sync.settle()
            let backend = context.backend, mine = context.mine
            async let runs = backend.rows(Self.runs, [mine])
            async let lifts = backend.rows(Self.lifts, [mine])
            rows = try await merged(Rows(runs: runs, lifts: lifts), since: start)
            (lastLoaded, problem) = (context.now(), nil)
        } catch {
            guard let found = Problem(error) else { return }
            rows = await merged(rows, since: start)
            problem = found
        }
        await cache.write(rows, at: lastLoaded ?? context.now())
    }

    private func merged(_ found: Rows, since start: Int) async -> Rows {
        let old = Dictionary(found.runs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var runs = await context.sync.merged(found.runs, "run_goals", since: start) { $0.goalType }
        // A change sends no basis for the pace, and the server keeps the one it has.
        for index in runs.indices where runs[index].basis == nil { (runs[index].basis, runs[index].basisValue) = (old[runs[index].id]?.basis, old[runs[index].id]?.basisValue) }
        return Rows(runs: runs, lifts: await context.sync.merged(found.lifts, "pr_goals", since: start) { $0.exerciseId })
    }

    // MARK: - Changing

    /// Sets a target on this phone first and sends it then. A target that is there already gets the new number.
    func set(_ kind: StandingGoal.Kind, to target: Double) {
        guard target > 0, target.isFinite else { return }
        switch kind {
        case .sessions(let type):
            var entries = sessions.read()
            let count = min(max(Int(target.rounded()), 1), 14)
            if let index = entries.firstIndex(where: { $0.type == type }) { entries[index].weeklyTarget = count } else { entries.append(.init(type: type, weeklyTarget: count)) }
            return sessions.write(entries)
        case .lift(let exercise, let reps):
            let old = rows.lifts.first { $0.exerciseId == exercise }, best = best(exercise, reps: reps) ?? target
            let row = LiftRow(id: old?.id ?? EnduranceStore.linked(exercise, "goal-\(context.account)"), exerciseId: exercise, pounds: Units.pounds(kg: target), reps: reps,
                              startPounds: old?.startPounds ?? Units.pounds(kg: min(best, target)), startedAt: old?.startedAt ?? context.day(context.now()))
            rows.lifts = rows.lifts.filter { $0.exerciseId != exercise } + [row]
            context.sync.save(LiftWrite(id: row.id, userId: context.account, exerciseId: exercise, pounds: row.pounds, reps: reps, startPounds: row.startPounds, startedAt: row.startedAt), in: Self.liftWrites, id: exercise)
        case .distance, .runTime, .pace:
            guard let type = kind.runGoal else { return }
            // An older version can have written this kind under another name. Its row is the one to change.
            let old = rows.runs.first { RunGoalType(dbValue: $0.goalType) == type }
            var row = old ?? RunRow(id: EnduranceStore.linked(context.account, "run-goal-\(type.dbValue)"), goalType: type.dbValue)
            switch kind {
            case .runTime: row.seconds = Int(target.rounded())
            case .pace: row.pace = Int(target.rounded())
            default: row.distanceKm = target
            }
            rows.runs = [row] + rows.runs.filter { $0.goalType != row.goalType }
            context.sync.save(RunWrite(id: row.id, userId: context.account, goalType: row.goalType, distanceKm: row.distanceKm, seconds: row.seconds, pace: row.pace), in: Self.runWrites, id: row.goalType)
        }
        tellOlderPages()
    }

    /// Takes a target away for good. Ask first. Without a connection it stays, and `problem` says why.
    func remove(_ goal: StandingGoal) async {
        do {
            switch goal.kind {
            case .sessions(let type): return sessions.write(sessions.read().filter { $0.type != type })
            case .lift(let exercise, _):
                try await context.sync.delete(from: Self.lifts, id: exercise, [context.mine, .equals("exercise_id", exercise)])
                rows.lifts.removeAll { $0.exerciseId == exercise }
            case .distance, .runTime, .pace:
                // Both names of the kind go, or the older one would come back.
                for row in rows.runs where RunGoalType(dbValue: row.goalType) == goal.kind.runGoal {
                    try await context.sync.delete(from: Self.runs, id: row.goalType, [context.mine, .equals("goal_type", row.goalType)])
                    rows.runs.removeAll { $0.goalType == row.goalType }
                }
            }
            problem = nil
            tellOlderPages()
        } catch {
            problem = Problem(error) ?? problem
        }
    }

    private func tellOlderPages() {
        let rows = rows, date = lastLoaded ?? context.now()
        Task {
            await cache.write(rows, at: date)
            await context.sync.settle()
            changed?()
        }
    }

    // MARK: - Counting

    private func follow() {
        withObservationTracking { update() } onChange: { [weak self] in
            Task { @MainActor in self?.follow() }
        }
    }

    private func best(_ exercise: UUID, reps: Int) -> Double? { history.current.sets(of: exercise).filter { $0.kg > 0 && $0.reps >= reps }.map(\.kg).max() }

    private func update() {
        let log = history.current, now = context.now(), calendar = context.calendar
        let running = plans.plans.map(\.kind)
        let entries = sessions.read(), week = TrainingPeriod(length: .week, anchor: now, calendar: calendar).interval(now: now)
        let recent = log.workouts.filter { week.covers($0.startedAt) }.map { (type: $0.workoutType, subtype: $0.workoutSubtype) }
        var found = entries.map { entry in
            let done = entry.completed(in: recent, tracked: entries)
            return StandingGoal(id: entry.id, kind: .sessions(entry.type), target: Double(entry.weeklyTarget), current: Double(done), fraction: min(Double(done) / Double(max(entry.weeklyTarget, 1)), 1))
        }
        if !rows.runs.isEmpty {
            let runs = RunLog(log, calendar: calendar)
            // The newest row of a kind counts, like on the older pages.
            var seen: Set<RunGoalType> = []
            let goals = rows.runs.compactMap { row in RunGoalType(dbValue: row.goalType).flatMap { seen.insert($0).inserted ? row.goal($0) : nil } }
            found += goals.sorted { $0.type.order < $1.type.order }.compactMap { $0.standing(runs, now: now) }
        }
        for row in rows.lifts.sorted(by: { ($0.startedAt, $0.id.uuidString) < ($1.startedAt, $1.id.uuidString) }) {
            let target = Units.kg(pounds: row.pounds), start = Units.kg(pounds: row.startPounds), best = best(row.exerciseId, reps: row.reps)
            // A weight that was typed in the other unit comes back a few grams off.
            let isMet = best.map { $0 >= target - 0.05 } ?? false
            var goal = StandingGoal(id: row.id, kind: .lift(exercise: row.exerciseId, reps: row.reps), target: target, current: best,
                                    fraction: isMet ? 1 : best.map { target > start ? min(max(($0 - start) / (target - start), 0), 0.99) : 0 })
            if !isMet { goal.plan = (OneRepMax.epley.estimate(kg: target, reps: row.reps)?.kg).map { .init(kind: .lift(exercise: row.exerciseId), target: $0) } }
            found.append(goal)
        }
        for index in found.indices { found[index].isPlanned = found[index].plan.map { running.contains($0.kind) } ?? false }
        guard found != shown else { return }
        shown = found
        goals = found
    }
}

private extension StandingGoalStore.RunRow {
    func goal(_ type: RunGoalType) -> RunGoal {
        RunGoal(id: id, type: type, targetDistanceKm: distanceKm, targetDurationSeconds: seconds, targetPaceSecPerKm: pace, paceBasis: basis.flatMap(RunPaceBasis.init(dbValue:)), paceBasisValue: basisValue)
    }
}

private extension RunGoalType {
    var order: Int { Self.allCases.firstIndex(of: self) ?? 0 }
}

private extension StandingGoal.Kind {
    var runGoal: RunGoalType? {
        switch self {
        case .distance(.week): .distance
        case .distance(.month): .monthlyDistance
        case .distance(.year): .yearlyDistance
        case .runTime: .duration
        case .pace: .pace
        default: nil
        }
    }
}
