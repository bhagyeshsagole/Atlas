import Foundation

/// One day as a pentagon: what the person did, corner by corner. The middle comes from `BodyResponse`.
struct DayShape: Codable, Equatable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable { case sleep, energy, protein, training, goalStep }

    struct Corner: Codable, Equatable, Identifiable, Sendable {
        let kind: Kind
        /// The share of its dots to light, from 0 to 1. Nil means nobody logged it, which is different from zero.
        let value: Double?
        /// Hours, kilocalories, grams, sessions or steps.
        var amount: Double?
        var target: Double?
        /// The day needs it, and the person can still do something about it.
        var isInHand = false
        var isDone = false
        /// More energy than the target allows.
        var isOver = false
        var id: Kind { kind }
        var left: Double? { target.flatMap { target in amount.map { max(0, target - $0) } } }
    }

    let day: Date
    /// An old day that is compared with the first food target Atlas knows, because it didn't keep targets then.
    var isTargetAssumed = false
    /// Three to five, clockwise from the tip.
    let corners: [Corner]
    /// Where this person normally is at this hour. Only for today, and only after a week.
    var usual: [Kind: Double]?
    let sentence: DaySentence
    /// Everything the day needed is done, and the person did at least one of those things. Sleep never counts, because nobody can change last night.
    let isComplete: Bool

    subscript(_ kind: Kind) -> Corner? { corners.first { $0.kind == kind } }
}

/// The one thing to say about a day. The interface writes the words.
enum DaySentence: Codable, Equatable, Sendable {
    case sick
    case bodyLow(BodyResponse.Sign)
    case shortNight(hours: Double)
    /// The body is fine, and sleep or load still asks for an easy day.
    case easyDay(because: EasyReason)
    case complete
    /// One corner is close enough to close it now.
    case canClose(DayShape.Kind)
    /// One corner is further behind than usual at this hour.
    case behind(DayShape.Kind)
    case onTrack(open: Int)
    /// Atlas is still finding out what is normal.
    case learning(daysLeft: Int)
    case nothingYet

    enum EasyReason: String, Codable, Sendable { case sleep, load }
}

/// Whether a day is for training. Atlas has no fixed schedule, so the week's target and the person's habits decide.
enum TrainingDay: String, Codable, Sendable {
    case trained
    /// The week needs this day, or the person usually trains on it.
    case planned
    /// Training would be welcome and nothing is lost without it.
    case open
    case rest

    /// `sessions` are start times. `target` is for a week that starts on Monday.
    static func of(_ day: Date, sessions: [Date], target: Int, mustRest: Bool = false, calendar: Calendar = .current) -> TrainingDay {
        of(day, counts: Dictionary(sessions.map { (AthleteDay.of($0, calendar: calendar), 1) }, uniquingKeysWith: +), target: target, mustRest: mustRest, calendar: calendar)
    }

    /// `counts` are the sessions of each day, by its start. Two in one day are two of the week's target.
    static func of(_ day: Date, counts: [Date: Int], target: Int, mustRest: Bool = false, calendar: Calendar = .current) -> TrainingDay {
        let today = calendar.startOfDay(for: day)
        func trained(_ back: Int) -> Int { calendar.date(byAdding: .day, value: -back, to: today).flatMap { counts[$0] } ?? 0 }
        if trained(0) > 0 { return .trained }
        if mustRest { return .rest }
        guard target > 0, let week = calendar.mondayWeek(of: today) else { return .open }
        let daysLeft = calendar.dateComponents([.day], from: today, to: week.end).day ?? 1
        let left = target - (0..<max(0, 7 - daysLeft)).map { trained($0 + 1) }.reduce(0, +)
        guard left > 0 else { return .rest }
        if left >= daysLeft { return .planned }
        // Trained on this weekday in at least three of the last six weeks.
        return (1...6).filter { trained(7 * $0) > 0 }.count >= 3 ? .planned : .open
    }
}

extension DayShape {
    struct Input: Sendable {
        enum Goal: Codable, Equatable, Sendable {
            /// No goal yet. The corner invites the person to start one.
            case invitation
            /// The person doesn't want one.
            case hidden
            case steps(done: Int, all: Int)
        }

        var day: Date
        var sleepHours: Double?
        var sleepNeed = 8.0
        var tracksFood = true
        /// Nil on a day without a meal.
        var kcal: Double?
        var proteinG: Double?
        var target: FoodTarget?
        var isTargetAssumed = false
        var training = TrainingDay.open
        /// The share of a running session, once it has a first set.
        var sessionProgress: Double?
        var goal = Goal.invitation
        var usual: [Kind: Double]?
        var body: ViewState<BodyResponse> = .empty
        var recovery: RecoveryScore?
        var isSick = false
    }

    init(_ input: Input) {
        let corners = Self.corners(input)
        let needed = corners.filter(\.isInHand)
        // A rest day asks for nothing, so it can't complete the day at midnight.
        let isComplete = needed.allSatisfy(\.isDone) && needed.contains { ($0.amount ?? 0) > 0 }
        self.init(day: input.day, isTargetAssumed: input.isTargetAssumed && input.tracksFood, corners: corners, usual: input.usual,
                  sentence: Self.sentence(input, corners, isComplete), isComplete: isComplete)
    }

