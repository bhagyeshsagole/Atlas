import Foundation

/// Numbers as Atlas writes them everywhere.
enum Words {
    /// 7 h 05, or 45 min.
    static func hours(_ hours: Double) -> String { minutes(Int((hours * 60).rounded())) }

    /// Inside a name: "8 hours", and 7 h 30 for anything between.
    static func spokenHours(_ hours: Double) -> String { abs(hours - hours.rounded()) < 0.01 ? "\(Int(hours.rounded())) hours" : Self.hours(hours) }

    static func minutes(_ minutes: Int) -> String {
        guard minutes >= 60 else { return "\(minutes) min" }
        let rest = minutes % 60
        return "\(minutes / 60) h " + (rest < 10 ? "0\(rest)" : "\(rest)")
    }

    static func whole(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0))) }
    static func tenth(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...1))) }
    static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    /// Minutes after midnight as a clock time. Half past midnight can be 1,470.
    static func clock(_ minutes: Int) -> String {
        let start = Calendar.current.startOfDay(for: .now)
        return time(Calendar.current.date(bySettingHour: minutes / 60 % 24, minute: minutes % 60, second: 0, of: start) ?? start)
    }

    static func day(_ date: Date) -> String {
        Calendar.current.isDateInToday(date) ? "Today" : Calendar.current.isDateInYesterday(date) ? "Yesterday" : date.formatted(.dateTime.weekday(.wide).month(.wide).day())
    }
}

extension DayShape.Corner {
    /// The large number of the panel.
    var figure: String {
        guard let amount else { return "Not logged yet" }
        return switch kind {
        case .sleep: Words.hours(amount)
        case .energy, .protein: Words.whole(amount)
        case .training: target == 0 ? "Rest day" : isDone ? "Done" : isInHand ? "Planned" : "Open"
        case .goalStep: target == 0 ? "Free today" : isDone ? "Done" : "Open"
        }
    }

    var note: String? {
        switch kind {
        case .sleep: target.map { "of \(Words.hours($0))" }
        case .energy: target.map { "of \(Words.whole($0)) kcal" } ?? (amount == nil ? nil : "kcal, no target yet")
        case .protein: target.map { "of \(Words.whole($0)) g" } ?? (amount == nil ? nil : "g, no target yet")
        case .training, .goalStep: nil
        }
    }

    /// One line for VoiceOver.
    var spoken: String {
        let name = DayPart(kind).title
        guard value != nil else { return "\(name), not logged yet" }
        return switch kind {
        case .sleep: "\(name), \(figure)" + (target.map { " of \(Words.hours($0))" } ?? "")
        case .energy: "\(name), \(figure)" + (target.map { " of \(Words.whole($0)) kilocalories" } ?? " kilocalories") + (isOver ? ", above the target" : "")
        case .protein: "\(name), \(figure)" + (target.map { " of \(Words.whole($0)) grams" } ?? " grams")
        case .training, .goalStep: "\(name), \(figure.lowercased())"
        }
    }
}

extension BodyResponse.Sign {
    /// What the reading is, for someone who sees it for the first time.
    var meaning: String {
        switch self {
        case .hrv: "HRV is how much the time between your heartbeats varies. It often drops after hard training, short sleep, alcohol or when you get sick."
        case .restingPulse: "Your resting pulse is how often your heart beats in a minute while you rest. It often rises when you are tired or getting sick."
        case .sleepingPulse: "Your sleeping pulse is how often your heart beats in a minute while you sleep. It often rises when you are tired or getting sick."
        case .breathing: "Breathing is how many breaths you take in a minute while you sleep. It usually changes little from night to night."
        }
    }
    var title: String { switch self { case .hrv: "HRV"; case .restingPulse: "Resting pulse"; case .sleepingPulse: "Sleeping pulse"; case .breathing: "Breathing" } }
    var unit: String { switch self { case .hrv: "ms"; case .restingPulse, .sleepingPulse: "bpm"; case .breathing: "breaths a minute" } }
}

