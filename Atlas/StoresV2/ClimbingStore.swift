import Foundation
import Observation

/// Projects, pyramids, hangboard sessions and hands.
@MainActor @Observable
final class ClimbingStore {
    /// Tries in the session that runs now. It survives a restart, so the rest clock is right when the app opens again.
    private(set) var burns: BurnCounter { didSet { context.set(burns, "burns") } }
    /// The hangboard timer. Its phases come from the start time, so nothing has to run in the background.
    private(set) var clock: IntervalClock? { didSet { context.set(clock, "hangClock"); clockChanged?(clock) } }
    /// The app plans the alerts for a locked screen with it.
    @ObservationIgnored var clockChanged: ((IntervalClock?) -> Void)?
    /// The scale the athlete reads grades in. Grades keep the scale they were logged with.
    var boulderScale: GradeScale { didSet { context.set(boulderScale, "boulderScale") } }
    var ropeScale: GradeScale { didSet { context.set(ropeScale, "ropeScale") } }

    private let context: AthleteContext
    private let history: HistoryStore
    private let weather: any CragWeatherSource

    init(_ context: AthleteContext, history: HistoryStore, weather: any CragWeatherSource = NoCragWeather()) {
        self.context = context
        self.history = history
        self.weather = weather
        burns = context.setting("burns", BurnCounter())
        clock = context.setting("hangClock", nil)
        boulderScale = context.setting("boulderScale", .vScale)
        ropeScale = context.setting("ropeScale", .yds)
    }

    // MARK: - Tries

    func log(_ outcome: ClimbOutcome, project: UUID? = nil) { burns.log(outcome, project: project, at: context.now()) }
    func undo() { burns.undo() }
    func startSession() { burns = BurnCounter() }

    // MARK: - Pyramids

    /// Gym and rock are apart, because their grades aren't the same.
    func pyramid(_ scale: GradeScale, place: ClimbPlace?) -> ViewState<ClimbPyramid> {
        history.state.then { history in
            let pyramid = ClimbPyramid(history.climbs, in: scale, place: place)
            return pyramid.rows.isEmpty ? .empty : .ready(pyramid)
        }
    }

    /// The same grade in the scale the athlete reads. Several grades can match one.
    func shown(_ grade: String, _ scale: GradeScale) -> [String] {
        let target = scale.isBouldering ? boulderScale : ropeScale
        return scale == target ? [grade] : scale.convert(grade, to: target)
    }

    // MARK: - Projects

    /// Open projects first, and the ones with the nearest reset at the top.
    var projects: [(project: ClimbProject, progress: ClimbProject.Progress)] {
        context.records.list(.climbProject).map { ($0, $0.progress(history.current.climbs, now: context.now(), calendar: context.calendar)) }
            .sorted { a, b in
                func rank(_ item: (project: ClimbProject, progress: ClimbProject.Progress)) -> (Int, Int, String) {
                    (item.project.archived ? 2 : item.progress.sentOn != nil ? 1 : 0, item.progress.daysLeft ?? .max, item.project.name)
                }
                return rank(a) < rank(b)
            }
    }

    func save(_ project: ClimbProject) { context.records.save(project, .climbProject) }
    func remove(_ project: ClimbProject) { context.records.remove(project.id, .climbProject) }

    // MARK: - Hangboard

    func start(_ plan: IntervalPlan) { clock = IntervalClock(plan, startedAt: context.now()) }
    func pause() { clock?.pause(at: context.now()) }
    func resume() { clock?.resume(at: context.now()) }
    func skip() { clock?.skip(at: context.now()) }
    func adjust(by seconds: Int) { clock?.adjust(by: seconds, at: context.now()) }
    func stop() { clock = nil }

    var hangSessions: [HangSession] { context.records.list(.hangSession) }
    func finish(_ sets: [HangSet], bodyweightKg: Double?) {
        guard let clock, !sets.isEmpty else { return stop() }
        let session = HangSession(date: context.now(), plan: clock.plan, sets: sets, bodyweightKg: bodyweightKg)
        context.records.save(session, .hangSession, happenedAt: session.date)
        stop()
    }

    // MARK: - Hands and conditions

    var checks: [HandCheck] { context.records.list(.handCheck).map(\.value) }
    var advice: HandCheck.Advice? { HandCheck.advice(checks, now: context.now()) }
    func save(_ check: HandCheck) { context.records.save(Dated(value: check), .handCheck, happenedAt: check.date) }

    /// Fails with `needsSetup` until the owner turns Apple Weather on, and with `unreadable` when the map has no such place. The athlete can always type the conditions.
    func conditions(at place: String) async -> Result<CragConditions, Problem> {
        do { return .success(try await weather.conditions(at: place, on: context.now())) } catch { return .failure(Problem(error) ?? .other) }
    }
    /// What the athlete noted before, newest first.
    var cragNotes: [CragConditions] { context.records.list(.crag).map(\.value) }
    /// Keeps only the athlete's own words and numbers. See `CragConditions.note`.
    func save(_ conditions: CragConditions) { context.records.save(Dated(value: conditions.note), .crag, happenedAt: conditions.date) }
}
