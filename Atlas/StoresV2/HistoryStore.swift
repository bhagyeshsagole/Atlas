import Foundation
import Observation

/// Everything the engines need from the whole training log, worked out once for each load.
struct History: Sendable {
    var workouts: [Tables.WorkoutRow] = []
    var extras: [UUID: Tables.ExtrasRow] = [:]
    var exercises: [UUID: Tables.ExerciseRow] = [:]
    var movements: [UUID: Movement] = [:]
    var sets: [StrengthSet] = []
    var climbs: [ClimbEntry] = []
    var runs: [RunRecord] = []
    var log = StrengthLog([])
    /// Which exercises are one lift. The sets keep the exercise they were logged with.
    var lifts = SameLifts()
    /// What a strap recorded, whether or not somebody logged it.
    private(set) var strap: [RecordedSession] = []
    /// Pairs that look like one lift and wait for the person's answer.
    var matches: [LiftMatch] = []
    var loads: [SessionLoad] = []
    var facts: [SessionFacts] = []

    struct Rows: Codable, Equatable, Sendable {
        var workouts: [Tables.WorkoutRow] = []
        var sets: [Tables.SetRow] = []
        var climbs: [Tables.ClimbRow] = []
        var runs: [Tables.RunRow] = []
        var extras: [Tables.ExtrasRow] = []
        var exercises: [Tables.ExerciseRow] = []
        var wearable: [Tables.WearableWorkoutRow] = []
        /// When the sets, climbs and runs before the recent part were last read. Nil until then.
        var olderReadAt: Date?

        /// Everything on screen is the same. The day the older part was read doesn't matter, and the cache keeps milliseconds.
        func sameTraining(as other: Rows) -> Bool {
            var other = other
            other.olderReadAt = olderReadAt
            return self == other
        }

        /// The same workouts before a date, none of them changed. The cache keeps milliseconds and the server more, so the times only have to be close.
        func agrees(with other: Rows, before date: Date) -> Bool {
            func changes(_ rows: Rows) -> [UUID: Date] {
                Dictionary(rows.workouts.filter { $0.startedAt < date }.map { ($0.id, $0.updatedAt ?? .distantPast) }, uniquingKeysWith: { _, last in last })
            }
            let mine = changes(self), theirs = changes(other)
            return mine.count == theirs.count && mine.allSatisfy { id, date in theirs[id].map { abs($0.timeIntervalSince(date)) < 0.01 } == true }
        }

        /// Adds what belongs to workouts before a date. A workout that has moved to a later day brings its own answer.
        mutating func addDetails(of old: Rows, before date: Date) {
            let recent = Set(workouts.filter { $0.startedAt >= date }.map(\.id)), strap = Set(wearable.map(\.id))
            sets += old.sets.filter { $0.workouts.startedAt < date && !recent.contains($0.workoutId) }
            climbs += old.climbs.filter { $0.loggedAt < date && !recent.contains($0.workoutId) }
            runs += old.runs.filter { $0.workouts.startedAt < date && !recent.contains($0.workoutId) }
            wearable += old.wearable.filter { $0.startedAt < date && !strap.contains($0.id) }
        }
    }

    init() {}

