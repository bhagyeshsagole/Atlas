import Foundation

// MARK: - Start

extension WorkoutLoggerService {
    /// Adds the exercises the athlete described or accepted from the assistant. Missing ones join the library first.
    /// It throws before anything is added, so a session never starts with half of them.
    /// A stretch gets its holds. A lift starts without sets, because a planned set would count as done.
    func add(_ described: [ParsedExercise], for account: UUID) async throws {
        let named = described.filter { !$0.name.trimmed.isEmpty }
        let found = try await ExerciseLibrary(account: account, client: supabase).exercises(for: named.map {
            .init(name: $0.name, muscle: $0.muscleGroup)
        })
        var added: [UUID] = []
        for (description, exercise) in zip(named, found) where !exercises.contains(where: { $0.exercise.id == exercise.id }) {
            let holds = workoutType == "stretch" ? description.sets.map { set in
                LoggedSet(id: UUID(), weightText: "", repsText: String(set.holdDurationSeconds ?? HoldTimer.standard), isWarmup: false, isEachHand: false)
            } : []
            exercises.append(LoggedExercise(exercise: exercise, prefillSets: holds))
            added.append(exercise.id)
        }
        saveSnapshot()
        await ExerciseService.shared.adopt(found)
        await prefetchExerciseHistory(userId: account, exerciseIds: added)
    }
}

// MARK: - Finish

extension WorkoutLoggerService {
    struct Finished: Equatable {
        let id: UUID
        /// The milestone to celebrate. One for records comes before one for the number of workouts.
        let milestone: Milestone?
        /// Exercises with a new best weight. `prHits` has the weights.
        let records: Int
    }

    /// Saves the session and then counts it once, however often the screen asks. When it throws, nothing was counted
    /// and the same call tries again without saving a set twice.
    /// The scorecard and the coaching notes follow on `scorecardService` after it returns.
    func finish(
        for account: UUID, milestones: MilestoneTracker = .shared, reviews: ReviewPromptManager = .shared,
        donate: @escaping @MainActor (UUID) async -> Void = { await AtlasIntentDonations.donateCompletedWorkout(id: $0) }
    ) async throws -> Finished {
        if let finished { return finished }
        recordHolds()
        let id = try await saveWorkout(userId: account)
        if let finished { return finished }
        let workout = milestones.recordWorkoutCompleted()
        let record = milestones.recordPRHits(prHits.count)
        let result = Finished(id: id, milestone: record ?? workout, records: prHits.count)
        finished = result
        reviews.record(.workoutCompleted)
        if !prHits.isEmpty { reviews.record(.personalRecord) }
        Task {
            await donate(id)
            await scorecardService.calculate(for: self, workoutId: id, userId: account)
        }
        Task { await scorecardService.fetchCoachingInsights(for: self, userId: account) }
        return result
    }

    /// Saves a run on this device first, so it also works without a connection, and counts it once.
    func finishRun(at end: Date, meters: Double?, in stores: AthleteStores, milestones: MilestoneTracker = .shared, reviews: ReviewPromptManager = .shared) throws -> Finished {
        if let finished { return finished }
        let seconds = max(0, Int(end.timeIntervalSince(startedAt)))
        var session = FinishedSession(id: sessionEntityId, discipline: .running, title: sessionName, start: startedAt, end: end, seconds: seconds)
        session.meters = meters
        try stores.history.save(session)
        markSaved(seconds: seconds)
        let result = Finished(id: session.id, milestone: milestones.recordWorkoutCompleted(), records: 0)
        finished = result
        reviews.record(.workoutCompleted)
        return result
    }
}
