import AppIntents

struct LastWorkoutIntent: AppIntent {
    static let title: LocalizedStringResource = "Last Workout"
    static let description = IntentDescription("Shows your most recently logged Atlas workout and its top sets.")

    static var parameterSummary: some ParameterSummary {
        Summary("Show my last workout")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let userId = UUID(uuidString: SupabaseService.shared.currentUserId) else {
            return .result(value: Optional<WorkoutEntity>.none, dialog: "Open Atlas to sign in first.")
        }
        let found = try await EntityLookup.load {
            try await Self.lastWorkout(saved: WidgetSnapshotStore.load(for: userId)?.lastWorkout) {
                try await WidgetSnapshotBuilder.shared.loadLastWorkout(userId: userId)
            }
        }
        guard let workout = found else {
            return .result(
                value: Optional<WorkoutEntity>.none,
                dialog: "I couldn't find a completed Atlas workout yet."
            )
        }

        let entity = Self.entity(for: workout)
        return .result(
            value: Optional(entity),
            dialog: IntentDialog(stringLiteral: Self.dialog(for: workout, voiceOnly: isVoiceOnly))
        )
    }

    /// Voice-only playback (AirPods, HomePod, CarPlay) has no screen to fall back on, so the
    /// answer has to carry the detail itself. iOS 27+ only; older systems get the fuller form.
    private var isVoiceOnly: Bool {
        guard #available(iOS 27, *) else { return true }
        return systemContext.isVoiceOnly
    }

    /// The saved copy only stands in for a failed read. When the server has no workout, there is none.
    static func lastWorkout(
        saved: LastWorkoutInfo?, live: () async throws -> LastWorkoutInfo?
    ) async throws -> LastWorkoutInfo? {
        do { return try await live() } catch {
            guard let saved else { throw error }
            return saved
        }
    }

    static func entity(for workout: LastWorkoutInfo) -> WorkoutEntity {
        WorkoutEntity(
            id: workout.id ?? UUID(),
            title: workout.title,
            workoutType: workout.workoutType,
            date: workout.endedAt,
            durationSeconds: (workout.durationMin ?? 0) * 60,
            // The widget snapshot only retains a top set per exercise, so the cold-start
            // fallback repeats it across the set count rather than inventing per-set values.
            exercises: workout.exercises.map { exercise in
                WorkoutEntity.ExerciseDetail(
                    name: exercise.name,
                    sets: Array(
                        repeating: WorkoutEntity.SetDetail(
                            weightLb: exercise.topWeightLb,
                            reps: exercise.topReps
                        ),
                        count: max(0, exercise.sets)
                    )
                )
            },
            totalSets: workout.exercises.reduce(0) { $0 + $1.sets },
            totalVolumeLb: workout.exercises.reduce(0) { partial, exercise in
                partial + (exercise.topWeightLb ?? 0) * Double(exercise.topReps ?? 0) * Double(exercise.sets)
            }
        )
    }

    @MainActor
    static func dialog(for workout: LastWorkoutInfo, voiceOnly: Bool) -> String {
        let relative = workout.endedAt.formatted(.relative(presentation: .named))
        let exerciseCount = workout.exercises.count
        let setCount = workout.exercises.reduce(0) { $0 + $1.sets }
        var response = "Your last workout was \(workout.title) \(relative)"
        if exerciseCount > 0 {
            response += " — \(exerciseCount) exercise\(exerciseCount == 1 ? "" : "s"), \(setCount) set\(setCount == 1 ? "" : "s")."
        } else {
            response += "."
        }

        // The top set is the part worth hearing when there's no screen to glance at.
        guard voiceOnly else { return response }

        if let top = workout.exercises
            .filter({ $0.topWeightLb != nil || $0.topReps != nil })
            .max(by: { ($0.topWeightLb ?? 0) < ($1.topWeightLb ?? 0) }) {
            let weight = top.topWeightLb.map(UserPreferences.shared.displayWeight)
            let reps = top.topReps.map(String.init)
            let detail = [weight, reps.map { "× \($0)" }].compactMap { $0 }.joined(separator: " ")
            response += " Top set: \(top.name)\(detail.isEmpty ? "" : " \(detail)")."
        }
        return response
    }
}
