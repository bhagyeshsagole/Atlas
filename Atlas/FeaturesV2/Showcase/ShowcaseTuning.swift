import SwiftUI

enum ShowcaseTuning {
    static let width = 300.0
    static let height = 330.0
    static let maxWidth = 420.0
    static let threshold = 0.22
    static let entrance = 0.64
    static let turn = 0.45
    static let damping = 5.4
    static let dissolve = 0.20
    static let interval = 4.5
    static let afterTouch = 6.0
    static let end = 3.2
    /// Seconds in which the parts of a picture light up, one after the other.
    static let light = 0.4...3.0
    static func ease(_ value: Double) -> Double {
        let t = min(1, max(0, value))
        return t * t * (3 - 2 * t)
    }
}

enum IntroCard: Int, CaseIterable, Identifiable {
    case day, goal, notes, history, recovery, strength, food
    var id: Int { rawValue }
    func advanced(by count: Int) -> Self {
        let total = Self.allCases.count
        return Self.allCases[((rawValue + count) % total + total) % total]
    }
    var title: String {
        switch self {
        case .day: "Your day has five corners"
        case .goal: "A goal grows week by week"
        case .notes: "Log it your way"
        case .history: "All your training"
        case .recovery: "Know when to push"
        case .strength: "See your progress"
        case .food: "Eat for your training"
        }
    }
    var sentence: String {
        switch self {
        case .day: "Sleep, food, protein, training and your goal. A corner fills when you do something, and the middle shows how your body answered."
        case .goal: "Better sleep, your weight, a run or a lift. You get one step for each day, and every week adds a layer."
        case .notes: "Paste your workout notes, and Atlas sorts them into exercises, sets and reps. Each dot is one rep."
        case .history: "Workouts from Apple Health sit next to the ones you log in Atlas."
        case .recovery: "Atlas compares each morning with your own last weeks. The light rows are your usual range."
        case .strength: "Every lift shows its sessions and its best set. Your best has its own color."
        case .food: "Describe a meal, say it or take a photo. The light dots show what is left of your day."
        }
    }
}

struct IntroUnits: Equatable {
    let kg: Bool
    let miles: Bool
    var bench: Int { kg ? 85 : 185 }
    var unit: String { kg ? "kg" : "lb" }
    var volume: Int { kg ? 5820 : 12810 }
    var distance: String { miles ? "5.00 mi" : "8.00 km" }
    var pace: String { miles ? "8:24 /mi" : "5:15 /km" }
    func description(_ card: IntroCard) -> String {
        switch card {
        case .day: "A pentagon of dots. Its corners stand for sleep, food, protein, training and a goal, and they fill one after the other. The middle lights up last and shows how the body answered."
        case .goal: "A pentagon of dots with ten layers, one for each week. The first six weeks are filled."
        case .notes: "Typed workout notes become three exercises, nine sets and a total of \(kg ? "5,820 kilograms" : "12,810 pounds")."
        case .history: "\(miles ? "A 5 mile" : "An 8 kilometer") run from Apple Health and a lift logged in Atlas share one history."
        case .recovery: "Heart rate variability of 68 milliseconds is above the usual range, a resting pulse of 52 is below it, and breathing is inside it."
        case .strength: "Bench press climbs over eight sessions to a new best of \(kg ? "85 kilograms" : "185 pounds")."
        case .food: "Three meals bring the day to 1,940 of 2,200 calories and 132 of 150 grams of protein."
        }
    }
}

struct IntroLaunch {
    var card: IntroCard = .day
    var frozen: Double?
    #if DEBUG
    static var preview: IntroLaunch? {
        let args = ProcessInfo.processInfo.arguments
        func next(_ flag: String) -> String? {
            guard let i = args.firstIndex(of: flag) else { return nil }
            return args.dropFirst(i + 1).first
        }
        guard let value = next("--atlas-showcase-card"), let id = Int(value),
              (1...IntroCard.allCases.count).contains(id), let card = IntroCard(rawValue: id - 1) else { return nil }
        let moment = next("--atlas-showcase-time").flatMap(Double.init).flatMap { $0.isFinite ? max(0, $0) : nil }
        return IntroLaunch(card: card, frozen: moment)
    }
    #endif
}
