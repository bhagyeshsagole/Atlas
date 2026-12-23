import ActivityKit
import OSLog
import UIKit

/// Atlas runs one session at a time, a workout or a climb.
@MainActor
enum ActiveSession {
    /// Shows the running session. False when nothing is running.
    static func resume() -> Bool {
        if WorkoutSessionManager.shared.isSessionActive {
            WorkoutSessionManager.shared.resume()
        } else if ClimbingSessionManager.shared.isSessionActive {
            ClimbingSessionManager.shared.resume()
        } else {
            return false
        }
        return true
    }
}

/// Keeps one Live Activity in step with one session, including after a restart.
@MainActor
final class SessionActivity {
    typealias State = WorkoutActivityAttributes.ContentState

    private let climbs: Bool
    /// After this long the session needs the athlete's answer to resume, so the card is marked stale.
    private let lifetime: TimeInterval
    private var id: String?
    private var shown: State?
    private var retryAfter: Date?
    /// Updates run one after another, so an older state can't land last.
    private var work: Task<Void, Never>?

    init(climbs: Bool, lifetime: TimeInterval) {
        self.climbs = climbs
        self.lifetime = lifetime
    }

    /// Safe to call on every tick. It only talks to the system when what the card shows has changed.
    func show(_ state: State, name: String, startedAt: Date, now: Date = .now) {
        guard state != shown || id == nil else { return }
        let expiry = startedAt.addingTimeInterval(lifetime)
        let content = ActivityContent(state: state, staleDate: expiry > now ? expiry : nil)
        if id == nil { id = adopt(startedAt: startedAt) }
        if let id {
            shown = state
            update(id, content)
            return
        }
        // The system refuses a new activity in the background, and may refuse one for other reasons.
        guard ActivityAuthorizationInfo().areActivitiesEnabled, UIApplication.shared.applicationState == .active,
              retryAfter.map({ now >= $0 }) ?? true else { return }
        do {
            let attributes = WorkoutActivityAttributes(workoutName: name, startTime: startedAt)
            id = try Activity.request(attributes: attributes, content: content, pushType: nil).id
            shown = state
        } catch {
            retryAfter = now.addingTimeInterval(60)
            AppLogger.workout.error("[Activity] Live Activity did not start: \(error)")
        }
    }

    /// Also ends cards that an earlier launch left behind.
    func end() {
        id = nil
        shown = nil
        retryAfter = nil
        finish(matching.map(\.id))
    }

    /// Takes over the card this session already has, and ends any other one of its kind.
    private func adopt(startedAt: Date) -> String? {
        let own = matching.first { abs($0.attributes.startTime.timeIntervalSince(startedAt)) < 1 }?.id
        finish(matching.map(\.id).filter { $0 != own })
        return own
    }

    private var matching: [Activity<WorkoutActivityAttributes>] {
        Activity<WorkoutActivityAttributes>.activities.filter {
            ($0.content.state.activityKind == "climb") == climbs && [.active, .stale].contains($0.activityState)
        }
    }

    /// Activities can't cross actors, so the detached work looks each one up by its ID.
    private func update(_ id: String, _ content: ActivityContent<State>) {
        let earlier = work
        work = Task.detached {
            await earlier?.value
            await Activity<WorkoutActivityAttributes>.activities.first { $0.id == id }?.update(content)
        }
    }

    private func finish(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        let earlier = work
        work = Task.detached {
            await earlier?.value
            for activity in Activity<WorkoutActivityAttributes>.activities where ids.contains(activity.id) {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }
}
