import Foundation

/// A name for a session that started empty, from what was trained in it.
enum SessionName {
    static let open = "Workout"

    /// `sets` counts the sets for each muscle.
    static func from(_ sets: [String: Int]) -> String {
        let trained = sets.filter { $0.value > 0 }
        // A single set of something else doesn't change what the session was.
        let main = trained.values.reduce(0, +) > 6 ? trained.filter { $0.value > 1 } : trained
        let muscles = Set(main.keys).subtracting(["core", "full_body"])
        let push: Set = ["chest", "shoulders", "triceps"], pull: Set = ["back", "biceps"], legs: Set = ["quads", "hamstrings", "glutes", "calves"]
        let hasPush = !muscles.isDisjoint(with: push), hasPull = !muscles.isDisjoint(with: pull), hasLegs = !muscles.isDisjoint(with: legs)
        if hasLegs, hasPush || hasPull { return "Full body" }
        if hasPush, hasPull { return "Upper body" }
        if muscles.count == 1, let only = muscles.first { return only.prefix(1).uppercased() + only.dropFirst() }
        if hasPush { return "Push" }
        if hasPull { return "Pull" }
        if hasLegs { return "Legs" }
        return main.keys.contains("core") ? "Core" : main.keys.contains("full_body") ? "Full body" : open
    }
}
