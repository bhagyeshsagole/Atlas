import AppIntents

struct AtlasShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: LastWorkoutIntent(),
            phrases: [
                "When was my last workout in \(.applicationName)",
                "What was my last workout in \(.applicationName)",
                "What did I train last in \(.applicationName)",
                "Show my last workout in \(.applicationName)",
                "Last session in \(.applicationName)",
                "Recent workout in \(.applicationName)",
                "Tell me my last workout in \(.applicationName)",
                "Open my latest workout in \(.applicationName)"
            ],
            shortTitle: "Last Workout",
            systemImageName: "dumbbell.fill"
        )
        AppShortcut(
            intent: ExerciseHistoryIntent(),
            phrases: [
                "Show my last \(\.$exercise) in \(.applicationName)",
                "When did I last do \(\.$exercise) in \(.applicationName)",
                "My recent \(\.$exercise) in \(.applicationName)",
                "Last sets for \(\.$exercise) in \(.applicationName)",
                "What did I lift for \(\.$exercise) in \(.applicationName)",
                "Find \(\.$exercise) history in \(.applicationName)",
                "Show \(\.$exercise) history in \(.applicationName)",
                "Latest \(\.$exercise) session in \(.applicationName)",
                // NOTE: a phrase may carry only ONE intent parameter, so there is no
                // "my \(exercise) on \(date)" variant. The date is reachable from the
                // Shortcuts app and from Siri's follow-up prompt instead.
                "How was my \(\.$exercise) in \(.applicationName)"
            ],
            shortTitle: "Exercise History",
            systemImageName: "clock.arrow.circlepath"
        )
        AppShortcut(
            intent: ExerciseBestIntent(),
            phrases: [
                "Show my best \(\.$exercise) in \(.applicationName)",
                "What is my strongest \(\.$exercise) in \(.applicationName)",
                "Find my top \(\.$exercise) in \(.applicationName)",
                "My heaviest \(\.$exercise) in \(.applicationName)",
                "Show my \(\.$exercise) personal best in \(.applicationName)",
                "How strong is my \(\.$exercise) in \(.applicationName)",
                "Best set for \(\.$exercise) in \(.applicationName)",
                "Top set for \(\.$exercise) in \(.applicationName)"
            ],
            shortTitle: "Best Set",
            systemImageName: "trophy.fill"
        )
        AppShortcut(
            intent: NutritionTodayIntent(),
            phrases: [
                "How many calories do I have left in \(.applicationName)",
                "What are my macros in \(.applicationName)",
                "Show today's nutrition in \(.applicationName)",
                "Calories remaining in \(.applicationName)",
                "Protein remaining in \(.applicationName)",
                "Fiber remaining in \(.applicationName)",
                "How is my nutrition today in \(.applicationName)",
                "Today's macros in \(.applicationName)"
            ],
            shortTitle: "Nutrition Today",
            systemImageName: "chart.pie.fill"
        )
        AppShortcut(
            intent: LastMealIntent(),
            phrases: [
                "What was my last meal in \(.applicationName)",
                "What did I eat in \(.applicationName)",
                "Show my last meal in \(.applicationName)",
                "Recent food in \(.applicationName)",
                "My latest meal in \(.applicationName)",
                "Last food log in \(.applicationName)",
                "Tell me my last meal in \(.applicationName)",
                "Open my recent meal in \(.applicationName)"
            ],
            shortTitle: "Last Meal",
            systemImageName: "fork.knife"
        )
        AppShortcut(
            intent: LogMealIntent(),
            phrases: [
                "Log a meal in \(.applicationName)",
                "Add a meal to \(.applicationName)",
                "Log food in \(.applicationName)",
                "Add to my food log in \(.applicationName)",
                "Track a meal in \(.applicationName)",
                "Record food in \(.applicationName)",
                "I ate something in \(.applicationName)",
                "Start a meal log in \(.applicationName)"
            ],
            shortTitle: "Log Meal",
            systemImageName: "fork.knife.circle.fill"
        )
        AppShortcut(
            intent: LogMacrosIntent(),
            phrases: [
                "Log macros in \(.applicationName)",
                "Add calories in \(.applicationName)",
                "Add protein in \(.applicationName)",
                "Quick log in \(.applicationName)",
                "Track macros in \(.applicationName)",
                "Record calories in \(.applicationName)",
                "Record protein in \(.applicationName)",
                "Quick macro log in \(.applicationName)"
            ],
            shortTitle: "Log Macros",
            systemImageName: "flame.fill"
        )
        AppShortcut(
            intent: LogMealPhotoIntent(),
            phrases: [
                "Log a meal photo in \(.applicationName)",
                "Scan my meal in \(.applicationName)",
                "Log food from a photo in \(.applicationName)",
                "Snap a meal in \(.applicationName)",
                "Log a photo of my food in \(.applicationName)",
                "Scan a plate in \(.applicationName)",
                "Photo log a meal in \(.applicationName)",
                "Log my plate in \(.applicationName)"
            ],
            shortTitle: "Log Meal Photo",
            systemImageName: "camera.fill"
        )
        // StartAtlasWorkoutIntent adopts the system Start Workout intent, so Siri can also
        // route "start a run" here with no app name. These phrases only add the explicit,
        // discoverable form on top of that.
        AppShortcut(
            intent: StartAtlasWorkoutIntent(),
            phrases: [
                "Start a workout in \(.applicationName)",
                "Start a \(\.$workoutStyle) workout in \(.applicationName)",
                "Begin a workout in \(.applicationName)",
                "Start training in \(.applicationName)",
                "Start a \(\.$workoutStyle) session in \(.applicationName)",
                "New workout in \(.applicationName)",
                "Log a workout in \(.applicationName)",
                "Begin \(\.$workoutStyle) in \(.applicationName)"
            ],
            shortTitle: "Start Workout",
            systemImageName: "figure.run"
        )
        AppShortcut(
            intent: ClimbingSummaryIntent(),
            phrases: [
                "What's my hardest climb in \(.applicationName)",
                "What's my highest grade in \(.applicationName)",
                "Hardest send in \(.applicationName)",
                "How many \(\.$grade) have I climbed in \(.applicationName)",
                "How many \(\.$grade) did I send in \(.applicationName)",
                "Count my \(\.$grade) climbs in \(.applicationName)",
                "My climbing summary in \(.applicationName)",
                "How's my climbing in \(.applicationName)"
            ],
            shortTitle: "Climbing Summary",
            systemImageName: "figure.climbing"
        )
    }

    static var shortcutTileColor: ShortcutTileColor { .grayGreen }
}
