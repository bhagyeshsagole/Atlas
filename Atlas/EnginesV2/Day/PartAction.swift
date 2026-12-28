import Foundation

/// What a person can tap on the pentagon: one of its corners, or the middle.
enum DayPart: String, Codable, CaseIterable, Identifiable, Sendable {
    case sleep, energy, protein, training, goalStep, body
    var id: Self { self }

    init(_ kind: DayShape.Kind) {
        self = switch kind { case .sleep: .sleep; case .energy: .energy; case .protein: .protein; case .training: .training; case .goalStep: .goalStep }
    }
}

/// One entry in the panel of a part. The first one of a list is the main action, and the interface writes the words.
struct PartAction: Hashable, Identifiable, Sendable {
    enum Kind: Hashable, Sendable {
        case resume, start(Discipline), emptySession, planSession, logWorkout, templates, hangTimer
        case logMeal, mealPhoto, describeMeal, meals, setFoodTarget
        case intake(IntakeEntry.Kind)
        case logNight, chooseSleepDevice, bedtime
        case tickOffStep, startGoal, checklist(UUID)
        case feeling, journal, logWeight, sickOrInjured, measurements
        /// The line that reads typed or spoken text.
        case typeOrDictate
    }

    let part: DayPart
    let kind: Kind
    /// The day the entry belongs to. The panel names it when it isn't today.
    let day: Date
    var isMain = false
    var id: Kind { kind }

    struct Moment: Sendable {
        var day: Date
        var isToday = true
        var isInSession = false
        var tracksFood = true
        var hasFoodTarget = true
        /// A device measured last night, so there is nothing to type.
        var hasMeasuredNight = false
        var hasGoal = false
        var hasMeals = false
        /// Most likely first.
        var sports: [Discipline] = []
        var checklist: UUID?
    }

    /// Everything the old quick log could do has a place in one of the six lists.
    static func all(for part: DayPart, _ moment: Moment) -> [PartAction] {
        var kinds: [Kind]
        let drinks = IntakeEntry.Kind.allCases.map(Kind.intake)
        switch part {
        case .sleep:
            kinds = moment.hasMeasuredNight ? [.chooseSleepDevice, .logNight] : [.logNight, .chooseSleepDevice]
            if moment.isToday { kinds.append(.bedtime) }
        case .energy, .protein:
            kinds = [.logMeal, .mealPhoto, .describeMeal]
            if moment.hasMeals { kinds.append(.meals) }
            // The round button always adds food. Without a target the corner can't fill, so that comes right after.
            if !moment.hasFoodTarget { kinds.insert(.setFoodTarget, at: 1) }
            if part == .energy { kinds += drinks }
        case .training:
            // A timer and a running session belong to now. A past day only takes finished workouts.
            let sports = moment.sports.isEmpty ? [Discipline.lifting] : moment.sports
            kinds = !moment.isToday ? [.logWorkout] : (moment.isInSession ? [.resume] : sports.map(Kind.start) + [.emptySession, .planSession]) + [.logWorkout, .templates, .hangTimer]
        case .goalStep:
            kinds = (moment.hasGoal ? [.tickOffStep] : [.startGoal]) + [.logWeight] + (moment.checklist.map { [.checklist($0)] } ?? [])
        case .body:
            kinds = [.feeling, .journal, .logWeight, .sickOrInjured, .measurements] + (moment.tracksFood ? [] : drinks)
        }
        if moment.isToday { kinds.append(.typeOrDictate) }
        return kinds.enumerated().map { PartAction(part: part, kind: $1, day: moment.day, isMain: $0 == 0) }
    }
}

/// A month of small pentagons.
struct MonthShapes: Equatable, Sendable {
    struct Small: Codable, Equatable, Identifiable, Sendable {
        let day: Date
        /// The share of each part, clockwise from the tip. A part that isn't known is missing here.
        let parts: [DayShape.Kind: Double]
        /// Which parts the day has at all.
        let kinds: [DayShape.Kind]
        let body: [BodyResponse.Sign: Double]
        let isComplete: Bool
        var id: Date { day }
    }

    /// The first day of the month.
    let month: Date
    /// Only days with something in them, by the start of the day.
    let days: [Date: Small]
    /// False while older days are still being read.
    var isLoaded = true
}

extension MonthShapes.Small {
    /// Nil for a day without anything in it.
    init?(_ shape: DayShape, _ body: BodyResponse?) {
        let parts = Dictionary(uniqueKeysWithValues: shape.corners.compactMap { corner in corner.value.map { (corner.kind, $0) } })
        // An unplanned day without training has a zero there, and that alone is no data.
        guard parts.contains(where: { $0.key != .training || $0.value > 0 && shape[.training]?.amount == 1 }) || body != nil else { return nil }
        self.init(day: shape.day, parts: parts, kinds: shape.corners.map(\.kind), body: Dictionary((body?.parts ?? []).map { ($0.sign, $0.position) }, uniquingKeysWith: { a, _ in a }), isComplete: shape.isComplete)
    }
}
