import Foundation

enum SetKind: String, Codable, CaseIterable, Sendable {
    case normal, warmup, drop, failure, myoRep, cluster, timed
    var isWorking: Bool { self != .warmup }
    /// Drop sets and clusters start tired or rest inside the set, so they can't be compared with a straight set.
    var countsForStrength: Bool { self == .normal || self == .failure }
}

/// How the number on a set relates to what the athlete moved.
enum LoadKind: String, Codable, CaseIterable, Sendable {
    case external, bodyweight, added, assisted
    /// Kilograms moved. Nil when body weight is needed and unknown.
    func kg(_ entered: Double, bodyweight: Double?) -> Double? {
        switch self {
        case .external: entered
        case .bodyweight: bodyweight
        case .added: bodyweight.map { $0 + entered }
        case .assisted: bodyweight.map { max(0, $0 - entered) }
        }
    }
}

struct StrengthSet: Codable, Equatable, Identifiable, Sendable {
    enum Side: String, Codable, Sendable { case left, right, both }

    var id = UUID()
    var workout: UUID
    var exercise: UUID
    var date: Date
    var kg: Double
    var reps: Int
    /// Reps in reserve. An RPE of 8 is 2.
    var rir: Double?
    var kind = SetKind.normal
    var load = LoadKind.external
    var side = Side.both
    var seconds: Int?
    /// Sets that belong together in a superset or circuit.
    var group: UUID?

    var volume: Double { kind.isWorking ? kg * Double(reps) : 0 }

    static func rir(rpe: Double) -> Double? { (1...10).contains(rpe) ? 10 - rpe : nil }
}

/// The most an athlete could lift once, worked out from a set.
enum OneRepMax: String, Codable, CaseIterable, Sendable {
    case epley, brzycki

    /// Above ten reps these formulas drift, and above fifteen they say nothing useful.
    static let usable = 1...15

    /// Reps in reserve count as reps the athlete could have done.
    func estimate(kg: Double, reps: Int, rir: Double? = nil) -> (kg: Double, confidence: Confidence)? {
        guard kg > 0, Self.usable.contains(reps) else { return nil }
        let effort = Double(reps) + max(0, rir ?? 0)
        if effort == 1 { return (kg, .high) }
        guard effort <= Double(Self.usable.upperBound) else { return nil }
        let result = self == .epley ? kg * (1 + effort / 30) : kg * 36 / (37 - effort)
        return (result, effort <= 6 ? .high : effort <= 10 ? .medium : .low)
    }

    func estimate(_ set: StrengthSet, bodyweight: Double? = nil) -> (kg: Double, confidence: Confidence)? {
        guard set.kind.countsForStrength, let kg = set.load.kg(set.kg, bodyweight: bodyweight) else { return nil }
        return estimate(kg: kg, reps: set.reps, rir: set.rir)
    }

    /// The weight for a number of reps, for the rep chart.
    func weight(max: Double, reps: Int) -> Double? {
        guard max > 0, Self.usable.contains(reps) else { return nil }
        if reps == 1 { return max }
        return self == .epley ? max / (1 + Double(reps) / 30) : max * (37 - Double(reps)) / 36
    }

    var method: String { self == .epley ? "Epley: weight x (1 + reps / 30)" : "Brzycki: weight x 36 / (37 - reps)" }
}

/// The three competition lifts. A leg press or a dumbbell press would make a total look better than it is.
enum BigLift: String, CaseIterable, Sendable {
    case squat, bench, deadlift

    init?(name: String) {
        switch name.lowercased() {
        case "squat", "back squat", "barbell squat", "barbell back squat", "low bar squat", "high bar squat": self = .squat
        case "bench press", "barbell bench press", "flat bench press", "flat barbell bench press": self = .bench
        case "deadlift", "barbell deadlift", "conventional deadlift", "sumo deadlift": self = .deadlift
        default: return nil
        }
    }
}

/// Bodyweight-relative total for the squat, bench press and deadlift.
enum RelativeStrength {
    /// Coefficients as OpenPowerlifting publishes them.
    static func dots(totalKg: Double, bodyweightKg: Double, female: Bool) -> Double? {
        guard totalKg > 0, bodyweightKg > 0 else { return nil }
        let c = female ? [-57.96288, 13.6175032, -0.1126655495, 0.0005158568, -0.0000010706]
                       : [-307.75076, 24.0900756, -0.1918759221, 0.0007391293, -0.000001093]
        let w = min(max(bodyweightKg, 40), female ? 150 : 210)
        let divisor = c[0] + c[1] * w + c[2] * w * w + c[3] * pow(w, 3) + c[4] * pow(w, 4)
        return divisor > 0 ? totalKg * 500 / divisor : nil
    }
    /// The older formula, for athletes who compare with old meets. Same source and limits as OpenPowerlifting.
    static func wilks(totalKg: Double, bodyweightKg: Double, female: Bool) -> Double? {
        guard totalKg > 0, bodyweightKg > 0 else { return nil }
        let c = female ? [594.31747775582, -27.23842536447, 0.82112226871, -0.00930733913, 0.00004731582, -0.00000009054]
                       : [-216.0475144, 16.2606339, -0.002388645, -0.00113732, 7.01863e-06, -1.291e-08]
        let w = min(max(bodyweightKg, female ? 26.51 : 40), female ? 154.53 : 201.9)
        let divisor = c.reversed().reduce(0) { $0 * w + $1 }
        return divisor > 0 ? totalKg * 500 / divisor : nil
    }
}
