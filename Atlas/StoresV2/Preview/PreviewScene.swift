#if DEBUG
import Foundation

/// Made-up athletes for previews and screenshots. Each one runs through the real stores and engines, so a preview shows
/// what the app would show for that data. Release builds don't contain this file.
enum PreviewScene: String, CaseIterable, Identifiable, Sendable {
    /// Lifts, boulders and runs in the same week.
    case multiSport
    /// Eight weeks before a marathon, with races, shoes and a goal.
    case marathonPrep
    /// Two threshold swim tests and a pool session with stroke counts.
    case swimmer
    /// A 70.3 in three weeks with budget, fuel plan, checklist, brick and gear.
    case halfTriathlon
    /// A day of eating with templates, drinks and three weeks of weights.
    case food
    /// A friend who shares sleep and training, and hasn't answered about recovery.
    case friendScope
    /// A finished session with a record, ready for a picture.
    case studio
    /// Signed up a minute ago.
    case dayOne
    /// Two weeks of nights, and none for today.
    case missingSleep
    /// Everything was loaded yesterday, and the gym has no connection. One session waits to be sent.
    case offlineGym

    var id: Self { self }

    static let athlete = UUID(uuidString: "00000000-0000-4000-8000-0000000000a1")!
    static let friend = UUID(uuidString: "00000000-0000-4000-8000-0000000000a2")!
    static let workout = UUID(uuidString: "00000000-0000-4000-8000-0000000000b1")!
    static let squat = Tables.ExerciseRow(id: UUID(uuidString: "00000000-0000-4000-8000-0000000000c1")!, name: "Back Squat", muscleGroup: "quads", category: "compound")
    static let bench = Tables.ExerciseRow(id: UUID(uuidString: "00000000-0000-4000-8000-0000000000c2")!, name: "Bench Press", muscleGroup: "chest", category: "compound")
    static let row = Tables.ExerciseRow(id: UUID(uuidString: "00000000-0000-4000-8000-0000000000c3")!, name: "Barbell Row", muscleGroup: "back", category: "compound")

    /// Loaded stores with their own folder and settings. `now` stays put, so a preview looks the same tomorrow.
    @MainActor
    func stores(now: Date = PreviewScene.noon, calendar: Calendar = .current, strap: Bool = false) async -> AthleteStores {
        let backend = MemoryBackend(), directory = URL.temporaryDirectory.appending(path: "preview-\(UUID().uuidString)")
        let builder = Builder(backend: backend, now: now, calendar: calendar)
        let health = await builder.fill(self)
        if strap { await builder.fillStrap() }
        let defaults = UserDefaults(suiteName: "preview-\(UUID().uuidString)")!
        let stores = AthleteStores(account: Self.athlete, backend: backend, health: health, directory: directory, defaults: defaults, calendar: calendar, now: { now })
        stores.ask.usePreviewAssistant()
        await stores.refresh()
        await builder.finish(self, stores)
        return stores
    }

    /// 14 December 2026, 12:00.
    static let noon = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 12))!
}

private struct Builder {
    let backend: MemoryBackend
    let now: Date
    let calendar: Calendar
    private let owner = ["user_id": PreviewScene.athlete.uuidString]

    init(backend: MemoryBackend, now: Date, calendar: Calendar) {
        self.backend = backend
        self.now = now
        self.calendar = calendar
    }

    private func day(_ ago: Int, _ hour: Int = 8) -> Date {
        calendar.date(bySettingHour: hour, minute: 0, second: 0, of: calendar.date(byAdding: .day, value: -ago, to: now)!)!
    }

