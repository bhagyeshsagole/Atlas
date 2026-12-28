import Foundation
import Observation

/// Running, swimming, triathlon and gear.
@MainActor @Observable
final class EnduranceStore {
    /// Set by the athlete, or the highest from the last year in Health.
    var maximumHeartRate: Int? { didSet { context.set(maximumHeartRate, "maximumHeartRate") } }
    var course: Course { didSet { context.set(course, "course") } }
    private(set) var limits: (maximum: Int?, age: Int?) = (nil, nil)
    /// Heart rate drift by workout. A workout without heart rate has an entry with nil.
    private(set) var drift: [UUID: Double?] = [:]
    /// Cadence and stride by run. A run without steps in Health has an entry with nil.
    private(set) var form: [UUID: RunForm?] = [:]
    /// Seconds in each heart rate zone by workout. Empty without heart rate or zones.
    private(set) var zoneTime: [UUID: [Int: Double]] = [:]

    private let context: AthleteContext
    private let history: HistoryStore
    private let recovery: RecoveryStore

    init(_ context: AthleteContext, history: HistoryStore, recovery: RecoveryStore) {
        self.context = context
        self.history = history
        self.recovery = recovery
        maximumHeartRate = context.setting("maximumHeartRate", nil)
        course = context.setting("course", .scy)
    }

    func load() async { limits = await context.health.heartLimits() }

    // MARK: - Running

    var runs: [RunRecord] { history.current.runs }

    /// Today's shape. It names the run it comes from, and it is an estimate.
    func predict(meters: Double) -> ViewState<RacePrediction> {
        history.state.then { RacePrediction.today(meters: meters, runs: $0.runs, now: context.now()) }
    }

    /// Race day after more training. Nil within a week of the race, because nothing changes by then.
    func predict(_ race: RaceEvent, meters: Double) -> RacePrediction? {
        predict(meters: meters).value.flatMap {
            RacePrediction.raceDay(from: $0, meters: meters, race: race.day, now: context.now(), weeklyGain: RacePrediction.weeklyGain(runs, now: context.now()))
        }
    }

    /// The paces of today's shape. Nil without a run hard enough to tell.
    var paces: VDOT? { RacePrediction.anchor(runs, now: context.now())?.vdot }

    /// Nil without a maximum or an age. `isEstimate` says when the age was used.
    var zones: HeartZones? {
        let resting = recovery.baseline(.restingHeartRate).map { Int($0.center.rounded()) }
        return HeartZones(maximum: maximumHeartRate ?? limits.maximum, resting: resting, age: limits.age)
    }

    /// Loads what Health knows about one run: heart rate drift, time in zones, cadence and stride.
    func loadDetail(_ workout: UUID) async {
        guard drift[workout] == nil, let row = history.current.workouts.first(where: { $0.id == workout }), let seconds = row.seconds, seconds > 0 else { return }
        let time = DateInterval(start: row.startedAt, duration: seconds)
        async let effort = context.health.effort(during: time)
        async let counted = context.health.steps(during: time)
        let samples = await effort, steps = await counted
        drift[workout] = .some(Decoupling.percent(samples))
        zoneTime[workout] = zones?.seconds(samples.map { ($0.seconds, Int($0.heartRate.rounded())) }) ?? [:]
        let meters = runs.first { $0.id == workout }?.meters
        form[workout] = .some(steps.flatMap { steps in meters.flatMap { RunForm.of(steps: steps, meters: $0, seconds: seconds) } })
    }

    // MARK: - Shoes and gear

    var shoes: [Shoe] { context.records.list(.shoe) }
    func save(_ shoe: Shoe) { context.records.save(shoe, .shoe) }
    func remove(_ shoe: Shoe) { context.records.remove(shoe.id, .shoe) }
    func shoe(for use: Shoe.Use) -> Shoe? { Shoe.pick(for: use, from: shoes, runs: runs) }
    var hallOfFame: [ShoeStory] { ShoeStory.hallOfFame(shoes, runs: runs) }

    func wear(_ shoe: Shoe, for workout: UUID) {
        var extras = history.extras(workout)
        extras.shoeId = shoe.id
        history.save(extras)
    }

    var gear: [GearItem] { context.records.list(.gear) }
    func save(_ item: GearItem) { context.records.save(item, .gear) }
    func remove(_ item: GearItem) { context.records.remove(item.id, .gear) }
    /// Gear that needs work, most overdue first. One means due now.
    var service: [(item: GearItem, share: Double)] {
        gear.compactMap { item in item.due(now: context.now()).map { (item, $0) } }.filter { $0.1 >= 0.9 }.sorted { $0.1 > $1.1 }
    }

    // MARK: - Swimming

