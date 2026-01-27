import Foundation
import Combine

@MainActor
final class StatsStore: ObservableObject {
    @Published var selectedRange: StatsLens = .week {
        didSet {
            if selectedRange != oldValue {
                recompute(for: selectedRange)
            }
        }
    }
    @Published private(set) var metricsByRange: [StatsLens: StatsMetrics] = [:]
    @Published private(set) var sessionCounts: [StatsLens: Int] = [:]
    @Published private(set) var week: StatsMetrics = .empty(.week)
    @Published private(set) var month: StatsMetrics = .empty(.month)
    @Published private(set) var all: StatsMetrics = .empty(.all)

    private var latestSessions: [WorkoutSession] = []

    func metrics(for lens: StatsLens) -> StatsMetrics {
        metricsByRange[lens] ?? StatsMetrics.empty(lens)
    }

    func setMetrics(_ metrics: StatsMetrics) {
        switch metrics.lens {
        case .week: week = metrics
        case .month: month = metrics
        case .all: all = metrics
        }
        metricsByRange[metrics.lens] = metrics
    }

    func setRange(_ lens: StatsLens) {
        selectedRange = lens
        recompute(for: lens)
    }

    func updateSessions(_ sessions: [WorkoutSession]) {
        #if DEBUG
        let endedCount = sessions.filter { $0.endedAt != nil && $0.totalSets > 0 }.count
        print("[STATS] StatsStore.updateSessions total=\(sessions.count) ended=\(endedCount)")
        #endif
        latestSessions = sessions
        recomputeAll()
    }

    func recompute(for lens: StatsLens) {
        guard !latestSessions.isEmpty else {
            setMetrics(.empty(lens))
            sessionCounts[lens] = 0
            return
        }
        let now = Date()
        let (metrics, count) = computeMetrics(for: lens, sessions: latestSessions, now: now)
        setMetrics(metrics)
        sessionCounts[lens] = count
    }

    private func recomputeAll() {
        let now = Date()
        for lens in StatsLens.allCases {
            let (metrics, count) = computeMetrics(for: lens, sessions: latestSessions, now: now)
            setMetrics(metrics)
            sessionCounts[lens] = count
        }
    }

    private func computeMetrics(for lens: StatsLens, sessions: [WorkoutSession], now: Date) -> (StatsMetrics, Int) {
        let filtered = filter(sessions: sessions, for: lens, now: now)
        let workload = computeWorkload(from: filtered, lens: lens)
        let muscle = computeMuscleScores(for: lens, sessions: filtered)
        let coach = computeCoach(from: sessions, now: now)
        let metrics = StatsMetrics(lens: lens, muscle: muscle, workload: workload, coach: coach)
        return (metrics, filtered.count)
    }

    private func filter(sessions: [WorkoutSession], for lens: StatsLens, now: Date) -> [WorkoutSession] {
        let calendar = DateRanges.isoCalendar()
        return sessions.filter { session in
            guard session.isHidden == false else { return false }
            guard session.deletedAt == nil else { return false }
            guard let ended = session.endedAt, session.totalSets > 0 else { return false }
            switch lens {
            case .all:
                return true
            case .week:
                let range = DateRanges.weekRangeMonday(for: now, calendar: calendar)
                return range.contains(ended)
            case .month:
                if let interval = calendar.dateInterval(of: .month, for: now) {
                    return ended >= interval.start && ended <= interval.end
                }
                return true
            }
        }
    }

    private func computeWorkload(from sessions: [WorkoutSession], lens: StatsLens) -> WorkloadSummary {
        var volume: Double = 0
        var sets: Int = 0
        var reps: Int = 0
        var warmupSets: Int = 0
        var warmupVolume: Double = 0
        var workingSets: Int = 0
        var workingVolume: Double = 0

        for session in sessions {
            // Check if session has exercises with sets (full graph available)
            let hasFullGraph = session.exercises.contains { exercise in
                exercise.sets.contains { $0.deletedAt == nil }
            }

            if hasFullGraph {
                // Normal path: iterate exercises/sets for detailed stats
                for exercise in session.exercises {
                    for set in exercise.sets where set.deletedAt == nil {
                        let isWarmup = SetTag(rawValue: set.tagRaw) == .W
                        let setVolume = (set.weightKg ?? 0) * Double(set.reps)
                        if set.reps > 0 {
                            if isWarmup {
                                warmupSets += 1
                                warmupVolume += setVolume
                            } else {
                                workingSets += 1
                                workingVolume += setVolume
                            }
                            sets += 1
                            reps += set.reps
                            volume += setVolume
                        }
                    }
                }
            } else if session.totalSets > 0 {
                // FALLBACK: session exists but exercises/sets missing (partial sync)
                // Use session-level totals to avoid blank stats
                #if DEBUG
                print("[STATS][FALLBACK] session=\(session.id) using session-level totals: sets=\(session.totalSets) reps=\(session.totalReps) volumeKg=\(session.volumeKg)")
                #endif
                sets += session.totalSets
                reps += session.totalReps
                volume += session.volumeKg
                workingSets += session.totalSets  // Assume all working sets (conservative)
                workingVolume += session.volumeKg
            }
        }
        #if DEBUG
        print("[STATS] timeframe=\(lens.rawValue) total_sets=\(sets) warmup_sets=\(warmupSets) total_volume=\(Int(volume)) warmup_volume=\(Int(warmupVolume))")
        #endif
        return WorkloadSummary(volume: volume, sets: sets, reps: reps, warmupSets: warmupSets, warmupVolume: warmupVolume, workingSets: workingSets, workingVolume: workingVolume)
    }

    private func computeMuscleScores(for lens: StatsLens, sessions: [WorkoutSession]) -> [MuscleGroup: BucketScore] {
        MuscleCoverageScoring.computeBucketScores(sessions: sessions, range: lens)
    }

    private func computeCoach(from sessions: [WorkoutSession], now: Date) -> CoachSummary {
        let streak = streakCount(sessions: sessions, now: now)
        let next = "Keep going"
        let reason = streak > 0 ? "Streak \(streak) wks" : "Log 3 sessions this week"
        return CoachSummary(streakWeeks: streak, next: next, reason: reason)
    }

    private func streakCount(sessions: [WorkoutSession], now: Date) -> Int {
        let calendar = DateRanges.isoCalendar()
        var weekStart = DateRanges.startOfWeekMonday(for: now, calendar: calendar)
        var count = 0
        while true {
            let weekEnd = calendar.date(byAdding: .day, value: 7, to: weekStart) ?? weekStart
            let filtered = sessions.filter { session in
                guard let ended = session.endedAt, session.totalSets > 0 else { return false }
                return ended >= weekStart && ended < weekEnd
            }
            if filtered.count >= 3 {
                count += 1
                if let previousWeek = calendar.date(byAdding: .day, value: -7, to: weekStart) {
                    weekStart = previousWeek
                } else {
                    break
                }
            } else {
                break
            }
        }
        return count
    }

}