    init(_ rows: Rows, races: Set<UUID> = [], links: [ExerciseLink] = [], formula: OneRepMax = .epley, bodyweight: Double? = nil) {
        workouts = rows.workouts.sorted { $0.startedAt < $1.startedAt }
        extras = Dictionary(rows.extras.map { ($0.workoutId, $0) }, uniquingKeysWith: { _, new in new })
        exercises = Dictionary(rows.exercises.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
        movements = exercises.mapValues(\.movement)
        sets = rows.sets.compactMap(Self.strengthSet)
        climbs = rows.climbs.compactMap(Self.climb)
        let extras = extras
        runs = rows.runs.compactMap { Self.run($0, extras: extras[$0.workoutId], isRace: races.contains($0.workoutId)) }
        var sessions: [UUID: Set<UUID>] = [:]
        for set in sets { sessions[set.exercise, default: []].insert(set.workout) }
        let known = rows.exercises.map { SameLifts.Exercise(id: $0.id, name: $0.name, sessions: sessions[$0.id]?.count ?? 0) }
        lifts = SameLifts(known, links: links)
        matches = LiftMatch.all(known, movements: movements, lifts: lifts, links: links)
        log = StrengthLog(sets, lifts: lifts, formula: formula, bodyweight: bodyweight)
        summarize(rows)
    }

    /// The sets of a lift, whichever of its names they were logged under.
    func sets(of exercise: UUID) -> [StrengthSet] {
        let all = lifts.all(exercise)
        return sets.filter { all.contains($0.exercise) }
    }

    static func strengthSet(_ row: Tables.SetRow) -> StrengthSet? {
        guard row.reps != nil || row.seconds != nil, let kg = row.weightKg ?? row.weightLb.map(Units.kg(pounds:)) ?? (row.loadKind == nil ? 0 : nil) else { return nil }
        let kind = row.setKind.flatMap(SetKind.init(rawValue:)) ?? (row.isWarmup ? .warmup : .normal)
        // Older sets have no load type. A set without weight was done with body weight.
        let load = row.loadKind.flatMap(LoadKind.init(rawValue:)) ?? (kg == 0 ? .bodyweight : .external)
        return StrengthSet(id: row.id, workout: row.workoutId, exercise: row.exerciseId, date: row.workouts.startedAt, kg: kg, reps: row.reps ?? 0,
                           rir: row.rir ?? row.rpe.flatMap(StrengthSet.rir), kind: row.isWarmup ? .warmup : kind, load: load,
                           side: row.side.flatMap(StrengthSet.Side.init(rawValue:)) ?? .both, seconds: row.seconds, group: row.setGroup)
    }

    static func climb(_ row: Tables.ClimbRow) -> ClimbEntry? {
        // Color grades have no scale, because each gym has its own.
        guard let scale = GradeScale(rawValue: row.gradeSystem) else { return nil }
        let outcome = row.outcome.flatMap(ClimbOutcome.init(rawValue:)) ?? (row.result == "flash" ? .flash : row.result == "send" ? .send : .attempt)
        return ClimbEntry(id: row.id, session: row.workoutId, date: row.loggedAt, scale: scale, grade: ClimbingGradeSystem.baseGrade(row.grade),
                          mode: row.climbMode.flatMap(ClimbMode.init(rawValue:)), place: row.place.flatMap(ClimbPlace.init(rawValue:)),
                          outcome: outcome, attempts: row.attempts, project: row.projectId, highPoint: row.highPoint, meters: row.meters)
    }

    static func run(_ row: Tables.RunRow, extras: Tables.ExtrasRow?, isRace: Bool) -> RunRecord? {
        let seconds = row.workouts.durationSeconds.map(Double.init) ?? row.avgPaceSecPerKm.map { Double($0) * row.distanceKm }
        guard row.distanceKm > 0, let seconds, seconds > 0 else { return nil }
        // Atlas knows a run was recorded only when it came from Apple Health.
        let source: RunRecord.Source = isRace || row.workouts.workoutSubtype == "race" ? .race : row.workouts.appleHealthId != nil ? .watch : .manual
        return RunRecord(id: row.workoutId, date: row.workouts.startedAt, meters: row.distanceKm * 1_000, seconds: seconds, source: source, shoe: extras?.shoeId)
    }

    private mutating func summarize(_ rows: Rows) {
        let setsByWorkout = Dictionary(grouping: sets, by: \.workout)
        let climbsByWorkout = Dictionary(grouping: climbs, by: \.session)
        let runByWorkout = Dictionary(rows.runs.map { ($0.workoutId, $0) }, uniquingKeysWith: { first, _ in first })
        let eachHand = Set(rows.sets.filter(\.isEachHand).map(\.id))
        var records: [UUID: Int] = [:]
        for record in log.records.values.joined() where record.previous != nil { records[record.workout, default: 0] += 1 }

        var recorded: [RecordedSession] = [], byID: [UUID: SessionLoad] = [:]
        for workout in workouts {
            let scale = climbsByWorkout[workout.id]?.first?.scale
            guard let discipline = Discipline(workoutType: workout.workoutType, subtype: workout.workoutSubtype ?? (scale?.isBouldering == false ? "sport" : nil)) else { continue }
            let minutes = max(0, workout.seconds ?? 0) / 60
            let extra = extras[workout.id], mine = setsByWorkout[workout.id] ?? [], tries = climbsByWorkout[workout.id] ?? []
            let working = mine.filter(\.kind.isWorking)

            var load = SessionLoad(id: workout.id, discipline: discipline, start: workout.startedAt, minutes: minutes, effort: extra?.effort)
            for set in working {
                for region in movements[set.exercise]?.regions ?? [] { load.sets[region, default: 0] += 1 }
            }
            load.isHard = (extra?.effort ?? 0) >= 8 || working.contains { ($0.rir ?? 10) <= 1 } || ["speed", "tempo", "race"].contains(workout.workoutSubtype ?? "")
            byID[workout.id] = load
            recorded.append(RecordedSession(id: workout.id, type: workout.workoutType, source: workout.appleHealthId == nil ? .manual : .appleWatch,
                                            start: workout.startedAt, end: workout.startedAt.addingTimeInterval(minutes * 60), hasDetail: true))

            var fact = SessionFacts(id: workout.id, date: workout.startedAt, discipline: discipline, minutes: minutes)
            if !working.isEmpty {
                fact.volumeKg = working.map { $0.volume * (eachHand.contains($0.id) ? 2 : 1) }.reduce(0, +)
                fact.sets = working.count
            }
            fact.meters = runByWorkout[workout.id].map { $0.distanceKm * 1_000 } ?? extra?.swim.map { Double($0.lengths.count) * $0.course.metersPerLength }
            let climbed = tries.compactMap { climb in climb.meters.map { $0 * Double(climb.outcome.isSend ? 1 : 0) } }
            fact.climbedMeters = climbed.isEmpty ? nil : climbed.reduce(0, +)
            fact.sends = tries.isEmpty ? nil : tries.filter(\.outcome.isSend).count
            fact.records = records[workout.id] ?? 0
            fact.song = extra?.song
            facts.append(fact)
        }

        // A strap can record a session that nobody logged. It counts once, and only when no Atlas workout covers it.
        strap = rows.wearable.compactMap { row -> RecordedSession? in
            Self.discipline(sport: row.sport).map { discipline in
                RecordedSession(id: row.id, type: Self.workoutType(discipline), source: .whoop, start: row.startedAt, end: row.endedAt,
                                energyKcal: row.energyKcal, distanceKm: row.distanceM.map { $0 / 1_000 }, averageHeartRate: row.averageHeartRate, discipline: discipline)
            }
        }
        let straps = Dictionary(rows.wearable.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for merged in strap.isEmpty ? [] : SessionMerge.merge(recorded + strap) where byID[merged.session.id] == nil {
            guard let row = straps[merged.session.id], let discipline = Self.discipline(sport: row.sport) else { continue }
            byID[row.id] = SessionLoad(id: row.id, discipline: discipline, start: row.startedAt, minutes: merged.session.minutes)
        }
        loads = byID.values.sorted { ($0.start, $0.id.uuidString) < ($1.start, $1.id.uuidString) }
    }

    /// WHOOP names its sports in plain words. A name Atlas doesn't know is left out.
    static func discipline(sport: String?) -> Discipline? {
        guard let sport = sport?.lowercased() else { return nil }
        let words: [(Discipline, [String])] = [
            (.triathlon, ["triathlon"]), (.lifting, ["lift", "strength", "powerlifting", "bodybuilding"]), (.bouldering, ["climb", "boulder"]),
            (.swimming, ["swim"]), (.cycling, ["cycl", "bik", "spin"]), (.running, ["run"]),
        ]
        return words.first { $0.1.contains { sport.contains($0) } }?.0
    }

    static func workoutType(_ discipline: Discipline) -> String {
        switch discipline {
        case .lifting: "lift"
        case .bouldering, .ropeClimbing: "climb"
        case .running: "run"
        case .swimming: "swim"
        case .cycling, .triathlon: "other"
        }
    }
}

/// Loads the athlete's training once for every screen that needs it.
@MainActor @Observable
final class HistoryStore {
    private(set) var state = ViewState<History>.loading
    private(set) var lastLoaded: Date?
    /// Changes when the numbers do.
    private(set) var revision = 0

    var current: History { state.value ?? History() }

    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var rows = History.Rows() {
        didSet {
            edits += 1
            let found = rows.wearable.sorted { $0.startedAt < $1.startedAt }
            if found != strapWorkouts { strapWorkouts = found }
        }
    }
    /// Everything WHOOP measured during workouts, the oldest first. Also for someone who never logged one.
    private(set) var strapWorkouts: [Tables.WearableWorkoutRow] = []
    @ObservationIgnored private var edits = 0
    @ObservationIgnored private var isOpen = false
    /// What was saved here since the last request, because its answer can be older.
    @ObservationIgnored private var changes: [(inout History.Rows) -> Void] = []
    @ObservationIgnored private let cache: DiskCache<History.Rows>
    let context: AthleteContext

    init(_ context: AthleteContext) {
        self.context = context
        cache = DiskCache("history", context)
    }

    /// WHOOP's record of a workout in the log: the one that shares at least half of the shorter of the two.
    func strapWorkout(from start: Date, seconds: Double) -> Tables.WearableWorkoutRow? {
        let end = start.addingTimeInterval(seconds)
        func shared(_ row: Tables.WearableWorkoutRow) -> Double { min(row.endedAt, end).timeIntervalSince(max(row.startedAt, start)) }
        return strapWorkouts.filter { row in seconds > 0 && row.endedAt > row.startedAt && shared(row) >= min(seconds, row.endedAt.timeIntervalSince(row.startedAt)) / 2 }.max { shared($0) < shared($1) }
    }

    /// Several screens can ask at once. They share one request. `everything` reads the older training again too, for when the athlete pulls to refresh.
    func load(force: Bool = false, everything: Bool = false) async {
        if let loading { return await loading.value }
        if !force, !everything, let lastLoaded, context.now().timeIntervalSince(lastLoaded) < 300 { return }
        let task = Task { await fetch(everything: everything) }
        loading = task
        await task.value
        loading = nil
    }

    private func fetch(everything: Bool) async {
        await openCache()
        changes = []
        do {
            // A session that was just saved belongs in the answer.
            await context.sync.settle()
            let backend = context.backend, account = context.account, mine = context.mine, now = context.now()
            // A record or a first send is only true against the whole log. The list of workouts is short, so it is read each time.
            // The details of older ones stay on this device until a workout in the list changed, and for a week at most.
            let since = context.daysAgo(120), isFresh = !everything && rows.olderReadAt.map { now.timeIntervalSince($0) < 7 * 86_400 } == true
            async let workouts = backend.rows(Tables.workouts, [mine])
            async let recent = Self.details(backend, account) { .atLeast($0, since) }
            async let older = isFresh ? nil : Self.details(backend, account) { .before($0, since) }
            async let exercises = backend.rows(Tables.exercises)
            // This table is new. Without it the rest still works.
            async let extras = Self.optional { try await backend.rows(Tables.extras, [mine]) }
            var found = try await recent, old = try await older
            found.workouts = try await workouts
            if old == nil, !rows.agrees(with: found, before: since) { old = try await Self.details(backend, account) { .before($0, since) } }
            found.addDetails(of: old ?? rows, before: since)
            found.olderReadAt = old == nil ? rows.olderReadAt : now
            (found.exercises, found.extras) = try await (exercises, extras)
            await keepUnsent(&found)
            for change in changes { change(&found) }
            let isSame = found.sameTraining(as: rows) && lastLoaded != nil && builtWith == settings
            rows = found
            // The same log again doesn't work anything out and doesn't draw the screen again.
            let history = isSame ? current : await build()
            lastLoaded = context.now()
            if isSame, case .ready = state {} else { state = history.workouts.isEmpty ? .empty : .ready(history) }
            if !isSame { revision += 1 }
            await cache.write(rows, at: context.now())
        } catch {
            guard let problem = Problem(error) else { return }
            state = state.failing(with: problem, lastUpdated: lastLoaded)
        }
    }

    /// What belongs to the workouts on one side of a date.
    private nonisolated static func details(_ backend: any AthleteBackend, _ account: UUID, _ side: @Sendable (String) -> RowFilter) async throws -> History.Rows {
        let mine = RowFilter.equals("user_id", account), owner = RowFilter.equals("workouts.user_id", account)
        let started = side("started_at"), parent = side("workouts.started_at"), logged = side("logged_at")
        async let sets = backend.rows(Tables.sets, [owner, parent])
        async let climbs = backend.rows(Tables.climbs, [mine, logged])
        async let runs = backend.rows(Tables.runs, [owner, parent])
        async let wearable = optional { try await backend.rows(Tables.wearableWorkouts, [mine, started]) }
        return try await History.Rows(sets: sets, climbs: climbs, runs: runs, wearable: wearable)
    }

    /// Rows that still wait aren't in the server's answer, so this device's copies stay.
    private func keepUnsent(_ found: inout History.Rows) async {
        func keep<Row>(_ rows: WritableKeyPath<History.Rows, [Row]>, _ table: String, _ id: (Row) -> UUID) async {
            let waiting = await context.sync.waitingIDs(table)
            guard !waiting.isEmpty else { return }
            found[keyPath: rows].removeAll { waiting.contains("\(id($0))") }
            found[keyPath: rows] += self.rows[keyPath: rows].filter { waiting.contains("\(id($0))") }
        }
        await keep(\.workouts, "workouts") { $0.id }
        await keep(\.sets, "workout_sets") { $0.workoutId }
        await keep(\.climbs, "climbing_logs") { $0.workoutId }
        await keep(\.runs, "run_details") { $0.workoutId }
        await keep(\.extras, "workout_extras") { $0.workoutId }
    }

    /// Reads the last answer once, before anything replaces it.
    private func openCache() async {
        guard !isOpen else { return }
        isOpen = true
        guard let saved = await cache.read() else { return }
        rows = saved.value
        for change in changes { change(&rows) }
        lastLoaded = saved.date
        state = .stale(await build(), lastUpdated: saved.date)
        revision += 1
    }

    /// What the person chose that changes the numbers.
    private struct Settings: Equatable { var formula: OneRepMax, bodyweight: Double?, races: Set<UUID>, links: [ExerciseLink] }
    @ObservationIgnored private var builtWith: Settings?
    private var settings: Settings {
        Settings(formula: context.setting("formula", .epley), bodyweight: context.setting("bodyweight", nil), races: Set(context.records.list(.race).compactMap { $0.resultSeconds == nil ? nil : $0.workout }),
                 links: context.records.list(.exerciseLink))
    }

    /// Works the numbers out again when a race, a formula or a link between exercises changed since the last time.
    func settingsChanged() async {
        while let loading {
            await loading.value
            await Task.yield()
        }
        guard let builtWith, builtWith != settings else { return }
        let history = await build()
        state = state.map { _ in history }
        revision += 1
    }

    /// Starts again when the rows changed in the meantime. Otherwise a slow result could hide a session that was just saved.
    private func build() async -> History {
        while true {
            let settings = settings, rows = rows, edit = edits
            let history = await Task.detached(priority: .userInitiated) { History(rows, races: settings.races, links: settings.links, formula: settings.formula, bodyweight: settings.bodyweight) }.value
            if edit == edits, settings == self.settings {
                builtWith = settings
                return history
            }
        }
    }

    /// Shows a session at once that is saved on this device, also without a connection.
    func add(_ change: @escaping (inout History.Rows) -> Void) async {
        Speed.begin(.save)
        changes.append(change)
        await openCache()
        change(&rows)
        let history = await build()
        state = switch state {
        case .stale(_, let date): .stale(history, lastUpdated: date)
        case .offline: .offline(history)
        default: history.workouts.isEmpty ? .empty : .ready(history)
        }
        revision += 1
        await cache.write(rows, at: lastLoaded ?? context.now())
    }

    /// Deletes a workout with its sets, climbs and run. It leaves the screen as soon as it is gone.
    func delete(_ workout: UUID, onServer remove: () async throws -> Void) async throws {
        try await context.sync.delete(workout: workout, onServer: remove)
        await add { rows in
            rows.workouts.removeAll { $0.id == workout }
            rows.sets.removeAll { $0.workoutId == workout }
            rows.climbs.removeAll { $0.workoutId == workout }
            rows.runs.removeAll { $0.workoutId == workout }
            rows.extras.removeAll { $0.workoutId == workout }
        }
    }

    /// An empty list while the server doesn't have the table yet. Every other error counts.
    nonisolated static func optional<Row: Sendable>(_ load: @Sendable () async throws -> [Row]) async throws -> [Row] {
        do { return try await load() } catch Problem.notDeployed { return [] }
    }

    /// Notes about one workout: effort, song, shoes and the gym.
    func save(_ extras: Tables.ExtrasRow) {
        var row = extras
        row.editedAt = context.now()
        // The workout itself has to be on the server first.
        context.sync.save(row, in: Tables.extras, id: row.workoutId, needs: "workouts/\(row.workoutId)")
        Task { await add { rows in rows.extras = rows.extras.filter { $0.workoutId != row.workoutId } + [row] } }
    }

    func extras(_ workout: UUID) -> Tables.ExtrasRow {
        current.extras[workout] ?? .init(workoutId: workout, effort: nil, song: nil, vibe: nil, shoeId: nil, gymId: nil, brickId: nil, leg: nil, swim: nil, editedAt: context.now())
    }

    // MARK: - Load

    var load: ViewState<LoadTrend> {
        state.then { LoadTrend.of($0.loads, now: context.now(), calendar: context.calendar) }
    }

    /// Yesterday against a usual training day. Nil without four weeks of training.
    var loadRatio: Double? {
        guard let trend = load.value, trend.usualWeek > 0 else { return nil }
        let today = context.calendar.startOfDay(for: context.now()), yesterday = context.daysAgo(1)
        let total = current.loads.filter { $0.start >= yesterday && $0.start < today }.map(\.total).reduce(0, +)
        return total / (trend.usualWeek / 7)
    }

    /// What recent training says about a session the athlete wants to do.
    func interference(with plan: SessionPlan) -> [Interference] { Interference.check(plan, after: current.loads, now: context.now()) }

    /// Load by body region over the last week.
    var regions: [LoadRegion: Double] {
        let since = context.now().addingTimeInterval(-7 * 86_400)
        return current.loads.filter { $0.start > since }.reduce(into: [:]) { sums, load in sums.merge(load.regions, uniquingKeysWith: +) }
    }
}
