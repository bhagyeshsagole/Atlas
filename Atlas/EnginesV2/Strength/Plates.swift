import Foundation

enum MassUnit: String, Codable, CaseIterable, Sendable {
    case lb, kg
    func kg(_ value: Double) -> Double { self == .kg ? value : Units.kg(pounds: value) }
    func from(kg: Double) -> Double { self == .kg ? kg : Units.pounds(kg: kg) }
}

/// The plates an athlete owns, in one unit. Counts are single plates, so a home gym can have an odd one.
struct PlateRack: Codable, Equatable, Sendable {
    var unit: MassUnit
    /// Weight of a plate and how many there are.
    var plates: [Double: Int]

    static let poundGym = PlateRack(unit: .lb, plates: [45: 16, 35: 4, 25: 8, 10: 8, 5: 8, 2.5: 4])
    static let kiloGym = PlateRack(unit: .kg, plates: [25: 12, 20: 8, 15: 4, 10: 8, 5: 8, 2.5: 4, 1.25: 4])
}

/// A bar, a sled or an empty machine.
struct BarKind: Codable, Equatable, Hashable, Sendable {
    let name: String
    let weight: Double
    let unit: MassUnit

    static let common = [
        BarKind(name: "Olympic bar", weight: 45, unit: .lb), BarKind(name: "Olympic bar", weight: 20, unit: .kg),
        BarKind(name: "Women's bar", weight: 15, unit: .kg), BarKind(name: "EZ bar", weight: 25, unit: .lb),
        BarKind(name: "Trap bar", weight: 55, unit: .lb), BarKind(name: "Safety squat bar", weight: 65, unit: .lb),
        BarKind(name: "Plate-loaded machine", weight: 0, unit: .lb),
    ]
}

/// The plates for a weight. Weights are whole hundredths inside, so 2.5 and 1.25 add up exactly.
struct PlateLoad: Equatable, Sendable {
    /// From the inside out, for one side.
    let plates: [Double]
    let total: Double
    /// What is loaded minus what was asked for, in the unit of the rack. Zero is exact.
    let difference: Double
    var isExact: Bool { abs(difference) < 0.005 }

    struct Change: Equatable, Sendable {
        /// Outermost first, the order they come off.
        let remove: [Double]
        /// Innermost first, the order they go on.
        let add: [Double]
        var isEmpty: Bool { remove.isEmpty && add.isEmpty }
    }

    /// `sides` is 1 for a machine with one post or a landmine.
    /// With `current` on the bar, it picks the load with the fewest plates to move. Nil when the bar alone is too heavy.
    static func solve(_ target: Double, in unit: MassUnit, bar: BarKind, rack: PlateRack, sides: Int = 2, current: [Double] = []) -> PlateLoad? {
        guard target.isFinite, target > 0, (1...2).contains(sides) else { return nil }
        let wanted = rack.unit.from(kg: unit.kg(target))
        let empty = rack.unit.from(kg: bar.unit.kg(bar.weight))
        guard wanted >= empty - 0.005 else { return nil }
        let goal = Int(((wanted - empty) / Double(sides) * 100).rounded())
        let sizes = rack.plates.filter { $0.key > 0 && $0.value >= sides }.map { (size: Int(($0.key * 100).rounded()), count: $0.value / sides) }
            .sorted { $0.size > $1.size }

        // The best way to reach each weight, by moves and then by the number of plates.
        let held = current.map { Int(($0 * 100).rounded()) }
        func cost(_ load: [Int]) -> (Int, Int) {
            let same = zip(held, load).prefix { $0 == $1 }.count
            return (held.isEmpty ? load.count : held.count + load.count - 2 * same, load.count)
        }
        // One plate size past the goal is enough to find the nearest heavier load.
        let limit = goal + (sizes.last?.size ?? 0)
        var best: [Int: [Int]] = [0: []]
        for (size, count) in sizes {
            for (sum, load) in best {
                for used in 1...max(1, count) where used <= count {
                    let next = sum + size * used
                    guard next <= limit else { break }
                    let candidate = load + Array(repeating: size, count: used)
                    // Between two equal loads the one with the heavier plates inside is what lifters use.
                    if let known = best[next], cost(known) < cost(candidate) || (cost(known) == cost(candidate) && !known.lexicographicallyPrecedes(candidate)) { continue }
                    best[next] = candidate
                }
            }
        }
        guard let sum = best.keys.min(by: { (abs($0 - goal), $0) < (abs($1 - goal), $1) }), let load = best[sum] else { return nil }
        let total = empty + Double(sum * sides) / 100
        return PlateLoad(plates: load.map { Double($0) / 100 }, total: total, difference: total - wanted)
    }

    /// What to change on one side. Plates come off from the outside, so everything outside the first difference moves.
    static func change(from current: [Double], to next: [Double]) -> Change {
        let same = zip(current, next).prefix { abs($0 - $1) < 0.005 }.count
        return Change(remove: current.dropFirst(same).reversed(), add: Array(next.dropFirst(same)))
    }

    /// The total for the plates an athlete taps, in the unit of the plates.
    static func total(of plates: [Double], unit: MassUnit, bar: BarKind, sides: Int = 2) -> Double {
        unit.from(kg: bar.unit.kg(bar.weight)) + plates.reduce(0, +) * Double(sides)
    }
}

/// Lighter sets before the first working set, each with the plates to change.
struct WarmupRamp: Equatable, Sendable {
    struct Step: Equatable, Sendable {
        let weight: Double
        let reps: Int
        let load: PlateLoad
        let change: PlateLoad.Change
    }

    let steps: [Step]
    /// What to do between the last warm-up and the first working set.
    let final: PlateLoad.Change

    /// Up to four steps. A light working weight needs fewer, because every step has to differ from the one before.
    static func build(for target: Double, in unit: MassUnit, bar: BarKind, rack: PlateRack, sides: Int = 2) -> WarmupRamp? {
        guard let working = PlateLoad.solve(target, in: unit, bar: bar, rack: rack, sides: sides) else { return nil }
        let goal = working.total
        let empty = rack.unit.from(kg: bar.unit.kg(bar.weight))
        var steps: [Step] = [], loaded: [Double] = []
        for (share, reps) in [(0.0, 10), (0.5, 5), (0.7, 3), (0.85, 1)] {
            guard let load = PlateLoad.solve(max(empty, goal * share), in: rack.unit, bar: bar, rack: rack, sides: sides, current: loaded),
                  load.total > 0, load.total < goal * 0.93, load.total > (steps.last?.weight ?? -1) else { continue }
            steps.append(Step(weight: load.total, reps: reps, load: load, change: PlateLoad.change(from: loaded, to: load.plates)))
            loaded = load.plates
        }
        let next = PlateLoad.solve(target, in: unit, bar: bar, rack: rack, sides: sides, current: loaded) ?? working
        return WarmupRamp(steps: steps, final: PlateLoad.change(from: loaded, to: next.plates))
    }
}