    /// Made-up numbers in the form of a strap. No person measured them.
    func fillStrap() async {
        await backend.seed("wearable_connections", [Tables.ConnectionRow(provider: "whoop", status: "connected", connectedAt: day(40), lastSyncAt: now.addingTimeInterval(-1_800), consentedAt: day(40), heightCm: 175, weightKg: 71.5, maxHeartRate: 194)])
        await backend.seed("wearable_days", (0..<30).map { ago -> Tables.WearableDayRow in
            let swing = sin(Double(ago) * 1.3), deep = 84 + 18 * swing, rem = 96 - 20 * swing, light = 238 + 26 * cos(Double(ago)), asleep = (deep + rem + light) / 60, awake = 32 + 9 * swing
            let up = calendar.date(bySettingHour: 6, minute: 50, second: 0, of: day(ago))!
            return Tables.WearableDayRow(provider: "whoop", day: DayStamp(day(ago), calendar: calendar), hrvRmssdMs: 68 + 9 * swing, restingHeartRate: 51 - 2 * swing, recoveryScore: (66 + 21 * swing).rounded(), sleepHours: asleep, respiratoryRate: 14.4 + 0.3 * swing, isCalibrating: false,
                                         asleepFrom: up.addingTimeInterval(-(asleep * 60 + awake) * 60), awakeAt: up, lightMinutes: light, deepMinutes: deep, remMinutes: rem, awakeMinutes: awake, disturbances: 7 + Int(3 * swing),
                                         sleepNeedHours: 8.2, sleepPerformance: 86 + 8 * swing, sleepConsistency: 78, sleepEfficiency: 92, bloodOxygen: 96.4, skinTemperatureC: 33.8 + 0.3 * swing,
                                         strain: ago == 0 ? 6.4 : 12.1 + 3 * swing, energyKcal: ago == 0 ? 1_120 : 2_480 + 210 * swing, steps: ago == 0 ? 3_140 : 9_200 + Int(1_900 * swing))
        })
        let start = calendar.date(bySettingHour: 7, minute: 30, second: 0, of: day(0))!
        await backend.seed("wearable_workouts", [Tables.WearableWorkoutRow(id: UUID(), sport: "running", startedAt: start, endedAt: start.addingTimeInterval(48 * 60), strain: 10.8, averageHeartRate: 148, energyKcal: 512, distanceM: 8_100, maxHeartRate: 176, zoneMinutes: [2, 5, 12, 21, 7, 1], climbedM: 46)])
    }

    // MARK: - Rows

    private func add(_ type: String, _ title: String, at start: Date, minutes: Int, subtype: String? = nil, watch: Bool = false, id: UUID = UUID()) async -> UUID {
        await backend.seed("workouts", [Tables.WorkoutRow(id: id, workoutType: type, workoutSubtype: subtype, title: title, startedAt: start, endedAt: start.addingTimeInterval(Double(minutes) * 60),
                                                         durationSeconds: minutes * 60, appleHealthId: watch ? id.uuidString : nil)], adding: owner)
        return id
    }

    private func lift(_ ago: Int, _ exercise: Tables.ExerciseRow, kg: Double, reps: Int = 8, id: UUID = UUID()) async {
        let start = day(ago, 17), workout = await add("lift", exercise.name == "Back Squat" ? "Legs" : "Upper", at: start, minutes: 62, id: id)
        await backend.seed("workout_sets", (1...3).map {
            Tables.SetRow(id: UUID(), workoutId: workout, exerciseId: exercise.id, setNumber: $0, weightKg: kg, reps: reps, isWarmup: false, isEachHand: false, setKind: "normal", rir: 2, workouts: .init(startedAt: start))
        }, adding: owner)
    }

    private func run(_ ago: Int, km: Double, pace: Int, subtype: String? = nil, id: UUID = UUID()) async -> UUID {
        let start = day(ago, 7), seconds = Int(km * Double(pace))
        let workout = await add("run", subtype == "race" ? "Race" : "Run", at: start, minutes: seconds / 60, subtype: subtype, watch: true, id: id)
        await backend.seed("run_details", [Tables.RunRow(id: UUID(), workoutId: workout, distanceKm: km, avgPaceSecPerKm: pace, avgHeartRate: 148,
                                                        workouts: .init(startedAt: start, durationSeconds: seconds, appleHealthId: workout.uuidString, workoutSubtype: subtype))], adding: owner)
        return workout
    }

