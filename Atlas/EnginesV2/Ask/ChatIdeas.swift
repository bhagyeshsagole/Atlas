import Foundation

/// The lines that take turns in the empty field. Each one works as it stands: a space makes it real text, and sending it does what it says.
enum ChatIdeas {
    struct Facts: Equatable, Sendable {
        var hour = 12
        var mass = MassUnit.kg
        var miles = false
        /// Names of meals they eat often around this time.
        var meals: [String] = []
        /// The exercise they do most.
        var lift: String?
        /// Questions that their log can answer.
        var questions: [String] = []
        var hasNight = false
    }

    /// Something to log, something to plan and something to ask, in turns.
    static func all(_ facts: Facts) -> [String] {
        let logs = Array((of(.food, facts).prefix(2) + (facts.hasNight || facts.hour >= 12 ? [] : of(.sleep, facts).prefix(1)) + of(.workout, facts).prefix(2) + of(.drink, facts).prefix(1)))
        let lists = [logs, routines, facts.questions]
        return (0..<(lists.map(\.count).max() ?? 0)).flatMap { index in lists.compactMap { $0.indices.contains(index) ? $0[index] : nil } }
    }

    static func of(_ kind: LogKind, _ facts: Facts) -> [String] {
        let isKg = facts.mass == .kg
        switch kind {
        case .food:
            let usual = facts.meals.map { "Had " + $0.lowercasedStart }
            return usual + (facts.hour < 11 ? ["2 eggs, toast and a coffee", "Had oats with milk and a banana"] : facts.hour < 16 ? ["Had chicken, rice and a salad", "Had a turkey sandwich and an apple"] : ["Had salmon with potatoes", "Had a bowl of pasta with meat sauce"])
        case .workout:
            return ["\(facts.lift ?? "Squat") 3x8 at \(isKg ? "60 kg" : "135 lb"), 45 min", facts.miles ? "Ran 3 miles in 27 min" : "Ran 5 km in 27 min", "Pull-ups 4x6 and box jumps 3x5, 30 min"]
        case .drink: return [isKg ? "Water 500 ml" : "Water 16 oz", "A coffee", "Had a protein shake with milk"]
        case .sleep: return ["Slept 7 h 30", "Slept 6 hours, woke up twice"]
        case .weight: return [isKg ? "72.5 kg" : "160 lb"]
        case .journal: return ["Sauna and sore legs", "A late meal", "Travel day"]
        }
    }

    static let routines = ["Build a push day, 45 minutes", "Plan a leg day with squats", "Make a full body workout with dumbbells only", "Build a jump session for speed", "Plan a 30 minute upper body workout"]
}

private extension String {
    /// "Greek yogurt" after "Had". A name such as "BLT" stays as it is.
    var lowercasedStart: String { dropFirst().first?.isUppercase == true ? self : prefix(1).lowercased() + dropFirst() }
}
