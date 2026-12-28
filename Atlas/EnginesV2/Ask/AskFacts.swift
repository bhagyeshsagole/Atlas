import Foundation

/// What a question can ask about. The raw values are the words of the tool set on the server, so a new one needs a new tool set.
enum AskMetric: String, Codable, CaseIterable, Sendable {
    case sleep = "sleep_hours", hrv, restingPulse = "resting_heart_rate", breathing = "breathing_rate", weight = "body_weight"
    /// WHOOP's own scores.
    case strain = "whoop_strain", strapRecovery = "whoop_recovery"
    case energy = "calories", protein, water, caffeine
    case workouts, trainingMinutes = "training_minutes", load = "training_load", sets = "hard_sets", lifted = "weight_lifted", distance = "run_distance", climbs

    /// Measured on the body. It leaves the phone only when the person allowed that.
    var isHealth: Bool { [.sleep, .hrv, .restingPulse, .breathing, .weight].contains(self) || isStrap }
    var isStrap: Bool { self == .strain || self == .strapRecovery }
    /// Adds up over a week, and a day without an entry is a zero. The others have a mean over the days with an entry.
    var addsUp: Bool { [.workouts, .trainingMinutes, .load, .sets, .lifted, .distance, .climbs].contains(self) }
    /// Today isn't over, so it would pull a mean down.
    var growsToday: Bool { [.energy, .protein, .water, .caffeine, .strain].contains(self) }

    var unit: AskValue.Unit {
        switch self {
        case .sleep: .hours
        case .hrv: .milliseconds
        case .restingPulse: .beats
        case .breathing: .breaths
        case .weight, .lifted: .kilograms
        case .strain: .strain
        case .strapRecovery: .percent
        case .energy: .kilocalories
        case .protein: .grams
        case .water: .milliliters
        case .caffeine: .milligrams
        case .workouts, .load, .sets, .climbs: .count
        case .trainingMinutes: .minutes
        case .distance: .meters
        }
    }

    /// For the assistant, not for the screen.
    var words: String { rawValue.replacingOccurrences(of: "_", with: " ") }
}

/// An amount in Atlas's own units, and its text in the person's.
struct AskValue: Codable, Equatable, Sendable {
    enum Unit: String, Codable, Sendable { case hours, milliseconds, beats, breaths, kilograms, kilocalories, grams, milliliters, milligrams, count, minutes, seconds, meters, secondsPerKilometer, percent, reps, strain }

    let amount: Double
    let unit: Unit

    /// One way to write a value everywhere in an answer. A change is written without its sign, because the fact says which way it went.
    func text(mass: MassUnit, miles: Bool, locale: Locale = .current) -> String {
        func number(_ value: Double, _ digits: Int = 0) -> String { value.formatted(.number.precision(.fractionLength(0...digits)).locale(locale)) }
        func measure(_ value: Double, _ unit: String, _ digits: Int = 0) -> String { "\(number(value, digits))\u{A0}\(unit)" }
        let amount = abs(amount)
        return switch unit {
        case .hours, .minutes, .seconds:
            Self.time(minutes: unit == .hours ? amount * 60 : unit == .minutes ? amount : amount / 60, clock: unit == .seconds ? amount : nil)
        case .milliseconds: measure(amount, "ms")
        case .beats: measure(amount, "bpm")
        case .breaths: measure(amount, "br/min", 1)
        case .kilograms: measure(mass.from(kg: amount), mass.rawValue, amount < 1_000 ? 1 : 0)
        case .kilocalories: measure(amount, "kcal")
        case .grams: measure(amount, "g")
        case .milliliters: measure(amount, "ml")
        case .milligrams: measure(amount, "mg")
        case .meters: miles ? measure(Units.miles(km: amount / 1_000), "mi", 1) : measure(amount / 1_000, "km", 1)
        case .secondsPerKilometer: "\(Units.clock(miles ? Units.pacePerMile(perKm: amount) : amount))/\(miles ? "mi" : "km")"
        case .percent: "\(number(amount, amount < 10 ? 1 : 0))%"
        case .strain: number(amount, 1)
        case .count, .reps: number(amount, amount < 10 ? 1 : 0)
        }
    }

    /// "7 h 12 min". A race time keeps its seconds.
    private static func time(minutes: Double, clock: Double?) -> String {
        if let clock { return Units.clock(clock) }
        let whole = Int(minutes.rounded())
        if whole < 60 { return "\(whole)\u{A0}min" }
        return whole % 60 == 0 ? "\(whole / 60)\u{A0}h" : "\(whole / 60)\u{A0}h \(whole % 60)\u{A0}min"
    }
}

