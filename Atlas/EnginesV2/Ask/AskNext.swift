import Foundation

/// Questions to go on with, made on the phone from what is there. Each one is a whole question, so it can be sent with a tap.
enum AskNext {
    /// For an empty page. Only questions that Atlas has data for. `days` counts the days of the last four weeks that have something.
    static func first(_ days: [AskMetric: Int], hasGoal: Bool = false, mostTrained: String?) -> [String] {
        func has(_ metric: AskMetric, _ least: Int = 3) -> Bool { days[metric, default: 0] >= least }
        var found: [String] = []
        if has(.sleep, 5) { found.append("Why am I tired this week?") }
        if let mostTrained { found.append("Is my \(mostTrained) going up?") }
        if has(.protein) { found.append("How much protein did I eat last week?") }
        if has(.distance) { found.append("How far did I run this month?") }
        if has(.load) { found.append("Did I train more than last week?") }
        if hasGoal { found.append("Am I on track for my goal?") }
        if has(.sleep), has(.caffeine) { found.append("Did I sleep worse after coffee?") }
        return found.isEmpty ? ["How do I warm up for heavy squats?", "What should I eat before a long run?"] : Array(found.prefix(4))
    }

    static func after(_ answer: AskAnswer) -> [String] {
        if answer.routine != nil { return answer.template == nil ? ["Make it shorter", "Use only dumbbells", "Add two jumps at the start"] : [] }
        guard answer.entries.isEmpty, let fact = answer.facts.first else { return [] }
        let found: [String]
        switch fact.subject {
        case .metric(let metric):
            let name = metric.spoken
            found = answer.facts.contains { $0.figure == .change } ? ["Show my \(name) over the last six months", "What did I do yesterday?"] : ["What changed with my \(name)?", "Compare my \(name) with last month"]
        case .exercise(_, let name): found = ["When was my best \(name)?", "How many hard sets did I do this week?"]
        case .workout: found = ["How does that compare with last week?", "What did I train this month?"]
        case .goal, .target: found = ["What moved me closer this week?", "What did I miss this week?"]
        }
        return found.filter { $0.lowercased() != answer.question.lowercased() }
    }
}

extension AskMetric {
    /// Inside a question.
    var spoken: String {
        switch self {
        case .sleep: "sleep"; case .hrv: "HRV"; case .restingPulse: "resting pulse"; case .breathing: "breathing"; case .weight: "weight"; case .strain: "WHOOP strain"; case .strapRecovery: "WHOOP recovery"
        case .energy: "calories"; case .protein: "protein"; case .water: "water"; case .caffeine: "caffeine"; case .workouts: "workouts"; case .trainingMinutes: "training time"; case .load: "training load"
        case .sets: "hard sets"; case .lifted: "weight lifted"; case .distance: "running distance"; case .climbs: "climbs"
        }
    }
}
