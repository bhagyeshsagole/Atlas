import AppIntents

/// The workout styles Atlas exposes to the system Start Workout intent.
enum AtlasWorkoutStyle: String, AppEnum {
    case weights
    case stretching
    case climbing
    case running

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Workout Style")

    static let caseDisplayRepresentations: [AtlasWorkoutStyle: DisplayRepresentation] = [
        .weights: DisplayRepresentation(title: "Weights", image: .init(systemName: "dumbbell.fill")),
        .stretching: DisplayRepresentation(title: "Stretching", image: .init(systemName: "figure.flexibility")),
        .climbing: DisplayRepresentation(title: "Climbing", image: .init(systemName: "figure.climbing")),
        .running: DisplayRepresentation(title: "Running", image: .init(systemName: "figure.run"))
    ]

    /// The workout type strings used by `AppDeepLinkRouter` and the `workouts` table.
    var atlasType: String {
        switch self {
        case .weights: "lift"
        case .stretching: "stretch"
        case .climbing: "climb"
        case .running: "run"
        }
    }
}

/// Adopts the system Start Workout intent.
///
/// Unlike an `AppShortcut` phrase — which must contain `\(.applicationName)` — this is a
/// system intent whose meaning Siri already knows, so "start a run" can route here without
/// the user naming Atlas. There is no query counterpart in this family (only start / pause /
/// resume), so content questions still go through App Shortcuts.
struct StartAtlasWorkoutIntent: StartWorkoutIntent {
    static let title: LocalizedStringResource = "Start Workout"
    static let description = IntentDescription("Starts an Atlas workout.")

    @Parameter(title: "Workout Style")
    var workoutStyle: AtlasWorkoutStyle

    static var suggestedWorkouts: [StartAtlasWorkoutIntent] {
        [.weights, .stretching, .climbing, .running].map(StartAtlasWorkoutIntent.init(style:))
    }

    static var parameterSummary: some ParameterSummary {
        Summary("Start a \(\.$workoutStyle) workout")
    }

    var displayRepresentation: DisplayRepresentation {
        AtlasWorkoutStyle.caseDisplayRepresentations[workoutStyle]
            ?? DisplayRepresentation(title: "Workout")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        AppDeepLinkRouter.shared.start(.startWorkout(type: workoutStyle.atlasType))
        return .result()
    }
}
