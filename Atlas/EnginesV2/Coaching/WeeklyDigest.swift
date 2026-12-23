import Foundation

/// One week in numbers, for the athlete and for a coach who was given access. Atlas builds it without the assistant.
struct WeeklyDigest: Codable, Equatable, Sendable {
    struct Training: Codable, Equatable, Sendable {
        var sessions: Int
        var days: Int
        var minutes: Double
        var byType: [String: Int]
        var volumeKg: Double?
        enum CodingKeys: String, CodingKey { case sessions, days, minutes, byType = "by_type", volumeKg = "volume_kg" }
    }
    struct Climbing: Codable, Equatable, Sendable { var climbs: Int, sends: Int, tries: Int }
    struct Nutrition: Codable, Equatable, Sendable {
        /// The averages cover these days only.
        var daysLogged: Int
        var calories: Double?
        var proteinG: Double?
        enum CodingKeys: String, CodingKey { case daysLogged = "days_logged", calories, proteinG = "protein_g" }
    }
    struct Sleep: Codable, Equatable, Sendable { var nights: Int, hours: Double? }

    var athlete: UUID
    /// Monday, as 2026-12-21.
    var weekStart: String
    /// Nil for a part the viewer wasn't given.
    var training: Training?
    var climbing: Climbing?
    var nutrition: Nutrition?
    var sleep: Sleep?
    /// Days by readiness color.
    var recovery: [String: Int]?
    enum CodingKeys: String, CodingKey { case athlete, weekStart = "week_start", training, climbing, nutrition, sleep, recovery }

    enum Note: Equatable, Sendable {
        case moreMinutes(Double), fewerMinutes(Double)
        case shortSleep(Double)
        case fewLoggedDays(Int)
        case noTraining
        case steady
    }

    /// The things worth reading first, compared with the week before. At most three.
    func notes(comparedTo last: WeeklyDigest?) -> [Note] {
        var notes: [Note] = []
        if let training {
            if training.sessions == 0 {
                notes.append(.noTraining)
            } else if let before = last?.training?.minutes, before > 0 {
                let change = training.minutes / before - 1
                if change >= 0.3 { notes.append(.moreMinutes(change)) } else if change <= -0.3 { notes.append(.fewerMinutes(-change)) }
            }
        }
        if let sleep, sleep.nights >= 4, let hours = sleep.hours, hours < 6.5 { notes.append(.shortSleep(hours)) }
        if let nutrition, nutrition.daysLogged < 4 { notes.append(.fewLoggedDays(nutrition.daysLogged)) }
        return notes.isEmpty ? [.steady] : Array(notes.prefix(3))
    }

    /// The week that contains the date, starting on Monday everywhere. The server checks for the same day.
    static func week(of date: Date, calendar: Calendar = .current) -> DateInterval {
        var monday = Calendar(identifier: .iso8601)
        monday.timeZone = calendar.timeZone
        return monday.dateInterval(of: .weekOfYear, for: date) ?? DateInterval(start: calendar.startOfDay(for: date), duration: 7 * 86_400)
    }
}
