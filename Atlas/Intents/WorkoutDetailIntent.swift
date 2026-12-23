import OSLog
import AppIntents
import Supabase

struct ExerciseHistoryIntent: AppIntent {
    static let title: LocalizedStringResource = "Exercise History"
    static let description = IntentDescription("Shows the last sets logged for an exercise.")

    @Parameter(title: "Exercise", requestValueDialog: "Which exercise should I look up?")
    var exercise: ExerciseEntity

    /// Siri resolves natural dates here ("July 7", "yesterday"). Empty means most recent.
    @Parameter(title: "Date", description: "A specific day. Leave empty for your most recent session.")
    var date: Date?

    static var parameterSummary: some ParameterSummary {
        When(\.$date, .hasAnyValue) {
            Summary("Show my \(\.$exercise) on \(\.$date)")
        } otherwise: {
            Summary("Show my last \(\.$exercise)")
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let userId = UUID(uuidString: SupabaseService.shared.currentUserId) else {
            return .result(dialog: "Open Atlas to sign in first.")
        }

        let date = date.map { PastDate.day($0) }
        let result = try await EntityLookup.load {
            try await ExerciseIntentDataService.load(
                exercise: exercise, userId: userId,
                interval: date.flatMap { Calendar.current.dateInterval(of: .day, for: $0) }, chooseBest: false
            )
        }

        guard let result else {
            if let date {
                let dayText = date.formatted(date: .abbreviated, time: .omitted)
                return .result(dialog: "I couldn't find a \(exercise.name) set on \(dayText) in Atlas.")
            }
            return .result(dialog: "I couldn't find a logged \(exercise.name) set in Atlas.")
        }

        let setText = result.sets.map(ExerciseIntentFormatting.setText).joined(separator: ", ")
        let setCount = result.sets.count
        guard date != nil else {
            let relative = result.workoutDate.formatted(.relative(presentation: .named))
            return .result(dialog: "Your last \(result.exerciseName) was \(relative): \(setText).")
        }
        let dayText = result.workoutDate.formatted(date: .abbreviated, time: .omitted)
        return .result(
            dialog: "Your \(result.exerciseName) on \(dayText): \(setCount) set\(setCount == 1 ? "" : "s") — \(setText)."
        )
    }
}

enum TimeframeEnum: String, AppEnum {
    case allTime
    case thisWeek
    case thisMonth
    case lastMonth
    case specificMonth

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Timeframe")
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .allTime: "All Time",
        .thisWeek: "This Week",
        .thisMonth: "This Month",
        .lastMonth: "Last Month",
        .specificMonth: "A Specific Month"
    ]
}

extension TimeframeEnum {
    /// The window to query, or `nil` for unbounded (all time).
    func dateInterval(month: Date? = nil, now: Date = Date(), calendar: Calendar = .current) -> DateInterval? {
        switch self {
        case .allTime: return nil
        case .thisWeek: return calendar.mondayWeek(of: now)
        case .thisMonth: return calendar.dateInterval(of: .month, for: now)
        case .lastMonth:
            guard let previous = calendar.date(byAdding: .month, value: -1, to: now) else { return nil }
            return calendar.dateInterval(of: .month, for: previous)
        case .specificMonth:
            return month.flatMap { calendar.dateInterval(of: .month, for: PastDate.month($0, now: now, calendar: calendar)) }
        }
    }

    /// How the timeframe reads inside a spoken sentence.
    func spokenDescription(month: Date? = nil) -> String {
        switch self {
        case .allTime: return "all time"
        case .thisWeek: return "this week"
        case .thisMonth: return "this month"
        case .lastMonth: return "last month"
        case .specificMonth:
            return month.map { PastDate.month($0).formatted(.dateTime.month(.wide).year()) } ?? "in that month"
        }
    }
}

