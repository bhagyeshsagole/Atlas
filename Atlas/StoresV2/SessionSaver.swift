import Foundation

/// A session that is over, with everything the athlete logged. It is saved once, with or without a connection.
struct FinishedSession: Equatable, Sendable {
    struct LoggedSet: Equatable, Sendable {
        var set: StrengthSet
        /// The weight is for one hand, so both hands count twice.
        var isEachHand = false
        var tempo: Tempo?
    }

    var id: UUID
    var discipline: Discipline
    var title: String
    var start: Date
    var end: Date
    /// Time without pauses.
    var seconds: Int
    var sets: [LoggedSet] = []
    var climbs: [ClimbEntry] = []
    var meters: Double?
    var extras: Tables.ExtrasRow?
    /// The entry in Apple Health that shows the same workout.
    var healthID: UUID?
}

extension FinishedSession {
    fileprivate var type: String { History.workoutType(discipline) }
    fileprivate var subtype: String? { discipline == .cycling ? "cycling" : discipline == .ropeClimbing ? "sport" : nil }

    /// The same rows as the server will send back.
    fileprivate func apply(to rows: inout History.Rows) {
        rows.workouts.removeAll { $0.id == id }
        rows.workouts.append(.init(id: id, workoutType: type, workoutSubtype: subtype, title: title, startedAt: start, endedAt: end, durationSeconds: max(0, seconds), appleHealthId: healthID?.uuidString.lowercased()))
        rows.sets.removeAll { $0.workoutId == id }
        rows.sets += sets.enumerated().map { index, logged in
            let set = logged.set
            return .init(id: set.id, workoutId: id, exerciseId: set.exercise, setNumber: index + 1, weightKg: set.kg, reps: set.reps, isWarmup: set.kind == .warmup, isEachHand: logged.isEachHand,
                         setKind: set.kind.rawValue, rir: set.rir, seconds: set.seconds, loadKind: set.load.rawValue, side: set.side.rawValue, setGroup: set.group, workouts: .init(startedAt: start))
        }
        rows.climbs.removeAll { $0.workoutId == id }
        rows.climbs += climbs.map {
            .init(id: $0.id, workoutId: id, gradeSystem: $0.scale.rawValue, grade: $0.grade, attempts: $0.attempts, result: "", loggedAt: $0.date, climbMode: $0.mode?.rawValue,
                  place: $0.place?.rawValue, outcome: $0.outcome.rawValue, projectId: $0.project, highPoint: $0.highPoint, meters: $0.meters)
        }
        rows.runs.removeAll { $0.workoutId == id }
        if discipline == .running, let meters, meters > 0 {
            rows.runs.append(.init(id: id, workoutId: id, distanceKm: meters / 1_000, workouts: .init(startedAt: start, durationSeconds: seconds)))
        }
    }
}

extension HistoryStore {
    /// Keeps the session on this device first. The workout is sent before its details, and nothing is sent twice.
    /// Use it where a session has set types, sides or projects. `WorkoutLoggerService` still saves without them.
    func save(_ session: FinishedSession) throws {
        let id = session.id, account = context.account, parent = "workouts/\(id)"
        let workout = Tables.WorkoutWrite(id: id, userId: account, workoutType: session.type, workoutSubtype: session.subtype, title: session.title,
                                          startedAt: session.start, endedAt: session.end, durationSeconds: max(0, session.seconds), appleHealthId: session.healthID?.uuidString.lowercased())
        // Everything is encoded before the first row is queued, so a session is never saved in part.
        var writes: [(write: RowWrite, key: String)] = [(try .saving(workout, in: Tables.workoutWrites), parent)]
        if !session.sets.isEmpty {
            var number: [UUID: Int] = [:]
            let rows = session.sets.map { logged in
                let set = logged.set
                number[set.exercise, default: 0] += 1
                return Tables.SetWrite(id: set.id, workoutId: id, exerciseId: set.exercise, setNumber: number[set.exercise] ?? 1, weightKg: set.kg, weightLb: Units.pounds(kg: set.kg),
                                       reps: set.reps, isWarmup: set.kind == .warmup, isEachHand: logged.isEachHand, setKind: set.kind.rawValue, rir: set.rir, seconds: set.seconds,
                                       loadKind: set.load.rawValue, side: set.side.rawValue, setGroup: set.group, tempo: logged.tempo.map { "\($0.lower)-\($0.bottom)-\($0.lift)-\($0.top)" })
            }
            writes.append((try .saving(rows, in: Tables.setWrites), "workout_sets/\(id)"))
        }
        if !session.climbs.isEmpty {
            let rows = session.climbs.map { climb in
                // The first version knew three results. The exact one goes next to it.
                let result = switch climb.outcome { case .attempt: "project"; case .send: "send"; case .flash, .onsight: "flash" }
                return Tables.ClimbWrite(id: climb.id, workoutId: id, userId: account, gradeSystem: climb.scale.rawValue, grade: climb.grade, attempts: max(1, climb.attempts), result: result,
                                         loggedAt: climb.date, climbMode: climb.mode?.rawValue, place: climb.place?.rawValue, outcome: climb.outcome.rawValue, projectId: climb.project,
                                         highPoint: climb.highPoint, meters: climb.meters)
            }
            writes.append((try .saving(rows, in: Tables.climbWrites), "climbing_logs/\(id)"))
        }
        if session.discipline == .running, let meters = session.meters, meters > 0 {
            let row = Tables.RunWrite(workoutId: id, distanceKm: meters / 1_000, avgPaceSecPerKm: Int((Double(session.seconds) / (meters / 1_000)).rounded()))
            writes.append((try .saving(row, in: Tables.runWrites), "run_details/\(id)"))
        }
        for item in writes { context.sync.send(item.write, key: item.key, needs: item.key == parent ? nil : parent) }
        if let extras = session.extras { save(extras) }
        Task { await add { session.apply(to: &$0) } }
    }
}
