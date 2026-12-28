import Foundation

/// What people who compete lift, from public results. The file comes with the app and `tools/astra/rankings.py` made it.
struct LiftRankings: Decodable, Equatable, Sendable {
    struct Group: Decodable, Equatable, Sendable {
        let sex: Sex, ages: [Int], weight: [Double], lift: BigLift, people: Int
        /// The lift that is ahead of each share of the group.
        let kg: [Double]
    }

    let asOf: DayStamp
    /// In percent.
    let shares: [Double]
    let groups: [Group]

    static let bundled: LiftRankings? = Bundle.main.url(forResource: "LiftRankings", withExtension: "json").flatMap { try? JSONDecoder().decode(Self.self, from: Data(contentsOf: $0)) }

    /// Nil when the group had fewer than 200 people, which is why some ages and weights have no ranking.
    func group(_ lift: BigLift, sex: Sex, age: Int, bodyweight: Double) -> Group? {
        groups.first { $0.lift == lift && $0.sex == sex && $0.ages[0]...$0.ages[1] ~= age && bodyweight > $0.weight[0] && bodyweight <= $0.weight[1] }
    }

    /// The share of the group that lifts less, from 0 to 1. Outside the table it stays at the first or last known share.
    func ahead(_ kg: Double, in group: Group) -> Double {
        guard let next = group.kg.firstIndex(where: { $0 >= kg }) else { return (shares.last ?? 0) / 100 }
        guard next > 0 else { return kg >= group.kg[0] ? shares[0] / 100 : 0 }
        let low = group.kg[next - 1], high = group.kg[next]
        let part = high > low ? (kg - low) / (high - low) : 1
        return (shares[next - 1] + part * (shares[next] - shares[next - 1])) / 100
    }

    /// The steps worth aiming for.
    private static let steps: [Double] = [5, 10, 25, 50, 75, 90, 95, 99]

    func rank(_ lift: BigLift, oneRepMax kg: Double, sex: Sex, age: Int, bodyweight: Double, calendar: Calendar = .current) -> LiftRank? {
        guard kg > 0, let group = group(lift, sex: sex, age: age, bodyweight: bodyweight) else { return nil }
        // The maximum of one person differs by this much from day to day, so the place is a range.
        let ahead = ahead(kg * (1 - LiftRank.dayToDay), in: group)...ahead(kg * (1 + LiftRank.dayToDay), in: group)
        var rank = LiftRank(lift: lift, oneRepMaxKg: kg, crowd: .init(sex: sex, ages: group.ages[0]...group.ages[1], bodyweight: group.weight[0]...group.weight[1], people: group.people, asOf: asOf.date(calendar: calendar) ?? .distantPast), ahead: ahead)
        if let step = Self.steps.first(where: { step in shares.firstIndex(of: step).map { group.kg[$0] > kg } ?? false }), let index = shares.firstIndex(of: step) { rank.next = (step / 100, group.kg[index]) }
        return rank
    }
}

extension LiftRank {
    /// The median coefficient of variation of a one-repetition maximum in tested lifters, 4.2%.
    static let dayToDay = 0.042

    /// What a ranking still needs, in the order the page asks for it.
    enum Missing: Equatable, Sendable {
        case sex, birthYear, bodyweight
        /// Sessions with a set of ten reps or fewer in the last twelve weeks.
        case sessions(left: Int)
        /// The crowd is people who are 18 or older.
        case under18
        /// Fewer than 200 people of this age and weight compete.
        case noCrowd
    }
}

extension BigLift: Decodable {}