    private func climb(_ ago: Int, _ grades: [(String, String, Int)]) async {
        let start = day(ago, 18), workout = await add("climb", "Bouldering", at: start, minutes: 90, subtype: "bouldering")
        await backend.seed("climbing_logs", grades.enumerated().map { index, climb in
            Tables.ClimbRow(id: UUID(), workoutId: workout, gradeSystem: "v_scale", grade: climb.0, attempts: climb.2, result: climb.1 == "attempt" ? "project" : climb.1, loggedAt: start.addingTimeInterval(Double(index) * 420),
                            climbMode: "boulder", place: "indoor", outcome: climb.1)
        }, adding: owner)
    }

    private func meal(_ ago: Int, _ hour: Int, _ type: String, _ name: String, _ kcal: Int, _ protein: Double, _ carbs: Double, _ fat: Double) async {
        await backend.seed("food_logs", [Tables.MealRow(id: UUID(), mealType: type, description: name, calories: kcal, proteinG: protein, carbsG: carbs, fatG: fat, loggedAt: day(ago, hour))], adding: owner)
    }

    private func health(days: Int, skipping: Set<Int> = []) -> MemoryHealth {
        var health = MemoryHealth()
        for ago in 0..<days where !skipping.contains(ago) {
            // A small wave instead of random numbers, so every preview is the same.
            let wave = sin(Double(ago) * 1.7), morning = calendar.startOfDay(for: day(ago))
            let hours = 7.2 + wave * 0.6, end = day(ago, 7)
            health.nights.append(Night(day: morning, asleep: DateInterval(start: end.addingTimeInterval(-hours * 3_600 - 900), end: end), hours: hours))
            health.readings += [Reading(vital: .sleepHours, source: .appleWatch, day: morning, value: hours), Reading(vital: .hrvSDNN, source: .appleWatch, day: morning, value: 62 + wave * 7),
                                Reading(vital: .restingHeartRate, source: .appleWatch, day: morning, value: 51 - wave * 2)]
        }
        return health
    }

    // MARK: - Scenes

    func fill(_ scene: PreviewScene) async -> MemoryHealth {
        guard scene != .dayOne else { return MemoryHealth(wasAsked: false) }
        await backend.seed("exercises", [PreviewScene.squat, PreviewScene.bench, PreviewScene.row])
        switch scene {
        case .multiSport, .studio, .offlineGym, .missingSleep:
            for week in 0..<10 {
                let up = Double(9 - week) * 2.5
                await lift(week * 7 + 1, PreviewScene.squat, kg: 100 + up, id: week == 0 ? PreviewScene.workout : UUID())
                await lift(week * 7 + 3, PreviewScene.bench, kg: 75 + up / 2)
                await lift(week * 7 + 5, PreviewScene.row, kg: 70 + up / 2)
                await climb(week * 7 + 2, [("V2", "flash", 1), ("V3", "flash", 1), ("V3", "send", 2), ("V4", "send", 3), ("V5", week < 3 ? "send" : "attempt", 5)])
                _ = await run(week * 7 + 4, km: 8, pace: 330)
            }
            return health(days: scene == .missingSleep ? 16 : 45, skipping: scene == .missingSleep ? [0] : [])
        case .marathonPrep:
            for week in 0..<8 {
                _ = await run(week * 7 + 1, km: 28 - Double(week) * 1.5, pace: 325)
                _ = await run(week * 7 + 3, km: 10, pace: 285)
                _ = await run(week * 7 + 5, km: 12, pace: 335)
            }
            _ = await run(20, km: 21.0975, pace: 272, subtype: "race")
            return health(days: 45)
        case .swimmer:
            for week in 0..<8 { _ = await add("swim", "Pool", at: day(week * 7 + 2, 6), minutes: 50, id: week == 0 ? PreviewScene.workout : UUID()) }
            return health(days: 30)
        case .halfTriathlon:
            for week in 0..<8 {
                _ = await add("swim", "Pool", at: day(week * 7 + 2, 6), minutes: 50)
                _ = await add("other", "Ride", at: day(week * 7 + 4, 9), minutes: 150, subtype: "cycling", watch: true)
                _ = await run(week * 7 + 1, km: 14, pace: 315)
            }
            return health(days: 45)
        case .food, .friendScope:
            for ago in 0..<24 {
                await meal(ago, 8, "breakfast", "Oats, yogurt and berries", 520, 34, 68, 12)
                if ago > 0 { await meal(ago, 13, "lunch", "Chicken, rice and salad", 780, 52, 88, 22) }
                if ago > 0 { await meal(ago, 19, "dinner", "Salmon and potatoes", 860, 48, 74, 38) }
            }
            struct Goal: Encodable { var daily_calorie_target = 2_400, daily_protein_target_g = 160, is_active = true, created_at = "2026-01-01T00:00:00Z" }
            await backend.seed("nutrition_goals", [Goal()])
            await lift(1, PreviewScene.squat, kg: 110)
            if scene == .friendScope { await friend() }
            return health(days: 30)
        case .dayOne: return MemoryHealth()
        }
    }

