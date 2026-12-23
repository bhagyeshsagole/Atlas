import AppIntents

struct WorkoutCompletedDonationIntent: AppIntent {
    static let title: LocalizedStringResource = "Completed Workout"
    static let description = IntentDescription("Records that a workout was completed in Atlas.")
    static var isDiscoverable: Bool { false }

    @Parameter(title: "Workout")
    var workout: WorkoutEntity

    init() {}

    init(workout: WorkoutEntity) {
        self.workout = workout
    }

    func perform() async throws -> some IntentResult {
        .result()
    }
}

@MainActor
enum AtlasIntentDonations {
    static func donateMeal(description: String) async {
        let trimmed = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        _ = try? await IntentDonationManager.shared.donate(
            intent: LogMealIntent(mealDescription: trimmed)
        )
    }

    static func donateCompletedWorkout(id: UUID) async {
        guard let workout = try? await WorkoutEntityQuery().entities(for: [id]).first else { return }
        _ = try? await IntentDonationManager.shared.donate(
            intent: WorkoutCompletedDonationIntent(workout: workout)
        )
    }

    /// Donated meals and workouts are suggested by the system, so they leave with the account.
    static func deleteAll() async {
        _ = try? await IntentDonationManager.shared.deleteDonations(matching: .intentType(LogMealIntent.self))
        _ = try? await IntentDonationManager.shared.deleteDonations(matching: .intentType(WorkoutCompletedDonationIntent.self))
    }
}
