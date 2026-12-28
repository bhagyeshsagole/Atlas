#if DEBUG
import Foundation

/// Three years of a busy athlete: 900 workouts, 15,000 sets, 3,000 meals and 1,000 nights. Every speed number is taken with it.
enum LargeAccount {
    static let days = 1_095

    /// The training log as the server sends it. The same rows each time.
    static func rows(until now: Date = PreviewScene.noon, calendar: Calendar = .current) -> History.Rows {
        var rows = History.Rows()
        let muscles = ["chest", "back", "quads", "hamstrings", "shoulders", "biceps", "triceps", "calves"]
        rows.exercises = [PreviewScene.squat, PreviewScene.bench, PreviewScene.row] + (3..<60).map { .init(id: id(1, $0), name: "Exercise \($0)", muscleGroup: muscles[$0 % 8], category: $0 % 3 == 0 ? "compound" : "isolation") }
        func date(_ ago: Int, _ hour: Int) -> Date { calendar.date(bySettingHour: hour, minute: 0, second: 0, of: calendar.date(byAdding: .day, value: -ago, to: now)!)! }
        for index in 0..<900 {
            let ago = 1 + index * 1_090 / 900, workout = id(2, index), progress = Double(900 - index) / 900
            switch index % 10 {
            case 0..<7:
                let start = date(ago, 17)
                rows.workouts.append(.init(id: workout, workoutType: "lift", title: "Lift", startedAt: start, endedAt: start.addingTimeInterval(4_200), durationSeconds: 4_200))
                rows.sets += (0..<24).map { set in
                    let exercise = rows.exercises[(index * 3 + set / 4) % rows.exercises.count]
                    return .init(id: id(3, index * 100 + set), workoutId: workout, exerciseId: exercise.id, setNumber: set + 1, weightKg: (30 + Double((index + set / 4) % 9) * 7.5 + progress * 30).rounded(), reps: 5 + (set + index) % 6,
                                 isWarmup: set % 4 == 0, isEachHand: false, setKind: set % 4 == 0 ? "warmup" : "normal", rir: Double(set % 4), workouts: .init(startedAt: start))
                }
            case 7, 8:
                let start = date(ago, 7), km = 5 + Double(index % 9)
                rows.workouts.append(.init(id: workout, workoutType: "run", title: "Run", startedAt: start, durationSeconds: Int(km * 320), appleHealthId: workout.uuidString))
                rows.runs.append(.init(id: id(4, index), workoutId: workout, distanceKm: km, avgPaceSecPerKm: 320, avgHeartRate: 150, workouts: .init(startedAt: start, durationSeconds: Int(km * 320), appleHealthId: workout.uuidString)))
            default:
                let start = date(ago, 18)
                rows.workouts.append(.init(id: workout, workoutType: "climb", workoutSubtype: "bouldering", title: "Bouldering", startedAt: start, durationSeconds: 5_400))
                rows.climbs += (0..<12).map { .init(id: id(5, index * 100 + $0), workoutId: workout, gradeSystem: "v_scale", grade: "V\($0 % 6)", attempts: 1 + $0 % 3, result: "send", loggedAt: start.addingTimeInterval(Double($0) * 300), climbMode: "boulder", outcome: "send") }
            }
        }
        rows.olderReadAt = now
        return rows
    }

    static func meals(until now: Date = PreviewScene.noon, calendar: Calendar = .current) -> [Tables.MealRow] {
        let kinds = [("breakfast", 8, 520, 34.0), ("lunch", 12, 760, 48.0), ("dinner", 19, 880, 56.0)]
        return (0..<3_000).map { index in
            let kind = kinds[index % 3], day = calendar.date(byAdding: .day, value: -(index / 3), to: now)!
            return .init(id: id(6, index), mealType: kind.0, description: "Meal \(index % 40)", calories: kind.2 + index % 7 * 20, proteinG: kind.3, carbsG: 60, fatG: 20,
                         loggedAt: calendar.date(bySettingHour: kind.1, minute: 0, second: 0, of: day)!)
        }
    }

    static func health(until now: Date = PreviewScene.noon, calendar: Calendar = .current) -> MemoryHealth {
        var health = MemoryHealth()
        for ago in 0..<1_000 {
            let wave = sin(Double(ago) * 1.7), day = calendar.startOfDay(for: calendar.date(byAdding: .day, value: -ago, to: now)!), hours = 7.3 + wave * 0.7
            let end = day.addingTimeInterval(7 * 3_600)
            health.nights.append(Night(day: day, asleep: DateInterval(start: end.addingTimeInterval(-hours * 3_600), end: end), hours: hours))
            for (vital, value) in [(Vital.sleepHours, hours), (.hrvSDNN, 62 + wave * 7), (.restingHeartRate, 51 - wave * 2), (.respiratoryRate, 14.2 + wave * 0.4)] {
                health.readings.append(Reading(vital: vital, source: .appleWatch, day: day, value: value))
            }
            if ago % 3 == 0 { health.weighings.append(Weighing(day: day, kg: 78 + Double(ago) * 0.004 + wave * 0.3)) }
        }
        return health
    }

    /// A phone that loaded everything yesterday and has no connection now. That leaves the time of the server out of the numbers.
    @MainActor
    static func stores(now: Date = PreviewScene.noon, calendar: Calendar = .current, withCalendar: Bool = false) async -> (stores: AthleteStores, open: () -> AthleteStores) {
        let backend = MemoryBackend(), directory = URL.temporaryDirectory.appending(path: "large-\(UUID().uuidString)"), defaults = UserDefaults(suiteName: "large-\(UUID().uuidString)")!
        let health = health(until: now, calendar: calendar), account = PreviewScene.athlete
        let open = { @MainActor in AthleteStores(account: account, backend: backend, health: health, directory: directory, defaults: defaults, calendar: calendar, now: { now }) }
        await backend.seed("food_logs", meals(until: now, calendar: calendar), adding: ["user_id": account.uuidString])
        struct Goal: Encodable { var daily_calorie_target = 2_400, daily_protein_target_g = 160, is_active = true, created_at = "2026-01-01T00:00:00Z" }
        await backend.seed("nutrition_goals", [Goal()])
        let first = open()
        await first.fuel.load()
        if withCalendar {
            await first.recovery.load()
            await first.days.settle()
            await first.days.readYear()
            await first.days.saved()
        }
        await DiskCache<History.Rows>("history", first.history.context).write(rows(until: now, calendar: calendar), at: now.addingTimeInterval(-86_400))
        await backend.fail(with: .offline)
        first.close()
        return (open(), open)
    }

    /// The same ID for the same row in every run.
    static func id(_ kind: Int, _ number: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-4000-9%03x-%012x", kind, number))! }
}
#endif
