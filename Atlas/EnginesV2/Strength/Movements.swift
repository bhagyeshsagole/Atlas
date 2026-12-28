import Foundation

enum Equipment: String, Codable, CaseIterable, Identifiable, Sendable {
    case barbell, dumbbell, kettlebell, machine, cable, smith, bench, pullUpBar, bands, bodyweight, hangboard, box, medicineBall, sled, rings
    var id: Self { self }
}

enum MovementPattern: String, Codable, CaseIterable, Sendable {
    case squat, hinge, lunge, horizontalPush, verticalPush, horizontalPull, verticalPull
    case kneeExtension, kneeCurl, elbowCurl, elbowExtension, lateralRaise, calfRaise, core, other
    var isCompound: Bool {
        [.squat, .hinge, .lunge, .horizontalPush, .verticalPush, .horizontalPull, .verticalPull].contains(self)
    }
}

/// What an exercise is, read from its name and the two fields in the library.
struct Movement: Equatable, Sendable {
    let pattern: MovementPattern
    let equipment: Set<Equipment>
    /// The muscle from the library, in the names Atlas stores.
    let primary: String
    /// They count as half a set.
    let secondary: Set<String>
    /// Jumps, throws and stretches don't count as hard sets for a muscle.
    let isHardWork: Bool

    init(name: String, muscle: String, category: String) {
        let name = " " + name.lowercased().replacing("-", with: " ") + " "
        func has(_ words: String...) -> Bool { words.contains { name.contains($0) } }
        primary = muscle
        pattern = switch true {
        case has("leg extension"): .kneeExtension
        case has("leg curl", "hamstring curl", "nordic"): .kneeCurl
        case has("calf"): .calfRaise
        case has("lateral raise", "rear delt", "front raise", "reverse fly"): .lateralRaise
        case has("lunge", "split squat", "step up"): .lunge
        case has("squat", "leg press"): .squat
        case has("deadlift", "good morning", "hip thrust", "glute bridge", "kettlebell swing", " rdl"): .hinge
        case has("tricep", "skull", "pushdown") || (muscle == "triceps" && !has("dip", "press")): .elbowExtension
        case has("overhead press", "shoulder press", "military press", "arnold", "push press"): .verticalPush
        case has("bench", "push up", "pushup", "chest press", "incline press", "dip", " fly", "pec deck", "floor press"): .horizontalPush
        case has("pull up", "pullup", "chin up", "pulldown", "pull down"): .verticalPull
        case has(" row"): .horizontalPull
        case has("curl"): .elbowCurl
        case muscle == "core": .core
        default: .other
        }
        var found: Set<Equipment> = []
        if has("barbell", "bench press", "deadlift", "military") && !has("dumbbell", "smith", "machine") { found.insert(.barbell) }
        if has("dumbbell", " db ") { found.insert(.dumbbell) }
        if has("kettlebell", " kb ") { found.insert(.kettlebell) }
        if has("smith") { found.insert(.smith) }
        if has("cable", "pulldown", "pushdown") || category == "cable" { found.insert(.cable) }
        if has("machine", "leg press", "leg extension", "leg curl", "pec deck") || category == "machine" { found.insert(.machine) }
        if has("pull up", "pullup", "chin up", "hanging") { found.insert(.pullUpBar) }
        if has("bench") && !has("bench dip") { found.insert(.bench) }
        if has("band") { found.insert(.bands) }
        if found.isEmpty { found.insert(category == "bodyweight" ? .bodyweight : .barbell) }
        let known = ExerciseCatalog[name]
        if let known, !known.isStored { found = known.equipment }
        isHardWork = ![.plyometric, .mobility].contains(known?.kind ?? ExerciseCatalog.kind(name))
        equipment = found
        let helpers: Set<String> = switch pattern {
        case .horizontalPush, .verticalPush: ["triceps", "shoulders", "chest"]
        case .horizontalPull, .verticalPull: ["biceps", "back"]
        case .squat, .lunge: ["glutes", "quads"]
        case .hinge: ["glutes", "hamstrings", "back"]
        default: []
        }
        secondary = helpers.subtracting([muscle])
    }

    /// The parts of the body that other sports share.
    var regions: Set<LoadRegion> {
        var found: Set<LoadRegion> = switch pattern {
        case .squat, .lunge, .kneeExtension, .kneeCurl, .calfRaise: [.legs]
        case .hinge: [.legs, .core, .grip]
        case .horizontalPush: [.push]
        case .verticalPush, .lateralRaise: [.shoulders, .push]
        case .horizontalPull, .verticalPull: [.pull, .grip]
        case .elbowCurl: [.pull]
        case .elbowExtension: [.push]
        case .core: [.core]
        case .other: []
        }
        if found.isEmpty {
            found = switch primary {
            case "chest", "triceps": [.push]
            case "back", "biceps": [.pull]
            case "shoulders": [.shoulders]
            case "core": [.core]
            case "full_body": [.legs, .core]
            default: [.legs]
            }
        }
        return found
    }
}

