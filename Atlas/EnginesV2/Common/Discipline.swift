import Foundation

enum Discipline: String, Codable, CaseIterable, Identifiable, Sendable {
    case lifting, bouldering, ropeClimbing, running, swimming, cycling, triathlon
    var id: Self { self }

    /// Atlas stores one word for each kind of workout. Both kinds of climbing share one.
    init?(workoutType: String, subtype: String? = nil) {
        switch workoutType {
        case "lift": self = .lifting
        case "run": self = .running
        case "swim": self = .swimming
        case "climb": self = ["sport", "lead", "top_rope", "trad"].contains(subtype ?? "") ? .ropeClimbing : .bouldering
        case "other" where ["cycling", "cycle", "bike"].contains(subtype ?? ""): self = .cycling
        default: return nil
        }
    }
}

/// The sports an athlete wants to see. It only filters what Home, prompts and quick actions offer.
/// History, search and export never read it, so turning a sport off can't hide or delete a record.
struct ActiveDisciplines: Codable, Equatable, Sendable {
    private(set) var chosen: Set<Discipline>

    /// Everything, until the athlete chooses.
    static let all = ActiveDisciplines(Set(Discipline.allCases))

    /// An empty choice would leave Home with nothing, so it counts as no choice.
    init(_ chosen: Set<Discipline>) { self.chosen = chosen.isEmpty ? Set(Discipline.allCases) : chosen }

    /// Triathlon brings its three sports.
    func shows(_ discipline: Discipline) -> Bool {
        chosen.contains(discipline) || (chosen.contains(.triathlon) && [.swimming, .cycling, .running].contains(discipline))
    }

    /// The last sport can't be turned off.
    mutating func set(_ discipline: Discipline, on: Bool) {
        if on { chosen.insert(discipline) } else if chosen.count > 1 { chosen.remove(discipline) }
    }

    /// Items without a sport, such as sleep or meals, always stay.
    func home<Item>(_ items: [Item], sport: (Item) -> Discipline?) -> [Item] {
        items.filter { sport($0).map(shows) ?? true }
    }

    // MARK: - Saved on this device, by account

    private static func key(_ account: UUID) -> String { "disciplines.\(account.uuidString.lowercased())" }

    static func saved(for account: UUID, in defaults: UserDefaults = .standard) -> ActiveDisciplines {
        defaults.data(forKey: key(account)).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? .all
    }

    func save(for account: UUID, in defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.key(account))
    }
}

extension Discipline {
    /// A speed that no person holds, so the distance or the time was mistyped. Saved, it would stay a false best for good.
    /// The limits are a little faster than the sprint world records on foot and in the pool, and 80 km/h on a bike.
    func isTooFast(_ meters: Double, in seconds: Int) -> Bool {
        let least: Double? = switch self {
        case .running: 95
        case .swimming: 390
        case .cycling, .triathlon: 45
        case .lifting, .bouldering, .ropeClimbing: nil
        }
        return least.map { meters > 0 && Double(seconds) / (meters / 1_000) < $0 } ?? false
    }
}