extension BodyResponse.Part {
    /// One word against the person's own normal.
    var word: String {
        switch (reading, sign) {
        case (.normal, _): "Normal"
        case (.strong, _): "Strong"
        case (.low, .hrv): "Low"
        case (.low, .restingPulse), (.low, .sleepingPulse): "Raised"
        case (.low, .breathing): "Fast"
        }
    }
    var number: String { sign == .breathing ? Words.tenth(value) : Words.whole(value) }
    var usualNumber: String { sign == .breathing ? Words.tenth(usual) : Words.whole(usual) }
    var spoken: String { "\(sign.title), \(number) \(sign.unit), \(word.lowercased()). Your usual is \(usualNumber)." }
}

extension DayShape.Corner {
    /// One or two words under its name.
    var short: String {
        guard value != nil else { return "Open" }
        return switch kind {
        case .sleep: figure
        case .energy: isDone ? "Done" : isOver ? "Over" : target == nil ? "\(figure) kcal" : "\(Words.whole(left ?? 0)) left"
        case .protein: isDone ? "Done" : target == nil ? "\(figure) g" : "\(Words.whole(left ?? 0)) g left"
        case .training: target == 0 && !isDone ? "Rest day" : figure
        case .goalStep: target == 0 ? "Free" : figure
        }
    }
}

extension BodyResponse {
    /// What the middle of the pentagon says, in one sentence. A reading that is off comes first and has its numbers.
    var words: String {
        func named(_ parts: [Part], start: Bool) -> String {
            let list = parts.map { $0.sign == .hrv ? "HRV" : $0.sign.title.lowercased() }.formatted(.list(type: .and))
            return start ? list.capitalizedFirst : list
        }
        let off = parts.filter { $0.reading != .normal }, normal = parts.filter { $0.reading == .normal }
        let first = off.map { part in
            let isHigher = part.value > part.usual
            return "\(named([part], start: true)) is \(isHigher ? "higher" : "lower") than usual, \(part.number) instead of \(part.usualNumber)."
        }
        return (first + (normal.isEmpty ? [] : ["\(named(normal, start: true)) \(normal.count == 1 ? "is" : "are") at your normal."])).joined(separator: " ")
    }
}

extension DayShape {
    /// The sentence under the pentagon.
    func words(isPast: Bool = false, taps: Bool = true) -> String {
        switch sentence {
        case .sick: isPast ? "You were sick on this day." : "You’re marked as sick. Rest comes first today."
        case .bodyLow(let sign):
            switch sign {
            case .hrv: isPast ? "Your HRV was lower than usual." : "Your HRV is lower than usual. Go easier today."
            case .restingPulse, .sleepingPulse: isPast ? "Your pulse was higher than usual." : "Your pulse is higher than usual. Go easier today."
            case .breathing: isPast ? "You breathed faster than usual." : "You breathed faster than usual last night. Go easier today."
            }
        case .shortNight(let hours): isPast ? "A short night of \(Words.hours(hours))." : "A short night of \(Words.hours(hours)). Take it easier today."
        case .easyDay(.sleep): isPast ? "An easy day after short nights." : "Your last nights were short. Keep today easy."
        case .easyDay(.load): isPast ? "An easy day after a lot of training." : "You trained more than usual. Keep today easy."
        case .complete: isPast ? "Everything this day needed was done." : "Everything today needed is done."
        case .canClose(let kind), .behind(let kind): open(kind, isPast: isPast)
        case .onTrack(let open): isPast ? (open == 0 ? "Nothing was left open." : open == 1 ? "One part stayed open." : "\(open) parts stayed open.")
            : open == 0 ? "Nothing is open right now." : "Still open today: \(openParts)."
        case .learning(let days): isPast ? "Atlas was still learning your normal." : days == 1 ? "One more day and Atlas knows your normal." : "In \(days) days Atlas knows your normal."
        case .nothingYet: isPast ? "Nothing was logged." : taps ? "Nothing logged yet. Tap a part of the pentagon to add something." : "Nothing logged yet."
        }
    }

