import Foundation

/// What is saved about a goal. Its pentagon is worked out from this, the logs and what the devices measured.
struct Goal: Codable, Equatable, Identifiable, Sendable {
    /// Days off that the person asked for. Without a last day they go on until the person continues.
    struct Pause: Codable, Equatable, Sendable {
        let from: DayStamp
        var to: DayStamp?
    }

    /// The usual times before the goal, in minutes after the midnight before the evening. Half past midnight is 1,470.
    struct Rhythm: Codable, Equatable, Sendable {
        /// When the person usually lies down.
        let bed: Int
        /// Minutes after the midnight before the morning.
        let wake: Int
        /// How much earlier the bedtime gets in the end, in minutes.
        var shift = 0
    }

    enum End: Codable, Equatable, Sendable { case finished(DayStamp), stopped(DayStamp) }

    static let weeks = 4...16
    static let maximum = 3
    /// Weeks added at the end when every step was done and the body needs longer.
    static let extraWeeks = 2
    /// A bedtime moves by this much from one week to the next.
    static let bedtimeStep = 15
    /// Minutes before bed when the lights go low.
    static let windDown = 45

    let id: UUID
    let kind: GoalPlan.Kind
    var startedOn: DayStamp
    let start: Double
    let target: Double
    /// Weeks when none is missed.
    let length: Int
    var rhythm: Rhythm?
    /// Runs or lifting sessions in a week.
    var sessions = 3
    /// Days whose step was ticked off by hand. Each is a document of its own, so two phones never undo each other.
    var ticks: Set<DayStamp> = []
    var pauses: [Pause] = []
    /// Days on which the person went on after Atlas had paused an unused goal.
    var resumed: [DayStamp] = []
    /// Weeks that are over for good, as they ended. A new phone can't measure old nights again.
    var closed: [GoalWeek] = []
    var leads = false
    var end: End?
    /// The last measured value of a goal that ended.
    var last: Double?
    /// Weeks in which Atlas has set the food target.
    var fedWeeks: [Int] = []

    private enum CodingKeys: String, CodingKey { case id, kind, startedOn, start, target, length, rhythm, sessions, pauses, resumed, closed, leads, end, last, fedWeeks }

    /// Weight loss and a faster run go down.
    var isLowerBetter: Bool { target < start }
    var isActive: Bool { end == nil }

    func isMark(_ stage: Int) -> Bool { stage % 4 == 0 || stage >= length }
    func isMet(by value: Double) -> Bool { isLowerBetter ? value <= kind.rounded(target) : value >= kind.rounded(target) }

    /// What the body should show in a week. Nobody is perfect in five of seven nights, so marks before the last one ask for less.
    func expected(_ stage: Int) -> Double {
        let part = Double(min(stage, length)), all = Double(length)
        let share: Double = switch kind {
        case _ where stage >= length: 1
        case .sleep: rhythm.map { Double(shift(stage)) / Double(max($0.shift, 1)) * 0.8 } ?? part / all
        // Both are averages over a week or three sessions, so they show the middle of the way.
        case .weight, .lift: (part - 0.5) / (all - 0.5)
        case .run: part / all
        }
        return kind.rounded(start + (target - start) * share)
    }

    /// Minutes earlier than usual in a week.
    func shift(_ stage: Int) -> Int { min(Self.bedtimeStep * stage, rhythm?.shift ?? 0) }
    /// The planned time to lie down, in minutes after the midnight before the evening.
    func bed(_ stage: Int) -> Int? { rhythm.map { $0.bed - shift(stage) } }
}

/// A step that was ticked off by hand.
struct GoalTick: Codable, Equatable, Identifiable, Sendable {
    /// From the goal and the day, so a second tap changes nothing.
    let id: UUID
    let goal: UUID
    let day: DayStamp
}

extension GoalPlan.Kind {
    /// Nights and days have seven places in a week, and sessions have one each.
    var isDaily: Bool { self == .sleep || self == .weight }

    /// Whole five minutes, 100 grams, seconds and half kilograms. Expected and measured values round the same way.
    func rounded(_ value: Double) -> Double {
        switch self {
        case .sleep: (value * 12).rounded() / 12
        case .weight: (value * 10).rounded() / 10
        case .run: value.rounded()
        case .lift: (value * 2).rounded() / 2
        }
    }
}

