import SwiftUI

@MainActor
enum AskWords {
    static func reading(_ subject: AskFact.Subject?) -> String {
        switch subject {
        case nil: "Reading your question"
        case .metric(let metric): "Reading your \(name(metric).lowercasedFirst)"
        case .exercise(_, let name): "Reading \(name)"
        case .workout: "Reading a workout"
        case .goal, .target: "Reading your goals"
        }
    }

    static func name(_ metric: AskMetric) -> String {
        switch metric {
        case .sleep: "Sleep"; case .hrv: "HRV"; case .restingPulse: "Resting pulse"; case .breathing: "Breathing"; case .weight: "Weight"; case .strain: "WHOOP strain"; case .strapRecovery: "WHOOP recovery"
        case .energy: "Energy eaten"; case .protein: "Protein"; case .water: "Water"; case .caffeine: "Caffeine"; case .workouts: "Workouts"
        case .trainingMinutes: "Training time"; case .load: "Training load"; case .sets: "Hard sets"; case .lifted: "Weight lifted"; case .distance: "Distance run"; case .climbs: "Climbs"
        }
    }

    static func name(_ fact: AskFact) -> String {
        let subject = switch fact.subject {
        case .metric(let metric): name(metric)
        case .exercise(_, let name): name
        case .workout(_, let title, let type): title ?? type.athleteTitle
        case .goal: "Your goal"
        case .target(let kind): target(kind)
        }
        let figure: String? = switch fact.figure {
        case .value: nil
        case .total: "in all"; case .mean: "on average"; case .daysWithData: "days with data"
        case .change: "change"; case .changeInPercent: "change in percent"
        case .sessions: "sessions"; case .heaviest: "heaviest set"; case .reps: "reps"; case .oneRepMax: "estimated maximum"
        case .target: "target"; case .now: "now"; case .week: "week"; case .weeks: "weeks"; case .done: "done"; case .needed: "needed"
        case .minutes: "time"; case .distance: "distance"; case .sets: "sets"
        }
        return figure.map { "\(subject), \($0)" } ?? subject
    }

    static func target(_ kind: StandingGoal.Kind) -> String {
        switch kind {
        case .sessions(let type): "\(type.displayName) this week"
        case .distance(let length): "Running this \(length)"
        case .runTime: "Running time this week"
        case .pace: "Running pace"
        case .lift: "Weight on the bar"
        }
    }

    /// "Monday, December 7", or "Dec 1 to Dec 7".
    static func days(_ days: DateInterval) -> String {
        func short(_ date: Date) -> String { date.formatted(.dateTime.month(.abbreviated).day()) }
        return Calendar.current.isDate(days.start, inSameDayAs: days.end) ? Words.day(days.start) : "\(short(days.start)) to \(short(days.end))"
    }

    static func failure(_ failure: AskStore.Failure) -> String {
        switch failure {
        case .offline: "You’re offline. Send it again when you’re back."
        case .busy: "Too many messages at once. Wait a moment and try again."
        case .dailyLimit: "That was the last message for today. It works again tomorrow."
        case .signedOut: "Sign in again to use the chat."
        case .unavailable: "The answer didn’t arrive. Try again in a moment."
        case .declined: "I can’t answer this one. Try asking about your own numbers."
        }
    }

    static func missing(_ missing: AskAnswer.Missing) -> String {
        switch missing {
        case .noEntries(let metric): "No entries for \(name(metric).lowercasedFirst) in that time."
        case .healthNotShared: "I may not read your sleep and body data, so they’re missing here."
        case .exerciseUnknown(let name): "“\(name)” isn’t in your log."
        case .noGoals: "You have no goal yet."
        case .nothingToLog(let kind):
            switch kind {
            case .food: "I found no food in this. Name what you ate and how much."
            case .workout: "I found no workout in this. Name the exercise or the sport, and what you did."
            case .drink: "I found no drink in this. Name it with its amount, such as water 500 ml."
            case .sleep: "I found no hours of sleep in this. Write them as 7 h 30."
            case .weight: "I found no weight in this. Write the number with its unit."
            case .journal: "None of the journal’s tags fit this."
            case nil: "I found nothing to log in this."
            }
        case .partOfLog: "I couldn’t read one part of this. Check what is missing."
        case .noRoutine: "No session came back for this. Name the muscles or exercises you want, and the time you have."
        }
    }

    static func title(_ entry: AskEntry) -> String {
        switch entry.what {
        case .food(let name, _, _, _, _): name.capitalizedFirst
        case .drink(let kind, _): kind.rawValue.capitalizedFirst
        case .weight: "Weight"
        case .night: "Sleep"
        case .tag(let tag): tag.rawValue.athleteTitle
        case .workout(let workout): workout.title.capitalizedFirst
        }
    }

    static func value(_ entry: AskEntry, _ stores: AthleteStores) -> String? {
        switch entry.what {
        case .food(_, let kcal, _, _, _): "\(Words.whole(kcal)) kcal"
        case .drink(let kind, let amount): "\(Words.whole(amount)) \(kind.quantityUnit)"
        case .weight(let kg): GoalWords.mass(kg, stores)
        case .night(let hours): hours.map(Words.hours)
        case .tag: nil
        case .workout(let workout): workout.seconds.map { Words.minutes(max(Int((Double($0) / 60).rounded()), 1)) }
        }
    }

