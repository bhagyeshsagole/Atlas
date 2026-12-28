import Foundation

/// A goal with a week for every layer of its pentagon.
struct GoalPlan: Codable, Equatable, Identifiable, Sendable {
    enum Kind: Codable, Hashable, Sendable {
        /// Hours a night.
        case sleep
        /// Kilograms.
        case weight
        /// Seconds for a distance.
        case run(meters: Double)
        /// Kilograms for one repetition.
        case lift(exercise: UUID)
    }

    enum State: Codable, Equatable, Sendable { case active, paused(since: Date), finished(Date), stopped(Date) }

    let id: UUID
    let kind: Kind
    let startedOn: Date
    /// In the unit of the kind.
    let start: Double
    let target: Double
    /// What the body shows now. Nil until enough was measured since the start.
    var now: Double?
    /// Grows by one when a week is repeated.
    var weeks: [GoalWeek]
    var todayStep: GoalStep?
    /// The main step of the next week, to show what comes. Nil in the last week, and for weight, where the numbers decide.
    var nextWeek: StepPicture?
    /// The first finished step after a missed week or three idle days.
    var isComeback = false
    /// The goal that opens first and has the corner on Today.
    var leads = false
    var state = State.active

    /// Nil before the start, during a break and after the last week. On a morning the week before can still wait for its last night.
    var current: GoalWeek? { weeks.last { $0.result == .running } }
}

/// One layer of the pentagon.
struct GoalWeek: Codable, Equatable, Identifiable, Sendable {
    enum Slot: String, Codable, Sendable {
        case ahead, done
        /// The day is over without its step. It stays faint.
        case missed
        /// Sick, injured or on vacation. It asks for nothing.
        case paused
    }
    enum Result: String, Codable, Sendable { case ahead, running, reached, missed, paused }

    /// From 1.
    let number: Int
    /// Seven for nights and days, else one for each session.
    var slots: [Slot]
    /// How many of the slots make the week, such as 5 of 7.
    let needed: Int
    /// The week before was missed, so this one asks for the same.
    var isRepeat = false
    /// Every fourth week and the last one.
    var mark: GoalMark?
    var result = Result.ahead
    /// Its first day. Nil for weeks ahead, because a missed one moves them.
    var startsOn: DayStamp?
    /// What the body showed in this week, for the column of the week. Nil without enough data.
    var measured: Double?
    var id: Int { number }

    var done: Int { slots.filter { $0 == .done }.count }
    var toGo: Int { max(0, needed - done) }
    /// Slots that can still be missed without missing the week.
    var spare: Int { max(0, slots.filter { $0 == .ahead }.count - toGo) }
    /// The week can't be reached any more. Say it once, and the next week repeats it.
    var isLost: Bool { toGo > slots.filter { $0 == .ahead }.count }
}

/// What the body should show in a week. Ticking off steps never reaches it.
struct GoalMark: Codable, Equatable, Sendable {
    let expected: Double
    /// Nil until there is enough data to say.
    var measured: Double?
    /// Weight loss, a run and a pulse go down. Sleep and a lift go up.
    let isLowerBetter: Bool

    var isReached: Bool { measured.map { isLowerBetter ? $0 <= expected : $0 >= expected } ?? false }
}

/// The one thing to do today.
struct GoalStep: Codable, Equatable, Identifiable, Sendable {
    enum Reason: Codable, Equatable, Sendable {
        case earlierThanUsual(minutes: Int), keepWakeTime
        /// Below zero for someone who wants to gain.
        case energyGap(kcal: Int)
        /// Atlas doesn't know yet how much energy the person uses, so it collects weigh-ins and meals first.
        case weighIn
        case hardSession, easySession, longSession, workingWeight
        /// The session of a week with a mark. Only an effort like this lets the body answer.
        case test
        case rest
        /// Another exercise worked the same muscle today, so this lift waits.
        case muscleRest(String)

        var isRest: Bool { switch self { case .rest, .muscleRest: true; default: false } }
    }

    /// The goal and the day, so ticking it off twice counts once.
    let id: String
    let goal: UUID
    let day: Date
    let reason: Reason
    /// When it begins, such as a bedtime. The reminder comes before it.
    var time: Date?
    let picture: StepPicture
    /// False when data decides, such as food that is logged. Lights out can be ticked off, and the measured night has the last word.
    let canTickOff: Bool
    var isDone = false
    /// Fewer than four weigh-ins this week and none today. A second, small line under the step.
    var asksForWeight = false
    /// The day of the next run or lift of this week, for a day that has none or is done.
    var next: Date?
}

/// What the dots of a step show. Every value is real or missing.
enum StepPicture: Codable, Equatable, Sendable {
    /// Minutes after midnight. A bedtime before midnight is above 1,080.
    struct Night: Codable, Equatable, Sendable { let lightsLow: Int, bed: Int, wake: Int; var usualBed: Int?, usualWake: Int? }
    struct Energy: Codable, Equatable, Sendable { let burned: Int, target: Int; var eaten: Int? }
    struct Segment: Codable, Equatable, Sendable {
        enum Effort: String, Codable, Sendable { case easy, steady, hard, rest }
        let effort: Effort, seconds: Int
        var meters: Double?
        /// Seconds for a kilometer.
        var pace: Double?
    }
    struct SetBlock: Codable, Equatable, Sendable { let kg: Double, reps: Int; var isWarmup = false }

    case night(Night)
    case energyGap(Energy)
    /// The last seven mornings, oldest first. Nil on a day without a weigh-in.
    case weighIns([Double?])
    case intervals([Segment])
    case sets([SetBlock])
}

/// What Atlas says about a target before a goal starts.
enum GoalCheck: Equatable, Sendable {
    case realistic(weeks: Int)
    case stretch(weeks: Int, closer: Double)
    case tooFar(closer: Double)
    case refused(Refusal)
    /// Nights, weigh-ins or sessions that Atlas needs before it can say anything.
    case needsData(missing: Int)
    /// The person has to answer something first. Losing weight is never planned without a height and an age.
    case needsAnswers([Question])

    enum Question: Hashable, Sendable {
        case height, birthYear
        /// The device gives hours without times, so Atlas asks when the person usually goes to bed and gets up.
        case usualTimes
    }

    var canStart: Bool { switch self { case .realistic, .stretch: true; default: false } }

    enum Refusal: Equatable, Sendable {
        case underHealthyWeight(limit: Double), under18, belowCalorieFloor
        /// The longest run can't grow far enough in sixteen weeks. `closer` is a distance in meters.
        case distanceTooLong(closer: Double)
        /// Another active goal pulls the other way. It could come afterwards.
        case conflicts(with: UUID)
        case tooManyGoals
        case alreadyThere
    }
}