/// A place the athlete trains, with what is there and where the pins go.
struct GymProfile: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable { case commercial, home, travel, outdoor }

    var id = UUID()
    var name: String
    var kind: Kind
    var equipment: Set<Equipment>
    var rack: PlateRack
    var bar: BarKind
    /// Such as "Seat 4, pin 11", by exercise.
    var setup: [UUID: String] = [:]

    static func preset(_ kind: Kind, name: String, unit: MassUnit) -> GymProfile {
        let equipment: Set<Equipment> = switch kind {
        case .commercial: Set(Equipment.allCases)
        case .home: [.barbell, .dumbbell, .bench, .pullUpBar, .bands, .bodyweight]
        case .travel: [.dumbbell, .bench, .bands, .bodyweight]
        case .outdoor: [.pullUpBar, .bands, .bodyweight]
        }
        return GymProfile(name: name, kind: kind, equipment: equipment, rack: unit == .kg ? .kiloGym : .poundGym,
                          bar: unit == .kg ? BarKind.common[1] : BarKind.common[0])
    }

    func allows(_ movement: Movement) -> Bool { movement.equipment.subtracting([.bodyweight]).isSubset(of: equipment) }
}

struct SwapCandidate: Equatable, Identifiable, Sendable {
    let id: UUID
    let name: String
    let movement: Movement
}

enum Swaps {
    /// Exercises with the same movement that this gym has, the ones the athlete knows first. History stays with each exercise.
    static func options(for exercise: SwapCandidate, in library: [SwapCandidate], gym: GymProfile, known: [UUID: Int] = [:]) -> [SwapCandidate] {
        library.filter { $0.id != exercise.id && gym.allows($0.movement) && $0.movement.pattern != .other
            && $0.movement.pattern == exercise.movement.pattern
            && ($0.movement.pattern.isCompound || $0.movement.primary == exercise.movement.primary) }
            .sorted {
                let a = ($0.movement.primary == exercise.movement.primary ? 0 : 1, -(known[$0.id] ?? 0), $0.name)
                let b = ($1.movement.primary == exercise.movement.primary ? 0 : 1, -(known[$1.id] ?? 0), $1.name)
                return a < b
            }
    }
}

/// Sets for one muscle this week, and how rested it is.
struct MuscleWeek: Equatable, Identifiable, Sendable {
    let muscle: String
    /// A set counts fully for the main muscle and as half for the others.
    let sets: Double
    /// From 0 to 100 in steps of 10. An estimate from the sets and hours since.
    let rested: Int
    var id: String { muscle }

    /// Uses a straight line over 72 hours, because recovery differs between athletes and nothing here measures it.
    static func all(_ sets: [StrengthSet], movements: [UUID: Movement], now: Date, calendar: Calendar = .current) -> [MuscleWeek] {
        shares(sets, movements: movements, now: now, calendar: calendar).map { MuscleWeek(muscle: $0, sets: $1.sets, rested: Int(($1.rested * 10).rounded()) * 10) }
            .sorted { ($1.sets, $0.muscle) < ($0.sets, $1.muscle) }
    }

    /// Hard sets of the last seven days for each muscle, and how rested it is from 0 to 1.
    static func shares(_ sets: [StrengthSet], movements: [UUID: Movement], now: Date, calendar: Calendar = .current) -> [String: (sets: Double, rested: Double)] {
        guard let start = calendar.date(byAdding: .day, value: -7, to: now) else { return [:] }
        var counts: [String: Double] = [:], tired: [String: Double] = [:]
        for set in sets where set.kind.isWorking && set.date > start && set.date <= now {
            guard let movement = movements[set.exercise], movement.isHardWork else { continue }
            let left = max(0, 1 - now.timeIntervalSince(set.date) / 3_600 / 72)
            for (muscle, share) in [(movement.primary, 1.0)] + movement.secondary.map({ ($0, 0.5) }) {
                counts[muscle, default: 0] += share
                tired[muscle, default: 0] += share * left
            }
        }
        // Ten hard sets in one go is a lot for one muscle.
        return Dictionary(uniqueKeysWithValues: counts.map { ($0, (sets: $1, rested: max(0, 1 - (tired[$0] ?? 0) / 10))) })
    }
}