/// One number that a tool found. An answer can only show these.
struct AskFact: Codable, Equatable, Identifiable, Sendable {
    enum Subject: Codable, Equatable, Sendable {
        case metric(AskMetric), exercise(UUID, name: String), workout(UUID, title: String?, type: String), goal(UUID, GoalPlan.Kind), target(StandingGoal.Kind)
    }
    enum Figure: String, Codable, Sendable {
        case total, mean, value, daysWithData
        /// Between two periods or the first and the last session. `direction` says which way.
        case change, changeInPercent
        case sessions, heaviest, reps, oneRepMax
        case target, now, week, weeks, done, needed
        case minutes, distance, sets
    }
    enum Direction: String, Codable, Sendable { case more, less, same }

    let id: String
    let subject: Subject
    let figure: Figure
    let value: AskValue
    /// The days it covers. Nil for something without days, such as a target.
    var days: DateInterval?
    var direction: Direction?
}

/// What the person sees. The words are the assistant's, and every number in them is a fact.
struct AskAnswer: Codable, Equatable, Identifiable, Sendable {
    enum Piece: Codable, Equatable, Sendable { case text(String), fact(AskFact), day(Date) }

    /// Why a part of the question has no answer, so that the page can offer the next step.
    enum Missing: Codable, Hashable, Sendable {
        case noEntries(AskMetric), healthNotShared, exerciseUnknown(String), noGoals
        /// Nothing in the text could be logged. The kind is the one the person picked.
        case nothingToLog(LogKind?)
        /// A part of the text came back broken and isn't among the entries.
        case partOfLog
        /// No session came back for what the person asked.
        case noRoutine
    }

    var id = UUID()
    let question: String
    /// Empty when the assistant's sentences couldn't be trusted. The facts still stand.
    let pieces: [Piece]
    /// The numbers behind the answer, in the order of the text. The rest of what was read isn't here.
    let facts: [AskFact]
    var missing: [Missing] = []
    /// Entries to check. Nothing is saved until the person says so.
    var entries: [AskEntry] = []
    /// Made on the phone from the facts, so they can't show a number that no tool returned.
    var pictures: [AskPicture] = []
    /// Common knowledge instead of the person's own numbers. The page says so.
    var isGeneral: Bool?
    /// Entries of this answer that were saved.
    var saved: Set<UUID>?
    /// A session to look over, change and start.
    var routine: RoutinePlan?
    /// The routine it was saved as.
    var template: UUID?
}

/// Something the person seems to want to log.
struct AskEntry: Codable, Equatable, Identifiable, Sendable {
    enum What: Codable, Equatable, Sendable {
        /// The numbers are the assistant's estimate.
        case food(name: String, kcal: Double, proteinG: Double, carbsG: Double, fatG: Double)
        case drink(IntakeEntry.Kind, amount: Double)
        case weight(kg: Double)
        /// Nil when the person only said that it was good or bad. The page asks for the hours.
        case night(hours: Double?)
        case tag(JournalTag)
        /// In the person's own words, with their numbers. What they left out is nil.
        case workout(AskWorkout)
    }
    var id = UUID()
    var what: What
    var day: Date
    /// Minutes after midnight, when the person named a time.
    var minute: Int?
    /// Breakfast, lunch, dinner or snack, when the person named one.
    var meal: String?
}

/// Topics where Atlas gives no advice and points to people who can help.
enum AskCare: String, CaseIterable, Sendable {
    case heart, fainting, eating, selfHarm = "self_harm", injury, medicine

    /// Clear words are enough. They are found on the phone, so nothing is sent. The assistant finds the rest.
    init?(in question: String) {
        let text = " " + question.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : " " }.joined().split(separator: " ").joined(separator: " ") + " "
        let found = Self.words.first { $0.words.contains { text.contains(" \($0) ") } }
        guard let found else { return nil }
        self = found.topic
    }

    private static let words: [(topic: AskCare, words: [String])] = [
        (.selfHarm, ["kill myself", "suicide", "suicidal", "end my life", "hurt myself", "harm myself", "self harm", "want to die"]),
        (.heart, ["chest pain", "chest pains", "pain in my chest", "chest hurts", "chest is tight", "chest tightness", "tight chest", "heart attack", "cant breathe", "can t breathe"]),
        (.fainting, ["fainted", "fainting", "faint", "passed out", "passing out", "blacked out", "black out", "blackout", "lost consciousness"]),
        (.eating, ["anorexia", "anorexic", "bulimia", "bulimic", "purge", "purging", "throw up after eating", "make myself throw up", "made myself throw up", "starve myself", "starving myself", "laxatives", "eating disorder"]),
    ]
}
