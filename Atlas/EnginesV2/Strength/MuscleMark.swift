import Foundation

/// How strong a muscle group is against its own starting mark. It says nothing about size, because lifts can't show that.
struct MuscleMark: Equatable, Identifiable, Sendable {
    enum State: Equatable, Sendable {
        case learning(sessionsLeft: Int)
        /// The mark is set. A trend needs ten sessions over eight weeks.
        case startingMark
        case tooClose
        case stronger, weaker
    }

    /// One exercise behind the muscle.
    struct Lift: Equatable, Identifiable, Sendable {
        let exercise: UUID
        let name: String
        let sessions: Int
        let bestKg: Double?
        /// 0.05 is 5% above the starting mark.
        var change: Double?
        var id: UUID { exercise }
    }

    let muscle: String
    let state: State
    /// The change since the starting mark, with its 90% range. Nil without a trend.
    var change: Estimate?
    var percent: Double?
    /// Hard sets in the last seven days. A supporting muscle counts half.
    let hardSets: Double
    /// From 0 to 1.
    let rested: Double
    let lifts: [Lift]
    var id: String { muscle }
}

/// The size of one place on the body, measured by hand.
struct TapeMeasure: Codable, Equatable, Identifiable, Sendable {
    enum Place: String, Codable, CaseIterable, Sendable { case neck, shoulders, chest, waist, hips, upperArmLeft, upperArmRight, forearmLeft, forearmRight, thighLeft, thighRight, calfLeft, calfRight }
    let id: UUID
    let day: DayStamp
    let place: Place
    let cm: Double
}

/// Where a lift stands among people who compete. It is private until the person shares it.
struct LiftRank: Equatable, Identifiable, Sendable {
    /// Everyone the lift is compared with. The screen has to name them.
    struct Crowd: Codable, Equatable, Sendable {
        let sex: Sex
        let ages: ClosedRange<Int>
        /// Kilograms.
        let bodyweight: ClosedRange<Double>
        let people: Int
        /// When the public results were read.
        let asOf: Date
    }

    let lift: BigLift
    let oneRepMaxKg: Double
    let crowd: Crowd
    /// The share of the crowd that lifts less, as a range, because the maximum is an estimate.
    let ahead: ClosedRange<Double>
    /// The next round step up. Nil at the top of the table.
    var next: (share: Double, kg: Double)?
    var id: BigLift { lift }

    static func == (a: LiftRank, b: LiftRank) -> Bool {
        a.lift == b.lift && a.oneRepMaxKg == b.oneRepMaxKg && a.crowd == b.crowd && a.ahead == b.ahead && a.next?.share == b.next?.share && a.next?.kg == b.next?.kg
    }
}