    /// When it was, and for food what is in it.
    static func detail(_ entry: AskEntry) -> String {
        var parts: [String] = []
        if case .food(_, _, let protein, let carbs, let fat) = entry.what { parts.append("\(Words.whole(protein))\u{a0}g protein, \(Words.whole(carbs))\u{a0}g carbs, \(Words.whole(fat))\u{a0}g fat") }
        if case .workout(let workout) = entry.what, let meters = workout.meters { parts.append(GoalWords.length(meters)) }
        let day = Words.day(entry.day), time = entry.minute.map { " at \(Words.clock($0))" } ?? ""
        parts.append((entry.meal.map { "\($0.capitalizedFirst), \(day.lowercasedDay)" } ?? day) + time)
        return parts.joined(separator: "\n")
    }

    /// "3 × 8 at 60 kg". Sets that are equal stand together.
    static func sets(_ lift: AskWorkout.Lift, _ stores: AthleteStores) -> String {
        var groups: [(set: AskWorkout.LiftSet, count: Int)] = []
        for set in lift.sets {
            if let last = groups.last, last.set.reps == set.reps, last.set.kg == set.kg, last.set.rir == set.rir, last.set.seconds == set.seconds { groups[groups.count - 1].count += 1 } else { groups.append((set, 1)) }
        }
        return groups.map { group in
            let set = group.set
            let work = set.reps.map { "\(group.count) × \($0)" } ?? set.seconds.map { "\(group.count) × \($0) s" } ?? (group.count == 1 ? "1 set" : "\(group.count) sets")
            return work + (set.kg.map { " at \(GoalWords.load($0, stores))" } ?? " with body weight") + (set.rir.map { ", \(Words.tenth($0)) in reserve" } ?? "")
        }.joined(separator: ", ")
    }

    static func climb(_ climb: AskWorkout.Climb) -> String {
        let outcome = switch climb.outcome { case .attempt: "tried"; case .send: "sent"; case .flash: "flashed"; case .onsight: "onsighted" }
        return "\(climb.count) × \(climb.grade), \(outcome)"
    }

    static func gap(_ gap: AskWorkout.Gap) -> String {
        switch gap {
        case .duration: "How long did it take?"
        case .reps: "How many reps were in each set?"
        case .empty: "Which exercises did you do?"
        case .tooFast: "Nobody is that fast. Check the minutes and the distance."
        }
    }
}

extension LogKind {
    var title: String { switch self { case .food: "Food"; case .workout: "Workout"; case .drink: "Drink"; case .sleep: "Sleep"; case .weight: "Weight"; case .journal: "Journal" } }
    var symbol: String { switch self { case .food: "fork.knife"; case .workout: "dumbbell"; case .drink: "drop"; case .sleep: "moon"; case .weight: "scalemass"; case .journal: "book.closed" } }
    var role: DotRole { switch self { case .food: .energy; case .workout: .training; case .drink: .protein; case .sleep: .sleep; case .weight: .goalStep; case .journal: .sleep } }

    /// What the field shows until someone types.
    func hint(_ unit: MassUnit) -> String {
        switch self {
        case .food: "2 eggs, toast and a coffee"
        case .workout: "Squat 5x5 at \(unit == .kg ? "100 kg" : "225 lb"), 50 min"
        case .drink: "Water 500 ml"
        case .sleep: "7 h 30"
        case .weight: unit == .kg ? "72.5 kg" : "160 lb"
        case .journal: "Sauna and sore legs"
        }
    }
}

extension AskMetric {
    var role: DotRole {
        switch self {
        case .sleep: .sleep
        case .hrv, .strapRecovery: .hrv
        case .restingPulse: .pulse
        case .breathing: .breathing
        case .energy, .caffeine: .energy
        case .protein, .water: .protein
        case .weight: .goalStep
        case .strain, .workouts, .trainingMinutes, .load, .sets, .lifted, .distance, .climbs: .training
        }
    }
    var symbol: String {
        switch self {
        case .sleep: "moon"
        case .hrv, .strapRecovery: "waveform.path.ecg"
        case .restingPulse: "heart"
        case .breathing: "lungs"
        case .energy, .protein: "fork.knife"
        case .water, .caffeine: "drop"
        case .weight: "scalemass"
        case .distance: "figure.run"
        case .strain, .workouts, .trainingMinutes, .load, .sets, .lifted, .climbs: "dumbbell"
        }
    }

    /// Readings that go up and down around a level. The others start at the ground.
    var isLevel: Bool { [.hrv, .restingPulse, .breathing, .weight].contains(self) }
}

extension String {
    /// "HRV" stays as it is.
    var lowercasedFirst: String { dropFirst().first?.isUppercase == true ? self : prefix(1).lowercased() + dropFirst() }
    /// "Today" and "Yesterday" inside a sentence. The names of days keep their capitals.
    var lowercasedDay: String { ["Today", "Yesterday"].contains(self) ? lowercased() : self }
}