    var swimTests: [SwimTest] { SwimTest.history(context.records.list(.swimTest), course: course) }
    /// The newest test in this pool. Tests from another pool aren't mixed in.
    var swimPace: ViewState<SwimTest> {
        guard let last = swimTests.last else { return .empty }
        return last.retest(calendar: context.calendar) < context.now() ? .stale(last, lastUpdated: last.date) : .ready(last)
    }
    func save(_ test: SwimTest) { context.records.save(test, .swimTest, happenedAt: test.date) }
    func remove(_ test: SwimTest) { context.records.remove(test.id, .swimTest) }

    func sendOff(reps: Int, distance: Double, rest: Double) -> SendOff? { swimPace.value.flatMap { SendOff.plan(reps: reps, distance: distance, pace: $0.pace, minimumRest: rest) } }

    func strokes(_ workout: UUID, _ stroke: SwimLength.Kind) -> StrokeReport? {
        history.current.extras[workout]?.swim.flatMap { StrokeReport.of($0.lengths, stroke: stroke, course: $0.course) }
    }

    var openWater: [OpenWaterSwim] { context.records.list(.openWater) }
    func save(_ swim: OpenWaterSwim) { context.records.save(swim, .openWater, happenedAt: swim.date) }

    // MARK: - Races

    var races: [RaceEvent] { context.records.list(.race).sorted { $0.day < $1.day } }
    var season: Season { Season(races) }
    var nextRace: (race: RaceEvent, days: Int)? {
        season.next(after: context.now(), calendar: context.calendar).map { ($0, Season.days(to: $0, from: context.now(), calendar: context.calendar)) }
    }
    var phase: SeasonPhase? { season.phase(on: context.now(), calendar: context.calendar) }

    func save(_ race: RaceEvent) { context.records.save(race, .race, happenedAt: race.day) }

    /// Takes the plans of the race with it.
    func remove(_ race: RaceEvent) {
        context.records.remove(race.id, .race)
        context.records.remove(Self.linked(race.id, "budget"), .raceBudget)
        context.records.remove(Self.linked(race.id, "fuel"), .raceFuel)
        for list in context.records.list(.checklist) where list.race == race.id { context.records.remove(list.id, .checklist) }
    }

    func budget(for race: RaceEvent) -> TriathlonBudget? { context.records.find(Self.linked(race.id, "budget"), .raceBudget)?.value }
    func save(_ budget: TriathlonBudget, for race: RaceEvent) { context.records.save(Dated(id: Self.linked(race.id, "budget"), value: budget), .raceBudget) }
    func fuel(for race: RaceEvent) -> RaceFuelPlan? { context.records.find(Self.linked(race.id, "fuel"), .raceFuel)?.value }
    func save(_ plan: RaceFuelPlan, for race: RaceEvent) { context.records.save(Dated(id: Self.linked(race.id, "fuel"), value: plan), .raceFuel) }

    /// The saved list, or a new one to start from. It is kept once the athlete changes it.
    func checklist(for race: RaceEvent) -> RaceChecklist {
        context.records.list(.checklist).first { $0.race == race.id } ?? .template(race.distance, race: race.id)
    }
    func save(_ list: RaceChecklist) { context.records.save(list, .checklist) }
    /// The packing list to print or send.
    func printSheet(for race: RaceEvent) -> PrintSheet {
        .packing(checklist(for: race), race: race, day: race.day.formatted(Date.FormatStyle(date: .long, time: .omitted, calendar: context.calendar, timeZone: context.calendar.timeZone)))
    }

    var bricks: [Brick] { context.records.list(.brick) }
    func save(_ brick: Brick) { context.records.save(brick, .brick, happenedAt: brick.legs.first?.start) }

    /// The logged splits of a race come from a brick on its day.
    var logbook: [RaceCard] {
        RaceCard.logbook(races, splits: Dictionary(races.compactMap { race in budget(for: race).map { (race.id, $0) } }, uniquingKeysWith: { first, _ in first }))
    }

    func volume(of date: Date) -> ViewState<SeasonVolume> {
        history.state.then { SeasonVolume.year(of: date, facts: $0.facts, loads: $0.loads, season: season, calendar: context.calendar) }
    }

    /// The same ID on every device for the one plan of a race, so two devices edit one document.
    nonisolated static func linked(_ id: UUID, _ kind: String) -> UUID {
        var bytes = withUnsafeBytes(of: id.uuid) { Array($0) }
        for (index, byte) in kind.utf8.enumerated() { bytes[index % 16] = bytes[index % 16] &* 31 &+ byte }
        bytes[6] = bytes[6] & 0x0F | 0x80
        bytes[8] = bytes[8] & 0x3F | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7], bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}