    private static func corners(_ input: Input) -> [Corner] {
        let need = max(input.sleepNeed, 1)
        var corners = [Corner(kind: .sleep, value: input.sleepHours.map { share($0 / need) }, amount: input.sleepHours, target: need,
                              isDone: input.sleepHours.map { $0 >= need } ?? false)]
        if input.tracksFood {
            let target = input.target.map { Double($0.kcal) }.flatMap { $0 > 0 ? $0 : nil }, protein = input.target.map { Double($0.proteinG) }.flatMap { $0 > 0 ? $0 : nil }
            let eaten = target.flatMap { target in input.kcal.map { $0 / target } }
            corners.append(Corner(kind: .energy, value: eaten.map(energy), amount: input.kcal, target: target, isInHand: target != nil,
                                  isDone: eaten.map { (0.9...1.1).contains($0) } ?? false, isOver: eaten.map { $0 > 1.1 } ?? false))
            let grams = protein.flatMap { protein in input.proteinG.map { $0 / protein } }
            corners.append(Corner(kind: .protein, value: grams.map(share), amount: input.proteinG, target: protein, isInHand: protein != nil, isDone: grams.map { $0 >= 0.97 } ?? false))
        }
        let isDone = input.training == .trained || input.training == .rest
        corners.append(Corner(kind: .training, value: isDone ? 1 : share(input.sessionProgress ?? 0), amount: input.training == .trained ? 1 : 0, target: input.training == .rest ? 0 : 1,
                              isInHand: input.training != .open || input.sessionProgress != nil, isDone: isDone))
        switch input.goal {
        // A day without a step is part of the plan, like a rest day.
        case .steps(let done, let all):
            corners.append(Corner(kind: .goalStep, value: all > 0 ? share(Double(done) / Double(all)) : 1, amount: Double(done), target: Double(all), isInHand: true, isDone: done >= all))
        // Two corners can't make a shape, so the invitation comes back when only sleep and training are left.
        case .hidden where corners.count >= 3: break
        case .hidden, .invitation: corners.append(Corner(kind: .goalStep, value: nil))
        }
        return corners
    }

    private static func share(_ value: Double) -> Double { value.isFinite ? min(max(value, 0), 1) : 0 }

    /// Full from 90% of the target to 110%, then it falls until nothing is left at 140%.
    static func energy(_ eaten: Double) -> Double { eaten <= 1.1 ? share(eaten / 0.9) : share(1 - (eaten - 1.1) / 0.3) }

    private static func sentence(_ input: Input, _ corners: [Corner], _ isComplete: Bool) -> DaySentence {
        // Only this morning's reading may speak. An older one is shown, with its date.
        let body: BodyResponse? = if case .ready(let body) = input.body { body } else { nil }
        if input.isSick || body?.isSick == true { return .sick }
        if let low = body?.lowest { return .bodyLow(low.sign) }
        if let hours = input.sleepHours, hours < input.sleepNeed * 0.7 { return .shortNight(hours: hours) }
        if let score = input.recovery, score.band == .easy || score.band == .rest {
            let reason = score.drivers.filter { $0.effect < 0 }.min { $0.effect < $1.effect }?.kind
            if reason == .sleep { return .easyDay(because: .sleep) }
            if reason == .load { return .easyDay(because: .load) }
        }
        if isComplete { return .complete }
        let open = corners.filter { $0.isInHand && !$0.isDone && !$0.isOver }
        func gap(_ corner: Corner) -> Double { (input.usual?[corner.kind] ?? 0) - (corner.value ?? 0) }
        let late = open.max { gap($0) < gap($1) }.flatMap { gap($0) >= 0.2 ? $0 : nil }
        // Someone who normally has something by now is behind. For everyone else an empty day is only a new one.
        if late == nil, corners.allSatisfy({ ($0.value ?? 0) == 0 }) {
            if case .insufficientData(let days, let required) = input.body { return .learning(daysLeft: max(1, required - days)) }
            if body == nil { return .nothingYet }
        }
        // Food that is almost there first, then a session or a step, because those can be done in one go.
        if let close = open.filter({ $0.kind == .energy || $0.kind == .protein }).max(by: { ($0.value ?? 0) < ($1.value ?? 0) }), (close.value ?? 0) >= 0.65 { return .canClose(close.kind) }
        if let late { return .behind(late.kind) }
        if let step = open.first(where: { $0.kind == .goalStep }) ?? open.first(where: { $0.kind == .training }) { return .canClose(step.kind) }
        return .onTrack(open: open.count)
    }
}

/// The food target and the day it began. A new one never changes an older day.
struct FoodTarget: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    /// Its first day. A calendar day and no moment, so travel never moves it.
    let since: DayStamp
    var kcal: Int
    var proteinG: Int
    var floor: Int?
}

extension [FoodTarget] {
    /// The target that applied on a day. Before the first known one that one is assumed, so a new target never changes an old day.
    func on(_ day: DayStamp, current: FoodTarget?) -> (target: FoodTarget, isAssumed: Bool)? {
        if let known = filter({ $0.since <= day }).max(by: { $0.since < $1.since }) { return (known, false) }
        return (self.min { $0.since < $1.since } ?? current).map { ($0, true) }
    }
}
