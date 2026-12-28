import SwiftUI
import WidgetKit

/// How is this week going? Two rows of seven days, then the averages.
struct WeekGlance: View {
    let snapshot: WidgetSnapshot
    let now: Date
    let size: GlanceSize
    @Environment(\.glance) private var style

    private var week: HealthWeekly? { snapshot.weeklyHealth }
    private var workoutDays: Int { snapshot.last7Days.filter { !$0.workoutTypes.isEmpty }.count }
    private var goalDays: Int { snapshot.nutrition7d.filter { $0.status == "green" }.count }
    private var loggedDays: Int { snapshot.nutrition7d.filter { $0.calories > 0 }.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Spacer(minLength: size == .medium ? 4 : 10)
            rows
            Spacer(minLength: size == .medium ? 4 : 10)
            figures
            if size != .medium {
                GlanceRule().padding(.vertical, 9)
                workouts
            }
            if size == .tall {
                GlanceRule().padding(.vertical, 9)
                averages
                GlanceRule().padding(.vertical, 9)
                Link(destination: GlanceLink.url("stats")) { Text(summary).font(.subheadline).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
            }
        }
        .padding(size == .medium ? 14 : 18)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 8) {
            Link(destination: GlanceLink.url("profile")) { GlanceRing(size: 16) }
            TrainingGlanceView(glance: snapshot.athlete, date: now, size: size == .tall ? .extended : .week)
            if let weeks = snapshot.streak(at: now), weeks > 0 {
                Link(destination: GlanceLink.url("stats")) { Text("\(weeks) wk").font(.caption.monospacedDigit()).foregroundStyle(style.soft).accessibilityLabel(GlanceWords.count(weeks, "week in a row", "weeks in a row")) }
            }
        }
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: size == .medium ? 7 : 12) {
            line("Training", .training, true)
            line("Food", .food, false)
        }
    }

    /// The name stands beside the week where it is low, and above it where there is room.
    @ViewBuilder private func line(_ name: String, _ kind: GlanceWeek.Kind, _ letters: Bool) -> some View {
        let label = Text(name).font(.caption2).foregroundStyle(style.soft)
        if size == .medium {
            HStack(alignment: .bottom, spacing: 6) {
                label.frame(width: 48, height: 17, alignment: .leading)
                GlanceWeek(kind: kind, days: snapshot.last7Days, now: now, size: 17, showsLetters: letters)
            }
        } else {
            VStack(alignment: .leading, spacing: 4) {
                label
                GlanceWeek(kind: kind, days: snapshot.last7Days, now: now, size: size == .large ? 32 : 40, showsLetters: letters)
            }
        }
    }

    private var figures: some View {
        HStack(alignment: .bottom, spacing: 6) {
            Link(destination: GlanceLink.url("stats/sleep")) { GlanceFigure(label: "Average sleep", value: week?.averageSleepHours.map(GlanceWords.hours)) }
            Link(destination: GlanceLink.url("nutrition")) { GlanceFigure(label: "Average kcal", value: week?.averageCalories.map { $0.formatted() }) }
            Link(destination: GlanceLink.url("history")) { GlanceFigure(label: week?.workoutCount == 1 ? "Workout" : "Workouts", value: week.map { "\($0.workoutCount)" }) }
            Link(destination: GlanceLink.url("history")) { GlanceFigure(label: "Active", value: week.map { GlanceWords.minutes($0.activeMinutes) }) }
        }
    }

    @ViewBuilder private var workouts: some View {
        let recent = (snapshot.recentWorkouts ?? []).prefix(size == .tall ? 3 : 2)
        if recent.isEmpty {
            Link(destination: GlanceLink.url("workout/start?type=lift")) { GlanceRow(role: .training, symbol: "dumbbell", title: "Start the first workout of this week") }
        } else {
            VStack(spacing: 8) {
                ForEach(recent) { workout in
                    Link(destination: GlanceLink.workout(workout.id)) {
                        GlanceRow(role: .training, symbol: GlanceSport.symbol(workout.workoutType), title: workout.title, detail: GlanceWords.day(workout.startedAt, now: now), value: workout.durationMin.map(GlanceWords.minutes))
                    }
                }
            }
        }
    }

    private var averages: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                GlanceFigure(label: "Average HRV", value: week?.averageHRVMs.map { "\(Int($0.rounded()))" }, unit: "ms")
                GlanceFigure(label: "Average pulse", value: week?.averageRHRBpm.map { "\(Int($0.rounded()))" })
                GlanceFigure(label: "Average protein", value: week?.averageProteinG.map(GlanceWords.grams), unit: "g")
            }
            HStack(spacing: 6) {
                GlanceFigure(label: "Training days", value: "\(workoutDays)")
                GlanceFigure(label: "Days with food", value: "\(loggedDays)")
                GlanceFigure(label: "Days in range", value: snapshot.nutrition7d.contains { $0.calorieGoal > 0 } ? "\(goalDays)" : nil)
            }
        }
    }

    private var summary: String {
        if workoutDays >= 4 { return "You trained on \(workoutDays) days this week." }
        if goalDays >= 4 { return "Energy and protein were in range on \(goalDays) days." }
        if workoutDays == 0 && loggedDays == 0 { return "Nothing logged this week yet." }
        return "\(GlanceWords.count(workoutDays, "training day", "training days")) and \(GlanceWords.count(loggedDays, "day", "days")) with food so far."
    }
}