    private func friend() async {
        let person = PreviewScene.friend, athlete = PreviewScene.athlete, asked = day(9)
        await backend.seed("sharing_grants", [SharedMetric.workouts, .sleepSummary].map {
            Tables.GrantRow(ownerId: person, viewerId: athlete, role: .friend, metric: $0.rawValue, status: "approved", requestedAt: asked, answeredAt: asked)
        } + [Tables.GrantRow(ownerId: person, viewerId: athlete, role: .friend, metric: SharedMetric.recoverySummary.rawValue, status: "pending", requestedAt: asked)])
        for ago in [1, 3, 4, 8, 11] {
            await backend.seed("workouts", [Tables.WorkoutRow(id: UUID(), workoutType: "run", title: "Run", startedAt: day(ago), durationSeconds: 2_700)], adding: ["user_id": person.uuidString])
        }
        let nights = (0..<14).map { SharingStore.FriendSummary.Night(day: DayStamp(day($0), calendar: calendar), hours: 7 + cos(Double($0)) * 0.7) }
        await backend.answer("shared_sleep") { _ in try RowCoder.encoder.encode(nights) }
        struct Name: Encodable { var user_id: UUID, name: String }
        await backend.answer("friend_names") { _ in try RowCoder.encoder.encode([Name(user_id: person, name: "Sam")]) }
    }

