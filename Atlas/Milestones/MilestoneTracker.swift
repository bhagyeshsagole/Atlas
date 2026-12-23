import Foundation
import Observation

// MARK: - MilestoneTracker
//
// Owns cumulative counters and unlock state for milestones, persisted in
// app-local UserDefaults (matches Atlas's existing UserDefaults.standard use —
// see privacy manifest T1). Each event method increments a counter, checks the
// relevant catalog, and returns the single milestone worth celebrating (nil if
// nothing new crossed). Unlock-once: a milestone never celebrates twice.

@MainActor
@Observable
final class MilestoneTracker {

    static let shared = MilestoneTracker()

    private struct Persisted: Codable {
        var unlockedIDs: Set<String> = []
        var workoutCount: Int = 0
        var prCount: Int = 0
        var bestStreakWeeks: Int = 0
        var didSeedWorkoutBaseline: Bool = false
    }

    private var data: Persisted
    private let defaults: UserDefaults
    private let storeKey: String

    init(defaults: UserDefaults = .standard, storeKey: String = "milestones.state.v1") {
        self.defaults = defaults
        self.storeKey = storeKey
        if let raw = defaults.data(forKey: storeKey),
           let decoded = try? JSONDecoder().decode(Persisted.self, from: raw) {
            data = decoded
        } else {
            data = Persisted()
        }
    }

    // MARK: - Events

    /// Call after a workout is saved. Returns a milestone to celebrate, if one
    /// was just crossed.
    @discardableResult
    func recordWorkoutCompleted() -> Milestone? {
        data.workoutCount += 1
        return unlock(catalog: Milestone.workoutMilestones, value: data.workoutCount)
    }

    /// Call with the number of PRs hit in a session (0 is a no-op).
    @discardableResult
    func recordPRHits(_ count: Int) -> Milestone? {
        guard count > 0 else { return nil }
        data.prCount += count
        return unlock(catalog: Milestone.prMilestones, value: data.prCount)
    }

    /// Call with the current week-based streak. Only new highs are considered,
    /// so a streak that stays flat or drops never re-celebrates.
    @discardableResult
    func updateStreak(weeks: Int) -> Milestone? {
        guard weeks > data.bestStreakWeeks else { return nil }
        data.bestStreakWeeks = weeks
        return unlock(catalog: Milestone.streakMilestones, value: weeks)
    }

    /// One-time baseline so an existing user with history isn't retroactively
    /// congratulated for "First Rep". Marks already-earned workout milestones as
    /// unlocked silently; future workouts then celebrate the correct next tier.
    func seedWorkoutBaseline(totalWorkouts: Int) {
        guard !data.didSeedWorkoutBaseline else { return }
        data.didSeedWorkoutBaseline = true
        if totalWorkouts > data.workoutCount {
            data.workoutCount = totalWorkouts
            for milestone in Milestone.workoutMilestones where milestone.threshold <= totalWorkouts {
                data.unlockedIDs.insert(milestone.id)
            }
        }
        save()
    }

    // MARK: - Debug / reset

    /// Clears all milestone progress. Used by the DEBUG menu and account reset.
    func resetAll() {
        data = Persisted()
        save()
    }

    var unlockedCount: Int { data.unlockedIDs.count }
    var totalCount: Int { Milestone.catalog.count }
    var workoutCount: Int { data.workoutCount }
    var prCount: Int { data.prCount }
    var bestStreakWeeks: Int { data.bestStreakWeeks }

    // MARK: - Private

    private func unlock(catalog: [Milestone], value: Int) -> Milestone? {
        let newly = MilestoneEvaluator.newlyUnlocked(
            catalog: catalog,
            value: value,
            alreadyUnlocked: data.unlockedIDs
        )
        for milestone in newly {
            data.unlockedIDs.insert(milestone.id)
        }
        save()
        return MilestoneEvaluator.mostSignificant(newly)
    }

    private func save() {
        guard let raw = try? JSONEncoder().encode(data) else { return }
        defaults.set(raw, forKey: storeKey)
    }
}