/// Everything a goal is judged by, sorted by day once.
struct GoalFacts: Sendable {
    struct Food: Equatable, Sendable {
        let kcal: Double
        let isComplete: Bool?
    }

    struct Lift: Equatable, Sendable {
        /// Oldest first.
        var points: [StrengthPoint] = []
        var needsDeload = false
        var isBarbell = true
        /// The main muscle, and the days on which any exercise worked it.
        var muscle: String?
        var muscleDays: Set<DayStamp> = []
    }

    private struct Off: Sendable { let from: DayStamp, to: DayStamp?, kind: AthleteMode.Kind }

    let calendar: Calendar
    let now: Date
    let today: DayStamp
    /// By the evening they belong to. The night into Tuesday is Monday's.
    private(set) var nights: [DayStamp: Night] = [:]
    private(set) var weights: [DayStamp: Double] = [:]
    private(set) var food: [DayStamp: Food] = [:]
    private(set) var runs: [(day: DayStamp, run: RunRecord)] = []
    private(set) var runDays: Set<DayStamp> = []
    /// By the exercise of a goal.
    var lifts: [UUID: Lift] = [:]
    /// The first day with any lifting.
    var firstLift: DayStamp?
    private var off: [Off] = []
    /// Evenings of an illness or a journey, which say nothing about a normal night.
    private var unusual: Set<DayStamp> = []

    var targets: [FoodTarget] = []
    var target: FoodTarget?
    var expenditure: Expenditure?
    var tracksFood = true
    /// The person's own limit. Atlas sets 1,600 when they never chose one.
    var calorieFloor = 1_600
    var heightCm: Double?
    /// The lowest age that fits what the person entered.
    var age: Int?
    var band: RecoveryScore.Band?
    var gym = GymProfile.preset(.commercial, name: "", unit: .kg)
    var unit = MassUnit.kg
    /// When the person usually starts a sport, in minutes after midnight.
    var usualStarts: [Discipline: Int] = [:]

    init(now: Date, calendar: Calendar, nights: [Night] = [], weighings: [Weighing] = [], intake: [IntakeDay] = [], runs: [RunRecord] = [], modes: [AthleteMode] = []) {
        self.now = now
        self.calendar = calendar
        today = DayStamp(now, calendar: calendar)
        for night in nights where night.hours > 0 { self.nights[Self.move(DayStamp(night.day, calendar: calendar), -1, calendar)] = night }
        weights = Dictionary(grouping: weighings) { DayStamp($0.day, calendar: calendar) }.mapValues { $0.map(\.kg).reduce(0, +) / Double($0.count) }
        food = Dictionary(intake.map { (DayStamp($0.day, calendar: calendar), Food(kcal: $0.kcal, isComplete: $0.isComplete)) }, uniquingKeysWith: { _, last in last })
        // No goal looks back further than its longest plan and the weeks before it.
        let since = now.addingTimeInterval(-300 * 86_400)
        self.runs = runs.filter { $0.date >= since && $0.date <= now }.sorted { $0.date < $1.date }.map { (DayStamp(AthleteDay.of($0.date, calendar: calendar), calendar: calendar), $0) }
        runDays = Set(self.runs.filter { $0.run.seconds >= 600 || $0.run.meters >= 1_500 }.map(\.day))
        off = modes.map { Off(from: DayStamp($0.start, calendar: calendar), to: $0.end.map { DayStamp($0, calendar: calendar) }, kind: $0.kind) }
        unusual = Set(modes.baselineGaps(through: now, calendar: calendar).map { DayStamp($0, calendar: calendar) })
    }

    // MARK: - Days

    private static func move(_ day: DayStamp, _ days: Int, _ calendar: Calendar) -> DayStamp {
        guard let date = day.date(calendar: calendar), let moved = calendar.date(byAdding: .day, value: days, to: date) else { return day }
        return DayStamp(moved, calendar: calendar)
    }