    @MainActor
    func finish(_ scene: PreviewScene, _ stores: AthleteStores) async {
        switch scene {
        case .dayOne: break
        case .multiSport:
            stores.climbing.save(ClimbProject(name: "Blue arete", scale: .vScale, grade: "V6", place: .indoor, location: "Main wall", resetsOn: calendar.date(byAdding: .day, value: 5, to: now)))
            stores.journal.set(JournalEntry(day: now, tag: .hydrated))
            stores.journal.finish(now)
        case .marathonPrep:
            let shoe = Shoe(name: "Daily trainer", use: .daily, startKm: 320, price: 140), racer = Shoe(name: "Race pair", use: .race, startKm: 40, price: 250)
            stores.endurance.save(shoe)
            stores.endurance.save(racer)
            stores.endurance.save(RaceEvent(name: "City Marathon", day: calendar.date(byAdding: .day, value: 56, to: now)!, distance: .marathon, priority: .a, goalSeconds: 3.4 * 3_600))
            for run in stores.endurance.runs { stores.endurance.wear(run.isRace ? racer : shoe, for: run.id) }
            await stores.sync.settle()
            await stores.history.load(force: true)
        case .swimmer:
            for (ago, long, short) in [(56, 388.0, 184.0), (7, 372.0, 178.0)] {
                if let test = try? SwimTest(date: day(ago), long: .init(distance: 400, seconds: long, course: .scm), short: .init(distance: 200, seconds: short, course: .scm)) { stores.endurance.save(test) }
            }
            stores.endurance.course = .scm
            var extras = stores.history.extras(PreviewScene.workout)
            extras.swim = .init(course: .scm, lengths: (0..<40).map { SwimLength(kind: .free, seconds: 23.5 + Double($0 % 5) * 0.4, strokes: 17 + $0 % 3) })
            stores.history.save(extras)
            await stores.sync.settle()
            await stores.history.load(force: true)
        case .halfTriathlon:
            let race = RaceEvent(name: "Lake 70.3", day: calendar.date(byAdding: .day, value: 21, to: now)!, distance: .half, priority: .a, goalSeconds: 5.5 * 3_600)
            stores.endurance.save(race)
            if let budget = TriathlonBudget(goal: 5.5 * 3_600, distance: race.distance) {
                stores.endurance.save(budget, for: race)
                stores.endurance.save(RaceFuelPlan.start(for: budget), for: race)
            }
            stores.endurance.save(stores.endurance.checklist(for: race))
            stores.endurance.save(GearItem(name: "Race bike", kind: .bike, km: 1_850, everyKm: 2_000, addedOn: day(200)))
            let start = day(4, 9)
            let legs = [Brick.Leg(discipline: .cycling, start: start, end: start.addingTimeInterval(9_000), meters: 75_000),
                        Brick.Leg(discipline: .running, start: start.addingTimeInterval(9_180), end: start.addingTimeInterval(11_000), meters: 6_000)]
            if let brick = Brick(legs) { stores.endurance.save(brick) }
        case .food:
            for ago in 0..<21 { stores.fuel.logWeight(kg: 80 - Double(21 - ago) * 0.03 + sin(Double(ago)) * 0.3, on: day(ago)) }
            for ago in 1..<21 { stores.fuel.setComplete(true, on: day(ago)) }
            stores.fuel.log(.water, amount: 500, at: day(0, 9))
            stores.fuel.log(.caffeine, amount: 95, name: "Coffee", at: day(0, 8))
            stores.fuel.save(MealTemplate(name: "Usual breakfast", mealType: "breakfast", kcal: 520, proteinG: 34, carbsG: 68, fatG: 12, isFavorite: true))
        case .friendScope:
            await stores.sharing.load()
            stores.sharing.open(stores.sharing.scope(for: PreviewScene.friend, as: .friend))
            await stores.sharing.loadFriend()
            await stores.crew.load()
        case .studio:
            let template = stores.studio.templates(for: PreviewScene.workout).first
            stores.studio.save(stores.studio.start(template, workout: PreviewScene.workout))
        case .missingSleep: break
        case .offlineGym:
            await backend.fail(with: .offline)
            var session = FinishedSession(id: UUID(), discipline: .lifting, title: "Legs", start: now.addingTimeInterval(-3_600), end: now, seconds: 3_600)
            session.sets = [FinishedSession.LoggedSet(set: StrengthSet(workout: session.id, exercise: PreviewScene.squat.id, date: now, kg: 125, reps: 6))]
            try? stores.history.save(session)
            await stores.recovery.load()
        }
        await stores.sync.settle()
    }
}

extension ViewState {
    /// One of each state around a value, to check that a component can say all of them.
    static func previews(_ value: Value, updated: Date = PreviewScene.noon.addingTimeInterval(-26 * 3_600)) -> [(name: String, state: ViewState)] {
        [("loading", .loading), ("ready", .ready(value)), ("estimated", .estimated(value, Estimate(confidence: .medium, method: "Epley"))), ("stale", .stale(value, lastUpdated: updated)),
         ("offline with a value", .offline(value)), ("offline without a value", .offline(nil)), ("insufficientData", .insufficientData(daysCollected: 3, required: 14)), ("empty", .empty),
         ("permissionDenied", .permissionDenied(.health)), ("pendingApproval", .pendingApproval(from: "Sam")), ("failed", .failed(.tryLater)), ("needsSetup", .failed(.needsSetup("WHOOP")))]
    }
}
#endif
