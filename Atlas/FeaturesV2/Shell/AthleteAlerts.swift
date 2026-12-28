import SwiftUI

enum AthleteAlerts {
    static let topics: [(AlertPlan.Topic, String, String)] = [
        (.morningBrief, "Morning review", "After you wake up"),
        (.bedtime, "Bedtime", "Before your planned bedtime"),
        (.goalStep, "Goal steps", "Before the next step of your goal, once a day at most"),
        (.goalMark, "Goal milestones", "The morning after your body reached a mark"),
        (.loadChange, "Training load", "When your week is heavier than usual"),
        (.projectReset, "Climbing projects", "Before the gym takes down a project"),
        (.raceCountdown, "Race reminders", "In the two weeks before a race"),
        (.retest, "Retest", "When a strength or swim test is due"),
        (.restOver, "Rest timer", "When your rest ends"),
        (.hangTimer, "Hang timer", "Before each hang")
    ]

    @MainActor static func words(_ item: AlertPlan.Item) -> AlertScheduler.Words? {
        switch item.topic {
        case .morningBrief: .init(title: "Your morning review", body: "Check last night’s sleep and today’s training.")
        case .bedtime: .init(title: "Bedtime is coming up", body: "Check your wake time for tomorrow.")
        case .loadChange: .init(title: "Review your training", body: "Compare this week with your usual routine.")
        case .projectReset: .init(title: "The wall changes soon", body: "Check the reset date for your climbing project.")
        case .raceCountdown: .init(title: "Race day is coming up", body: "Review your race checklist.")
        case .retest: .init(title: "Time to retest?", body: "Check when you last tested and plan the next one.")
        case .goalStep: step(item)
        case .goalMark: .init(title: "Your goal reached a milestone", body: "Open Atlas to see what changed since you started.")
        default: nil
        }
    }

    /// Names the step. A bedtime comes with the item itself, a session from the plan of that day.
    @MainActor private static func step(_ item: AlertPlan.Item) -> AlertScheduler.Words {
        let stores = AthleteSession.shared.stores, plan = stores?.goals.plans.first { item.id.hasPrefix($0.id.uuidString.lowercased()) }
        guard let stores, let plan, let step = plan.todayStep else { return .init(title: "Your next step", body: "Open Atlas to see what your goal asks for today.") }
        if case .night = step.picture { return .init(title: "Time to wind down", body: item.expiresAt.map { "Tonight’s step is to be in bed by \(Words.time($0))." } ?? "Tonight’s step is an earlier night.") }
        return .init(title: "Today’s step", body: "\(GoalWords.headline(step, plan: plan, stores: stores)).")
    }
}

struct ReminderTopics: View {
    let stores: AthleteStores
    @State private var revision = 0

    var body: some View {
        Section {
            ForEach(AthleteAlerts.topics, id: \.0) { topic, title, detail in
                SettingToggle(title, detail: detail, isOn: Binding(get: { !stores.today.off.contains(topic) }, set: { enabled in
                    stores.today.set(topic, on: enabled)
                    HapticPlayer.shared.play(.tick)
                    revision += 1
                }))
            }
        } header: { Text("From your plan") } footer: { Text("Atlas schedules up to four of these reminders a day. Timers still run during workouts and silent hours.") }
        .task(id: revision) {
            guard revision > 0 else { return }
            await AlertScheduler(account: stores.account).schedule(stores.today, inSession: WorkoutSessionManager.shared.isSessionActive || ClimbingSessionManager.shared.isSessionActive, words: AthleteAlerts.words)
        }
    }
}