/// Siri can read "July" or "July 7" as the next one. A log is always in the past, so that means the last one.
enum PastDate {
    static func day(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> Date {
        date > now && !calendar.isDate(date, inSameDayAs: now) ? lastYear(date, now, calendar) : date
    }

    static func month(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> Date {
        date > now && !calendar.isDate(date, equalTo: now, toGranularity: .month) ? lastYear(date, now, calendar) : date
    }

    private static func lastYear(_ date: Date, _ now: Date, _ calendar: Calendar) -> Date {
        let earlier = calendar.date(byAdding: .year, value: -1, to: date) ?? date
        return earlier <= now ? earlier : date
    }
}

struct ExerciseBestIntent: AppIntent {
    static let title: LocalizedStringResource = "Best Exercise Set"
    static let description = IntentDescription("Finds your strongest logged set for an exercise and timeframe.")

    @Parameter(title: "Exercise", requestValueDialog: "Which exercise should I look up?")
    var exercise: ExerciseEntity

    @Parameter(title: "Timeframe", default: .allTime)
    var timeframe: TimeframeEnum

    @Parameter(title: "Month")
    var month: Date?

    static var parameterSummary: some ParameterSummary {
        Summary("Show my best \(\.$exercise) in \(\.$timeframe)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        var requestedMonth = month
        if timeframe == .specificMonth, requestedMonth == nil {
            requestedMonth = try await $month.requestValue("Which month?")
        }

        guard let userId = UUID(uuidString: SupabaseService.shared.currentUserId) else {
            return .result(dialog: "Open Atlas to sign in first.")
        }
        let interval = timeframe.dateInterval(month: requestedMonth)
        let found = try await EntityLookup.load {
            try await ExerciseIntentDataService.load(exercise: exercise, userId: userId, interval: interval, chooseBest: true)
        }
        guard let result = found else {
            return .result(dialog: "I couldn't find a weighted \(exercise.name) set in that timeframe.")
        }

        let best = ExerciseIntentFormatting.setText(result.sets[result.bestSetIndex])
        let session = result.sets.map(ExerciseIntentFormatting.compactSetText).joined(separator: ", then ")
        let timeframeText = timeframe.spokenDescription(month: requestedMonth)
        let dialog = "Your strongest \(result.exerciseName) \(timeframeText) was \(best) on \(result.workoutDate.formatted(date: .abbreviated, time: .omitted)) — that session went \(session)."
        return .result(dialog: IntentDialog(stringLiteral: dialog))
    }
}

struct ExerciseIntentResult {
    struct SetValue: Identifiable {
        let id: Int
        let weightLb: Double?
        let reps: Int?
    }

    let exerciseName: String
    let workoutTitle: String
    let workoutDate: Date
    let sets: [SetValue]
    let bestSetIndex: Int
}

@MainActor
enum ExerciseIntentDataService {
    /// Nil means nothing was logged. A failed read is an error, so Siri never says that a set doesn't exist when it couldn't look.
    static func load(
        exercise: ExerciseEntity,
        userId: UUID,
        interval: DateInterval?,
        chooseBest: Bool,
        in client: SupabaseClient = SupabaseService.shared.client
    ) async throws -> ExerciseIntentResult? {
        let history = SetHistory(account: userId, client: client)
        let pick = chooseBest
            ? try await history.heaviest(of: exercise.id, in: interval)
            : try await history.latest(of: exercise.id, in: interval)
        guard let pick, let date = Timestamp.date(pick.workouts.started_at) else { return nil }
        let session = try await history.session(pick.workout_id, of: exercise.id)
        return ExerciseIntentResult(
            exerciseName: exercise.name,
            workoutTitle: pick.workouts.title ?? WorkoutFeedService.defaultTitle(
                type: pick.workouts.workout_type,
                subtype: pick.workouts.workout_subtype
            ),
            workoutDate: date,
            sets: session.map { .init(id: $0.set_number, weightLb: $0.pounds, reps: $0.reps) },
            bestSetIndex: session.firstIndex { $0.id == pick.id } ?? 0
        )
    }
}

private enum ExerciseIntentFormatting {
    @MainActor
    static func setText(_ set: ExerciseIntentResult.SetValue) -> String {
        let weight = set.weightLb.map(UserPreferences.shared.displayWeight) ?? "bodyweight"
        return set.reps.map { "\(weight) × \($0)" } ?? weight
    }

    @MainActor
    static func compactSetText(_ set: ExerciseIntentResult.SetValue) -> String {
        let weight = set.weightLb.map(UserPreferences.shared.displayWeight) ?? "bodyweight"
        return set.reps.map { "\(weight)×\($0)" } ?? weight
    }
}