    func day(_ day: DayStamp, _ days: Int) -> DayStamp { Self.move(day, days, calendar) }
    func date(_ day: DayStamp) -> Date { day.date(calendar: calendar) ?? now }
    func days(from first: DayStamp, to last: DayStamp) -> Int { calendar.dateComponents([.day], from: date(first), to: date(last)).day ?? 0 }

    /// Sick days and vacation pause every goal. An injury pauses training, and sleep and food go on.
    func isOff(_ day: DayStamp, for goal: Goal) -> Bool {
        goal.pauses.contains { $0.from <= day && $0.to.map { day <= $0 } ?? true } || off.contains { mode in
            guard mode.from <= day, mode.to.map({ day <= $0 }) ?? true else { return false }
            return switch mode.kind {
            case .sick, .vacation: true
            case .injury: !goal.kind.isDaily
            case .travel: false
            }
        }
    }

    /// Evenings before today whose nights say what is normal.
    func usualNights(_ count: Int) -> [Night] {
        (1...count).map { day(today, -$0) }.filter { !unusual.contains($0) && !unusual.contains(day($0, 1)) }.compactMap { nights[$0] }
    }

    // MARK: - What the body shows

    /// The body's answer over some days, rounded like the goal. Nil without enough data, never a guess.
    func measured(_ goal: Goal, from first: DayStamp, through last: DayStamp, least: Int? = nil) -> Double? {
        let value: Double?
        switch goal.kind {
        case .sleep:
            let hours = nights.filter { $0.key >= first && $0.key <= last }.map(\.value.hours)
            value = hours.count >= least ?? 4 ? hours.reduce(0, +) / Double(hours.count) : nil
        case .weight:
            let found = weights.filter { $0.key >= first && $0.key <= last }.map(\.value)
            value = found.count >= least ?? 3 ? found.reduce(0, +) / Double(found.count) : nil
        case .run(let meters):
            let since = max(goal.startedOn, day(last, -27)), before = VDOT.needed(meters: meters, seconds: goal.start).value
            let found = runs.filter { $0.day >= since && $0.day <= last && $0.run.isMeasured }.compactMap { VDOT(meters: $0.run.meters, seconds: $0.run.seconds) }
            // An easy run would only show how easy it was.
            value = found.max { $0.value < $1.value }.flatMap { $0.value >= before * 0.95 ? $0.seconds(meters: meters) : nil }
        case .lift(let exercise):
            let since = max(goal.startedOn, day(last, -27))
            let found = (lifts[exercise]?.points ?? []).filter { point in
                let day = stamp(point.date)
                return day >= since && day <= last
            }
            let recent = found.compactMap(\.oneRepMax).suffix(3)
            // A weight that was really on the bar counts for more than any estimate.
            let lifted = found.filter { $0.topReps >= 1 }.map(\.topKg).max() ?? 0
            value = recent.count >= least ?? 2 ? max(recent.reduce(0, +) / Double(recent.count), lifted) : lifted >= goal.target ? lifted : nil
        }
        return value.map(goal.kind.rounded)
    }

    /// The day of an activity. After midnight it still belongs to the evening.
    func stamp(_ date: Date) -> DayStamp { DayStamp(AthleteDay.of(date, calendar: calendar), calendar: calendar) }

    /// The time on the clock in the middle of several times around midnight, in minutes.
    static func middle(_ minutes: [Double]) -> Double? {
        guard !minutes.isEmpty else { return nil }
        let angles = minutes.map { $0 / 1_440 * 2 * .pi }
        let middle = atan2(angles.map(sin).reduce(0, +), angles.map(cos).reduce(0, +)) / (2 * .pi) * 1_440
        return middle < 0 ? middle + 1_440 : middle
    }

    func minutes(_ date: Date) -> Double { Double(calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)) }
}

extension VDOT {
    /// The fitness a time asks for, also outside the range where a run may say something about fitness, such as a marathon over four hours.
    static func needed(meters: Double, seconds: Double) -> VDOT {
        var low = 5.0, high = 95.0
        for _ in 0..<40 {
            let middle = (low + high) / 2
            if VDOT(middle).seconds(meters: meters) > seconds { low = middle } else { high = middle }
        }
        return VDOT((low + high) / 2)
    }
}
