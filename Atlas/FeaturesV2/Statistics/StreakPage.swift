import SwiftUI

/// Weeks in a row with a workout, and the last 13 months.
struct StreakDetailScreen: View {
    let vm: ProgressViewModel
    @State private var chosen: Int?

    var body: some View {
        let streak = WeekStreak(vm.workouts.map(\.startedAt)), weeks = weeks()
        AtlasPage {
            let isRead = !vm.workouts.isEmpty || !vm.isLoading && !vm.loadFailed
            PageLead(picture: .weeks(weeks, palette: Look.shared.palette), meaning: "Workouts in each of the last \(weeks.count) weeks", figure: isRead ? streak.weeks.formatted() : nil, note: streak.weeks == 1 ? "week in a row" : "weeks in a row", sentence: isRead ? sentence(streak) : vm.loadFailed ? "Your workouts didn’t load. Pull down on Progress to try again." : "Reading your workouts")
            if streak.weeks > 0 {
                Facts([.init("Since", streak.since?.formatted(.dateTime.month(.abbreviated).day().year())), .init("Workouts", streak.entries.formatted()), .init("Most in a week", streak.bestWeek.formatted()), .init("Each week", Words.tenth(streak.perWeek))])
            }
            if isRead {
            AtlasSection("Month by month") {
                VStack(spacing: 0) {
                    ForEach(months(), id: \.start) { month in
                        AtlasRow(month.start.formatted(.dateTime.month(.wide).year()), detail: month.kinds, value: month.total == 0 ? "None" : month.total.formatted()) {
                            DotPicture.Still(picture: .bar(Double(month.total) / Double(month.most), .training, dots: 10, rows: 2, palette: Look.shared.palette), use: DisplayUse.now(false)).frame(width: 74).accessibilityHidden(true)
                        }
                    }
                }
            }
            }
        }
        .navigationTitle("Weeks in a row").navigationBarTitleDisplayMode(.inline)
    }

    private func sentence(_ streak: WeekStreak) -> String {
        if streak.weeks > 0 { return "Every week since \(streak.since?.formatted(.dateTime.month(.wide).day()) ?? "then") has a workout." }
        return streak.weeksToContinue > 0 ? "One workout this week keeps your \(streak.weeksToContinue) weeks going." : "One workout this week starts a new row."
    }

    /// The last 14 weeks, the newest one last.
    private func weeks() -> [Int] {
        let calendar = Calendar.current, now = calendar.mondayWeek(of: .now)?.start ?? .now
        let counts = Dictionary(grouping: vm.workouts) { calendar.mondayWeek(of: $0.startedAt)?.start ?? $0.startedAt }.mapValues(\.count)
        return (0..<14).reversed().map { back in calendar.date(byAdding: .day, value: -7 * back, to: now).flatMap { counts[$0] } ?? 0 }
    }

    private struct Month { let start: Date, total: Int, kinds: String?; var most = 1 }

    private func months() -> [Month] {
        let calendar = Calendar.current
        let groups = Dictionary(grouping: vm.workouts) { calendar.dateInterval(of: .month, for: $0.startedAt)?.start ?? $0.startedAt }
        let now = calendar.dateInterval(of: .month, for: .now)?.start ?? .now
        let rows = (0..<13).compactMap { back -> Month? in
            guard let start = calendar.date(byAdding: .month, value: -back, to: now) else { return nil }
            let found = groups[start] ?? [], lifts = found.filter { $0.workoutType == "lift" }.count, runs = found.filter { $0.workoutType == "run" }.count
            let kinds = [lifts > 0 ? TrendWords.count(lifts, "lift", "lifts") : nil, runs > 0 ? TrendWords.count(runs, "run", "runs") : nil].compactMap(\.self).joined(separator: ", ")
            return Month(start: start, total: found.count, kinds: kinds.isEmpty ? nil : kinds)
        }
        let most = max(rows.map(\.total).max() ?? 1, 1)
        return rows.map { var row = $0; row.most = most; return row }
    }
}
