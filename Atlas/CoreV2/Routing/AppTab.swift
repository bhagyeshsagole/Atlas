import Foundation

/// The three tabs of the app. Every older link keeps working through `Route`.
enum AppTab: String, Codable, CaseIterable, Identifiable, Sendable {
    case today, goals, progress
    var id: Self { self }
}

extension PartAction {
    /// The place that already does this. Nil when the panel opens its own form, which should start on `day`.
    var route: Route? {
        switch kind {
        case .resume: .resume
        case .start(let sport): QuickAction.start(sport).url.flatMap(Route.init)
        case .hangTimer: .feature(.hangboard)
        case .logMeal: .open(.logMeal)
        case .mealPhoto: .open(.logMealPhoto)
        case .intake(let kind): .feature(.log(kind))
        case .checklist(let id): .feature(.checklist(id))
        case .journal: .feature(.journal)
        case .logWeight: .feature(.logWeight)
        case .measurements, .chooseSleepDevice: .feature(.recovery)
        case .emptySession, .planSession, .logWorkout, .templates, .describeMeal, .meals, .setFoodTarget, .logNight, .bedtime, .tickOffStep, .startGoal, .feeling, .sickOrInjured, .typeOrDictate: nil
        }
    }
}
