import Foundation

extension AthleteStores {
    enum Ranking: Equatable {
        case ranked(LiftRank)
        /// What is missing. A page asks for the first one, or shows the person's own past.
        case needs([LiftRank.Missing])
    }

    /// Where a big lift stands among people who compete. Nothing here leaves the phone.
    /// `among` compares with one of the two groups the results know, for somebody who has chosen neither.
    func ranking(_ lift: BigLift, among choice: Sex? = nil, in table: LiftRankings? = .bundled) -> Ranking {
        let now = history.context.now(), calendar = history.context.calendar
        var missing: [LiftRank.Missing] = []
        let sex = choice ?? preferences.current.sex
        if sex != .male && sex != .female { missing.append(.sex) }
        let age = endurance.limits.age ?? preferences.current.lowestAge(at: now, calendar: calendar)
        if let age, age < 18 { return .needs([.under18]) }
        if age == nil { missing.append(.birthYear) }
        let weight = fuel.weighings.last { $0.day <= now && now.timeIntervalSince($0.day) < 60 * 86_400 }?.kg
        if weight == nil { missing.append(.bodyweight) }
        let best = strength.recentBest(lift)
        if best.sessions < 3 { missing.append(.sessions(left: 3 - best.sessions)) }
        guard missing.isEmpty, let sex, let age, let weight, let kg = best.kg else { return .needs(missing) }
        return table?.rank(lift, oneRepMax: kg, sex: sex, age: age, bodyweight: weight, calendar: calendar).map(Ranking.ranked) ?? .needs([.noCrowd])
    }
}
