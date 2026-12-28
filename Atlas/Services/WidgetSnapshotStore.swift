import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

struct WidgetSnapshot: Codable {
    var generatedAt: Date
    var weeklyStreak: Int
    var lastWorkout: LastWorkoutInfo?
    var last7Days: [DaySummary]
    var monthDays: [DaySummary]
    var templates: [TemplateInfo]
    var templateGroups: [WidgetTemplateGroupInfo]?
    var nutritionToday: NutritionDay?
    var nutrition7d: [NutritionDay]
    var nutrition30d: [NutritionDay]
    var profile: ProfileInfo?
    var health: HealthToday?
    var weeklyHealth: HealthWeekly?
    var recentWorkouts: [WidgetWorkoutInfo]?
    var socialActivities: [SocialActivityInfo]?
    var lastMeal: WidgetMealInfo?
    var mediaItems: [WidgetMediaInfo]?
    /// The owner. Missing in files from earlier versions.
    var accountID: UUID?
    /// Recovery, races and the next actions. Nil until the app has loaded them once.
    var athlete: AthleteGlance?
}

/// What a widget can say about an athlete's day. Everything that isn't known is nil and never zero.
struct AthleteGlance: Codable, Equatable, Sendable {
    struct Recovery: Codable, Equatable, Sendable {
        /// Nil while the athlete is marked sick.
        var score: Int?
        var band: String
        var confidence: String
    }

    struct Race: Codable, Equatable, Sendable {
        var id: UUID
        var name: String
        var day: Date
        var priority: String
    }

    struct Muscle: Codable, Equatable, Sendable {
        var name: String
        var sets: Double
        /// From 0 to 100, estimated.
        var rested: Int
    }

    /// Today's pentagon. The names are the ones of `DayShape.Kind` and `BodyResponse.Sign`.
    struct Day: Codable, Equatable, Sendable {
        struct Corner: Codable, Equatable, Sendable {
            var name: String
            /// The share of its dots to light, from 0 to 1. Nil when nobody logged it.
            var share: Double?
            var isDone: Bool
            var isOver: Bool
        }
        struct Sign: Codable, Equatable, Sendable {
            var name: String
            /// From 0 to 1. The person's own normal is 0.5.
            var share: Double
        }
        /// Three to five, clockwise from the tip.
        var corners: [Corner]
        /// How the body answered, for the middle. Empty while nothing is known or the person is sick.
        var signs: [Sign]
        var isComplete: Bool
    }

    var asOf: Date
    /// Nil until the day was read, and in data of an earlier version.
    var day: Day?
    var recovery: Recovery?
    /// Days of sleep and heart data to go before there is a score.
    var recoveryDaysToGo: Int?
    var sleepDebtHours: Double?
    var bedtime: Date?
    /// This week's training against a usual week: lighter, usual, higher or muchHigher.
    var load: String?
    var race: Race?
    var waterMl: Double?
    var caffeineMg: Double?
    var hardestClimb: String?
    /// "indoor" or "outdoor" for the grade above. Nil when it wasn't logged.
    var climbPlace: String?
    var streakWeeks: Int?
    /// The muscles with the most sets this week first.
    var muscles: [Muscle] = []
    /// Links to the actions that fit this moment, the most useful first.
    var actions: [URL] = []
    /// The name of the person's `ColorSet`.
    var colors: String?
    /// The name of the `Backdrop` they picked. Nil while they haven't, and in data of an earlier version.
    var background: String?

    /// A day later the numbers describe yesterday.
    func isCurrent(at now: Date, calendar: Calendar = .current) -> Bool { calendar.isDate(asOf, inSameDayAs: now) }
}

struct DaySummary: Codable, Identifiable {
    var date: Date
    var workoutTypes: [String]
    var lastWorkoutType: String?
    var nutritionStatus: String?

    var id: Date { date }
}

struct LastWorkoutInfo: Codable {
    var id: UUID?
    var title: String
    var workoutType: String
    var endedAt: Date
    var durationMin: Int?
    var exercises: [ExerciseSummary]
}

struct WidgetWorkoutInfo: Codable, Identifiable {
    var id: UUID
    var title: String
    var workoutType: String
    var startedAt: Date
    var durationMin: Int?
}

struct SocialActivityInfo: Codable, Identifiable {
    var id: String
    var kind: String
    var friendId: UUID
    var itemId: UUID?
    var friendName: String
    var title: String
    var detail: String
    var occurredAt: Date
}

struct WidgetMealInfo: Codable, Identifiable {
    var id: UUID
    var mealType: String
    var title: String
    var loggedAt: Date
    var calories: Int?
    var proteinG: Double?
}

struct WidgetMediaInfo: Codable, Identifiable {
    var id: UUID
    var title: String
    var urlString: String
    var platform: String
}

struct ExerciseSummary: Codable, Identifiable {
    var name: String
    var sets: Int
    var topWeightLb: Double?
    var topReps: Int?

    var id: String { name }
}

struct TemplateInfo: Codable, Identifiable {
    var id: UUID
    var name: String
    var workoutType: String
    var exerciseCount: Int
}

struct WidgetTemplateGroupInfo: Codable, Identifiable {
    var id: UUID
    var name: String
    var templates: [TemplateInfo]
}

struct NutritionDay: Codable, Identifiable {
    var date: Date
    var calories: Int
    var proteinG: Double
    var carbsG: Double
    var fatG: Double
    var fiberG: Double
    var calorieGoal: Int
    var proteinGoalG: Int
    var fiberGoalG: Int?
    var status: String
    var calorieFloor: Int?

    var id: Date { date }
}

struct ProfileInfo: Codable {
    var displayName: String
    var initials: String
}

struct HealthToday: Codable {
    var date: Date
    var sleepHours: Double?
    var hrvMs: Double?
    var rhrBpm: Double?
}

struct HealthWeekly: Codable {
    var averageSleepHours: Double?
    var averageHRVMs: Double?
    var averageRHRBpm: Double?
    var averageCalories: Int?
    var averageProteinG: Double?
    var workoutCount: Int
    var activeMinutes: Int
}

enum WidgetSnapshotStore {
    static let appGroupIdentifier = "group.com.bhagyesh.Atlas"
    private static let fileName = "widget-snapshot.json"

    static func load() -> WidgetSnapshot? {
        guard let url = snapshotURL(),
              let data = try? Data(contentsOf: url) else {
            return nil
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(WidgetSnapshot.self, from: data)
    }

    /// Nil for another account's file, and for one from an earlier version, until the next refresh.
    static func load(for account: UUID) -> WidgetSnapshot? {
        load().flatMap { $0.accountID == account ? $0 : nil }
    }

    static func save(_ snapshot: WidgetSnapshot) throws {
        guard let url = snapshotURL() else {
            throw StoreError.appGroupContainerUnavailable
        }

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(snapshot)
        try data.write(to: url, options: .atomic)
    }

    /// Widgets show their signed-out state once this file is gone.
    static func clear() {
        guard let url = snapshotURL() else { return }
        try? FileManager.default.removeItem(at: url)
        reloadWidgets()
    }

    static func reloadWidgets() {
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    private static func snapshotURL() -> URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)?
            .appendingPathComponent(fileName, isDirectory: false)
    }

    enum StoreError: LocalizedError {
        case appGroupContainerUnavailable

        var errorDescription: String? {
            "The Atlas App Group container is unavailable."
        }
    }
}