    /// "protein and training", in the order of the pentagon.
    var openParts: String { corners.filter { $0.isInHand && !$0.isDone && !$0.isOver }.map { DayPart($0.kind).title.lowercasedFirst }.formatted(.list(type: .and)) }

    private func open(_ kind: Kind, isPast: Bool) -> String {
        let left = self[kind]?.left ?? 0
        return switch kind {
        case .energy: isPast ? "\(Words.whole(left)) kcal under the target." : "\(Words.whole(left)) kcal to go."
        case .protein: isPast ? "\(Words.whole(left)) g of protein under the target." : "\(Words.whole(left)) g of protein to go."
        case .training: isPast ? "The planned session didn’t happen." : "Today’s session is still open."
        case .goalStep: isPast ? "The goal step stayed open." : "Your goal step is still open."
        case .sleep: isPast ? "The night was shorter than your goal." : "Sleep is shorter than your goal."
        }
    }
}

extension PartAction {
    /// What the button says.
    var title: String {
        switch kind {
        case .resume: "Resume"
        case .start(let sport): "Start \(sport.startWord)"
        case .logWorkout: "Log a past workout"
        case .emptySession: "Empty session"
        case .planSession: "Plan with Atlas"
        case .templates: "Your routines"
        case .hangTimer: "Hang timer"
        case .logMeal: "Log a meal"
        case .mealPhoto: "Photo"
        case .describeMeal: "Describe it"
        case .meals: "Meals"
        case .setFoodTarget: "Set a food target"
        case .intake(let kind): kind.rawValue.capitalized
        case .logNight: "Type in the night"
        case .chooseSleepDevice: "Sleep source"
        case .bedtime: "Bedtime"
        case .tickOffStep: "Mark as done"
        case .startGoal: "Start a goal"
        case .checklist: "Race checklist"
        case .feeling: "How do you feel?"
        case .journal: "Journal"
        case .logWeight: "Weight"
        case .sickOrInjured: "Sick or injured"
        case .measurements: "All readings"
        case .typeOrDictate: "Type or dictate"
        }
    }

    var symbol: String {
        switch kind {
        case .resume: "play"
        // The large button starts what is planned. The small ones say which sport.
        case .start(let sport): isMain ? "play" : sport.symbol
        case .logWorkout: "checkmark.circle"
        case .emptySession: "plus.square"
        case .planSession: "text.bubble"
        case .templates: "folder"
        case .hangTimer: "timer"
        case .logMeal: "plus"
        case .mealPhoto: "camera"
        case .describeMeal: "text.bubble"
        case .meals: "fork.knife"
        case .setFoodTarget: "target"
        case .intake(.water): "drop"
        case .intake(.caffeine): "cup.and.saucer"
        case .intake(.electrolytes): "waterbottle"
        case .intake: "pills"
        case .logNight: "plus"
        case .chooseSleepDevice: "applewatch"
        case .bedtime: "bed.double"
        case .tickOffStep: "checkmark"
        case .startGoal: "flag"
        case .checklist: "checklist"
        case .feeling: "plus"
        case .journal: "book.closed"
        case .logWeight: "scalemass"
        case .sickOrInjured: "bandage"
        case .measurements: "waveform.path.ecg"
        case .typeOrDictate: "keyboard"
        }
    }
}

extension Discipline {
    /// After "Start".
    var startWord: String {
        switch self {
        case .lifting: "lifting"
        case .running: "a run"
        case .cycling: "a ride"
        case .swimming: "a swim"
        case .bouldering, .ropeClimbing: "climbing"
        case .triathlon: "a triathlon"
        }
    }

    var symbol: String {
        switch self {
        case .lifting: "dumbbell"
        case .running: "figure.run"
        case .cycling: "figure.outdoor.cycle"
        case .swimming: "figure.pool.swim"
        case .bouldering, .ropeClimbing: "figure.climbing"
        case .triathlon: "figure.mixed.cardio"
        }
    }
}
