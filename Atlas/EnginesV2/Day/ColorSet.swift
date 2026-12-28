import Foundation

/// The colors of every dot. They follow from the sex that a person gave or that Apple Health knows, and nobody picks a set.
enum ColorSet: String, CaseIterable, Sendable {
    case oceanCoral, duskGold

    /// Other and unknown get Ocean and coral.
    static func assigned(to sex: Sex?) -> ColorSet { sex == .female ? .duskGold : .oceanCoral }
}

/// The background of the whole app. Everyone may pick one, whatever their dots look like.
enum Backdrop: String, Codable, CaseIterable, Sendable {
    // In the order in which people see them, light ones first.
    case mist, mallow, cloud, glacier, lagoon, mint, periwinkle, lilac, sakura, peach, daybreak, opal
    case ember, peacock, nightshade, moss, peat, obsidian, oxblood, mulberry, aubergine, malachite, bronze, rust
    /// What people with the dusk and gold dots had before there was a choice.
    case dusk

    /// For someone who never picked one.
    static func usual(for colors: ColorSet) -> Backdrop { colors == .duskGold ? .dusk : .mist }

    /// The 24 that everyone can pick. People who had Dusk, or still have it, find it in front.
    static func choices(for colors: ColorSet, chosen: Backdrop?) -> [Backdrop] {
        let all = allCases.filter { $0 != .dusk }
        return colors == .duskGold || chosen == .dusk ? [.dusk] + all : all
    }

    var isDark: Bool {
        switch self {
        case .ember, .peacock, .nightshade, .moss, .peat, .obsidian, .oxblood, .mulberry, .aubergine, .malachite, .bronze, .rust: true
        case .mist, .mallow, .cloud, .glacier, .lagoon, .mint, .periwinkle, .lilac, .sakura, .peach, .daybreak, .opal, .dusk: false
        }
    }

    var name: String { rawValue.capitalized }
}

/// For the colors, the rankings and the healthy weight check. Atlas never guesses it.
enum Sex: String, Codable, CaseIterable, Sendable { case female, male, other }

/// What Apple Health knows about the person. Nil for everything that is missing or wasn't allowed.
struct PersonFacts: Equatable, Sendable {
    var sex: Sex?
    var birthYear: Int?
    var heightCm: Double?
}

/// Choices that follow a person to a new phone. One document for each account.
struct AthletePreferences: Codable, Equatable, Identifiable, Sendable {
    /// The account's own ID, so two phones can't make two of them.
    let id: UUID
    var tracksFood = true
    /// The person said no to a goal.
    var hidesGoal = false
    var sex: Sex?
    /// Nil while the person hasn't picked one. Then the app keeps the background that belongs to the dots.
    var background: Backdrop?
    /// For rankings and the healthy weight check.
    var birthYear: Int?
    /// For someone whose profile has no height.
    var heightCm: Double?

    init(id: UUID) { self.id = id }

    /// Atlas knows only the year, so the lowest age it can mean counts.
    func lowestAge(at now: Date, calendar: Calendar) -> Int? { birthYear.map { calendar.component(.year, from: now) - $0 - 1 } }

    /// Takes what is still open. An answer from the person always stays.
    mutating func fill(from facts: PersonFacts) {
        sex = sex ?? facts.sex
        birthYear = birthYear ?? facts.birthYear
        heightCm = heightCm ?? facts.heightCm
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        tracksFood = try values.decodeIfPresent(Bool.self, forKey: .tracksFood) ?? true
        hidesGoal = try values.decodeIfPresent(Bool.self, forKey: .hidesGoal) ?? false
        // An answer from a newer version is unknown here, and the rest still has to open.
        sex = (try? values.decodeIfPresent(Sex.self, forKey: .sex)) ?? nil
        background = (try? values.decodeIfPresent(Backdrop.self, forKey: .background)) ?? nil
        birthYear = try values.decodeIfPresent(Int.self, forKey: .birthYear)
        heightCm = try values.decodeIfPresent(Double.self, forKey: .heightCm)
    }
}
