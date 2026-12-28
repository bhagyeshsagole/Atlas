import Foundation

/// A finished workout that someone described in a sentence. Atlas asks for what is missing and never fills it in.
struct AskWorkout: Codable, Equatable, Sendable {
    struct Lift: Codable, Equatable, Identifiable, Sendable {
        var id = UUID()
        var name: String
        /// Only for an exercise that Atlas doesn't know yet.
        var muscle: String?
        /// Nil until the name belongs to an exercise.
        var exercise: UUID?
        var sets: [LiftSet]
    }

    struct LiftSet: Codable, Equatable, Identifiable, Sendable {
        var id = UUID()
        var reps: Int?
        /// Nil for body weight.
        var kg: Double?
        var rir: Double?
        /// How long a hold took.
        var seconds: Int?
        var isComplete: Bool { (reps ?? 0) > 0 || (seconds ?? 0) > 0 }
    }

    struct Climb: Codable, Equatable, Identifiable, Sendable {
        var id = UUID()
        var scale: GradeScale
        var grade: String
        var count = 1
        var outcome = ClimbOutcome.send
    }

    enum Gap: Equatable, Sendable { case duration, reps, empty, tooFast }

    var discipline: Discipline
    var title: String
    /// Nil when the person didn't say how long it took.
    var seconds: Int?
    var meters: Double?
    var lifts: [Lift] = []
    var climbs: [Climb] = []

    var setCount: Int { lifts.map(\.sets.count).reduce(0, +) }

    /// What has to be answered before it can be saved.
    var gap: Gap? {
        if discipline == .lifting, setCount == 0, seconds == nil { return .empty }
        if lifts.contains(where: { $0.sets.contains { !$0.isComplete } }) { return .reps }
        guard let seconds, seconds > 0 else { return .duration }
        if let meters, discipline.isTooFast(meters, in: seconds) { return .tooFast }
        return nil
    }
}
