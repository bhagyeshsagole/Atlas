import SwiftUI
import ActivityKit
import AppIntents
import Foundation

struct WorkoutActivityAttributes: ActivityAttributes {

    // MARK: - Static (set at creation, never changes)

    var workoutName: String
    var startTime: Date

    // MARK: - Dynamic (updated as workout progresses)

    public struct ContentState: Codable, Hashable {
        var activityKind: String = "workout"
        var currentExercise: String
        var totalSets: Int
        var totalReps: Int
        var setsCompleted: Int
        var totalSetsPlanned: Int
        var currentExerciseSets: [SetRow]
        var exerciseLog: [ExerciseLogEntry]
        var climbSends: Int = 0
        var climbAttempts: Int = 0
        var climbTop: String? = nil
        var climbCurrentGrade: String? = nil
        var climbCurrentColor: String? = nil
        var recentClimbs: [ClimbRow] = []
        /// The rest or hang that runs now. Nil between them, and in activities from earlier versions.
        var timer: SessionTimer? = nil
        /// The name of the person's `ColorSet`. Nil in activities from earlier versions, like the unit.
        var colors: String? = nil
        var usesKilograms: Bool? = nil

        struct SetRow: Codable, Hashable {
            var setNumber: Int
            var weightLb: Double?
            var reps: Int?
            var isDone: Bool
        }

        struct ExerciseLogEntry: Codable, Hashable {
            var exerciseName: String
            var sets: Int
            var reps: Int
            var avgWeightLb: Double?
        }

        struct ClimbRow: Codable, Hashable, Identifiable {
            var id: UUID
            var grade: String
            var color: String?
            var attempts: Int
            var result: String
            var resultLabel: String
        }
    }
}

/// One rest or hang. It holds dates, so the Lock Screen counts on its own while the app is suspended.
struct SessionTimer: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable { case prepare, work, rest }
    var kind: Kind
    var startedAt: Date
    var endsAt: Date
    /// From 1. Nil for a rest between sets.
    var set: Int?
    var sets: Int?
    /// Seconds left while the timer is paused.
    var paused: Int?

    /// For `Text(timerInterval:)`.
    var interval: ClosedRange<Date> { startedAt...max(startedAt, endsAt) }
}

/// The buttons beside a rest on the Lock Screen and in the Dynamic Island. The system runs this in the app.
struct ChangeRestIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Adjust rest timer"
    static let isDiscoverable = false

    /// Seconds to add, or a negative number to remove. Nil ends the rest.
    @Parameter(title: "Seconds to add or subtract")
    var seconds: Int?

    init() {}
    init(seconds: Int?) { self.seconds = seconds }

    /// The app sets this at launch. It stays nil in the widget extension.
    @MainActor static var change: ((Int?) -> Void)?

    func perform() async throws -> some IntentResult {
        let seconds = seconds
        await MainActor.run { Self.change?(seconds) }
        return .result()
    }
}

enum AtlasControlDestination: String, AppEnum {
    case water, hangboard
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Atlas tool"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [.water: "Log water", .hangboard: "Hang timer"]
    var url: URL? { URL(string: self == .water ? "atlas://go/log/water" : "atlas://go/hangboard") }
}

struct OpenAtlasTool: OpenIntent {
    static let title: LocalizedStringResource = "Open Atlas tool"
    @Parameter(title: "Tool") var target: AtlasControlDestination
    @MainActor static var open: ((URL) -> Void)?
    init() {}
    init(_ destination: AtlasControlDestination) { target = destination }
    @MainActor func perform() async throws -> some IntentResult {
        if let url = target.url { Self.open?(url) }
        return .result()
    }
}
