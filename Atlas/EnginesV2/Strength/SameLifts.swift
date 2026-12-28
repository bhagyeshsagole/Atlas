import Foundation

/// Two exercises that the person calls the same lift, or that they want to keep apart.
/// It is a note beside the sets. The sets keep their own exercise, so taking it back restores both histories.
struct ExerciseLink: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let first: UUID
    let second: UUID
    var isSame: Bool

    var pair: Set<UUID> { [first, second] }
}

/// Which exercises are one lift. Each group answers to one of its exercises, the lead.
struct SameLifts: Equatable, Sendable {
    struct Exercise: Equatable, Sendable {
        let id: UUID
        let name: String
        /// How many workouts have it.
        var sessions = 0
    }

    private var leads: [UUID: UUID] = [:]
    private var groups: [UUID: Set<UUID>] = [:]

    init() {}

    /// Equal names belong together without a question, unless the person split them. Everything else needs a link.
    init(_ exercises: [Exercise], links: [ExerciseLink] = []) {
        let known = Dictionary(exercises.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var apart: [UUID: Set<UUID>] = [:], group: [UUID: Set<UUID>] = [:]
        for link in links where !link.isSame {
            apart[link.first, default: []].insert(link.second)
            apart[link.second, default: []].insert(link.first)
        }
        func members(_ id: UUID) -> Set<UUID> { group[id] ?? [id] }
        func join(_ one: UUID, _ other: UUID) {
            let left = members(one), right = members(other)
            // Two phones can disagree. Then the exercises stay apart, because that loses nothing.
            guard left != right, !left.contains(where: { !(apart[$0] ?? []).isDisjoint(with: right) }) else { return }
            let all = left.union(right)
            for id in all { group[id] = all }
        }
        for link in links.filter(\.isSame).sorted(by: { $0.id.uuidString < $1.id.uuidString }) where known[link.first] != nil && known[link.second] != nil {
            join(link.first, link.second)
        }
        for same in Dictionary(grouping: exercises, by: { ExerciseName.key($0.name) }).values where same.count > 1 {
            let sorted = same.map(\.id).sorted { $0.uuidString < $1.uuidString }
            for (index, one) in sorted.enumerated() { for other in sorted[(index + 1)...] { join(one, other) } }
        }
        for all in Set(group.values) {
            // The name the person used most speaks for the group.
            let lead = all.compactMap { known[$0] }.max { ($0.sessions, $1.id.uuidString) < ($1.sessions, $0.id.uuidString) }?.id
            guard let lead else { continue }
            groups[lead] = all
            for id in all { leads[id] = lead }
        }
    }

    func lead(of exercise: UUID) -> UUID { leads[exercise] ?? exercise }
    /// All exercises that count as this one, itself included.
    func all(_ exercise: UUID) -> Set<UUID> { groups[lead(of: exercise)] ?? [exercise] }
    func isSame(_ one: UUID, _ other: UUID) -> Bool { lead(of: one) == lead(of: other) }
}

/// Values of lifts. Every exercise of a group finds the value of its group, and a loop sees each group once.
struct PerLift<Value: Equatable & Sendable>: Equatable, Sendable, Sequence {
    private var byLead: [UUID: Value] = [:]
    let lifts: SameLifts

    init(_ lifts: SameLifts = SameLifts()) { self.lifts = lifts }

    subscript(_ exercise: UUID) -> Value? {
        get { byLead[lifts.lead(of: exercise)] }
        set { byLead[lifts.lead(of: exercise)] = newValue }
    }

    var keys: Dictionary<UUID, Value>.Keys { byLead.keys }
    var values: Dictionary<UUID, Value>.Values { byLead.values }
    func makeIterator() -> Dictionary<UUID, Value>.Iterator { byLead.makeIterator() }

    static func == (one: Self, other: Self) -> Bool { one.byLead == other.byLead }
}

enum ExerciseName {
    /// Without case, hyphens, brackets, spaces and plural endings. "Pull-Ups" and "pullup" are equal.
    static func key(_ name: String) -> String { words(name).joined() }

    static func words(_ name: String) -> [String] {
        name.lowercased().split { !$0.isLetter && !$0.isNumber }.flatMap { word in
            (spelled[String(word)] ?? [String(word)]).map(singular)
        }
    }

    private static func singular(_ word: String) -> String {
        guard word.count > 2, word.hasSuffix("s"), !word.hasSuffix("ss") else { return word }
        if word.hasSuffix("ies") { return word.dropLast(3) + "y" }
        if ["sses", "ches", "shes", "xes", "yes"].contains(where: word.hasSuffix) { return String(word.dropLast(2)) }
        return String(word.dropLast())
    }

    private static let spelled = ["bb": ["barbell"], "db": ["dumbbell"], "kb": ["kettlebell"], "dumbell": ["dumbbell"], "dumbells": ["dumbbell"], "barbel": ["barbell"], "rdl": ["romanian", "deadlift"], "calves": ["calf"]]
}

/// Two exercises that look like one lift. Only the person can say so.
struct LiftMatch: Equatable, Identifiable, Sendable {
    let first: UUID
    let second: UUID
    var id: String { first.uuidString + second.uuidString }

    /// They say nothing about the movement, because the tools were compared already.
    private static let neutral: Set<String> = ["barbell", "dumbbell", "kettlebell", "cable", "smith", "machine", "bodyweight", "flat", "standard", "regular", "conventional", "traditional", "classic", "olympic", "the", "with", "on", "a", "exercise"]

    /// Pattern, tools and main muscle have to match, and the names may differ only in words that change nothing.
    /// "Incline", "close", "front", "sumo" or "paused" make another lift.
    static func isLikely(_ one: Set<String>, _ first: Movement, _ other: Set<String>, _ second: Movement) -> Bool {
        first.pattern == second.pattern && first.equipment == second.equipment && first.primary == second.primary
            && !one.isDisjoint(with: other) && one.symmetricDifference(other).isSubset(of: neutral)
    }

    /// The pairs with the most sessions first. Only lifts the person has done, and never a pair they decided about.
    static func all(_ exercises: [SameLifts.Exercise], movements: [UUID: Movement], lifts: SameLifts, links: [ExerciseLink]) -> [LiftMatch] {
        let decided = Set(links.map(\.pair))
        let done = exercises.filter { $0.sessions > 0 }.sorted { ($0.sessions, $1.id.uuidString) > ($1.sessions, $0.id.uuidString) }
            .compactMap { exercise in movements[exercise.id].map { (id: exercise.id, words: Set(ExerciseName.words(exercise.name)), movement: $0) } }
        var found: [LiftMatch] = [], offered: Set<Set<UUID>> = []
        for (index, one) in done.enumerated() {
            for other in done[(index + 1)...] where isLikely(one.words, one.movement, other.words, other.movement) && !lifts.isSame(one.id, other.id) {
                let left = lifts.all(one.id), right = lifts.all(other.id), pair: Set<UUID> = [lifts.lead(of: one.id), lifts.lead(of: other.id)]
                guard !left.contains(where: { mine in right.contains { decided.contains([mine, $0]) } }), offered.insert(pair).inserted else { continue }
                found.append(LiftMatch(first: lifts.lead(of: one.id), second: lifts.lead(of: other.id)))
            }
        }
        return found
    }
}
