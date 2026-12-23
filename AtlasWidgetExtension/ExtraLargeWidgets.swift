import AppIntents
import SwiftUI
import WidgetKit

// MARK: - iOS 27 Today configuration

@available(iOS 27.0, *)
struct TodayExtraLargeIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Today Extra Large"
    static let description = IntentDescription("Choose two workout groups to open from your Today widget.")

    @Parameter(title: "First Workout Group")
    var firstWorkoutGroup: WorkoutGroupEntity?

    @Parameter(title: "Second Workout Group")
    var secondWorkoutGroup: WorkoutGroupEntity?
}

@available(iOS 27.0, *)
struct TodayExtraLargeEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
    let firstWorkoutGroupID: String?
    let secondWorkoutGroupID: String?
}

@available(iOS 27.0, *)
struct TodayExtraLargeProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> TodayExtraLargeEntry {
        makeEntry(configuration: TodayExtraLargeIntent(), snapshot: .placeholder)
    }

    func snapshot(for configuration: TodayExtraLargeIntent, in context: Context) async -> TodayExtraLargeEntry {
        makeEntry(configuration: configuration, snapshot: WidgetSnapshotStore.load()?.on(.now) ?? .placeholder)
    }

    func timeline(for configuration: TodayExtraLargeIntent, in context: Context) async -> Timeline<TodayExtraLargeEntry> {
        SnapshotTimeline.make { makeEntry(configuration: configuration, date: $0, snapshot: $1) }
    }

    private func makeEntry(
        configuration: TodayExtraLargeIntent,
        date: Date = .now,
        snapshot: WidgetSnapshot?
    ) -> TodayExtraLargeEntry {
        TodayExtraLargeEntry(
            date: date,
            snapshot: snapshot,
            firstWorkoutGroupID: configuration.firstWorkoutGroup?.id,
            secondWorkoutGroupID: configuration.secondWorkoutGroup?.id
        )
    }
}

// MARK: - iOS 27 widgets

@available(iOS 27.0, *)
struct TodayExtraLargeWidget: Widget {
    let kind = "Atlas.Today.ExtraLargePortrait.v1"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: kind,
            intent: TodayExtraLargeIntent.self,
            provider: TodayExtraLargeProvider()
        ) { entry in
            TodayExtraLargeView(entry: entry)
                .containerBackground(for: .widget) { WidgetTheme.statsBackdrop }
        }
        .configurationDisplayName("Today · Extra Large")
        .description("Your recovery, food, latest activity, and two workout groups.")
        .supportedFamilies([.systemExtraLargePortrait])
        .contentMarginsDisabled()
    }
}

@available(iOS 27.0, *)
struct ThisWeekExtraLargeWidget: Widget {
    let kind = "Atlas.ThisWeek.ExtraLargePortrait.v1"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: AtlasSnapshotProvider()) { entry in
            ThisWeekExtraLargeView(snapshot: entry.snapshot)
                .containerBackground(for: .widget) { WidgetTheme.statsBackdrop }
        }
        .configurationDisplayName("This Week · Extra Large")
        .description("A full weekly report for training, recovery, and nutrition.")
        .supportedFamilies([.systemExtraLargePortrait])
        .contentMarginsDisabled()
    }
}

// MARK: - Today layout

@available(iOS 27.0, *)
private struct TodayExtraLargeView: View {
    let entry: TodayExtraLargeEntry

    private var snapshot: WidgetSnapshot? { entry.snapshot }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            XLTodayHeader(date: entry.date, streak: snapshot?.weeklyStreak ?? 0)

            HStack(spacing: 9) {
                XLMetricLink(
                    icon: "moon.zzz.fill", value: snapshot?.health?.sleepHours.map { String(format: "%.1f", $0) } ?? "—",
                    unit: "hours", label: "Sleep", destination: "atlas://stats/sleep"
                )
                XLMetricLink(
                    icon: "waveform.path.ecg", value: snapshot?.health?.hrvMs.map { "\(Int($0))" } ?? "—",
                    unit: "ms", label: "HRV", destination: "atlas://stats/hrv"
                )
                XLMetricLink(
                    icon: "heart.fill", value: snapshot?.health?.rhrBpm.map { "\(Int($0))" } ?? "—",
                    unit: "bpm", label: "Resting", destination: "atlas://stats/rhr"
                )
            }

            XLNutritionCard(day: snapshot?.nutritionToday)

            XLLogMealButton()

            HStack(spacing: 10) {
                XLRecentWorkoutCard(workout: snapshot?.lastWorkout)
                XLRecentMealCard(meal: snapshot?.lastMeal)
            }

            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .firstTextBaseline) {
                    Text("WORKOUT GROUPS")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .tracking(1.1)
                    Spacer()
                    Text("Choose in Edit Widget")
                        .font(.system(size: 9, weight: .medium, design: .rounded))
                }
                .foregroundStyle(WidgetTheme.warmGray)

                HStack(spacing: 9) {
                    XLWorkoutGroupButton(group: firstGroup, slot: 1)
                    XLWorkoutGroupButton(group: secondGroup, slot: 2)
                }
            }
        }
        .padding(18)
    }

    private var firstGroup: WidgetTemplateGroupInfo? {
        let groups = snapshot?.templateGroups ?? []
        if let id = entry.firstWorkoutGroupID,
           let selected = groups.first(where: { $0.id.uuidString.lowercased() == id }) {
            return selected
        }
        return groups.first
    }

    private var secondGroup: WidgetTemplateGroupInfo? {
        let groups = snapshot?.templateGroups ?? []
        if let id = entry.secondWorkoutGroupID,
           let selected = groups.first(where: { $0.id.uuidString.lowercased() == id }) {
            return selected
        }
        return groups.dropFirst().first ?? groups.first
    }
}

// MARK: - Weekly layout

@available(iOS 27.0, *)
private struct ThisWeekExtraLargeView: View {
    let snapshot: WidgetSnapshot?

    private var days: [DaySummary] { Array((snapshot?.last7Days ?? []).suffix(7)) }
    private var nutrition: [NutritionDay] { Array((snapshot?.nutrition7d ?? []).suffix(7)) }
    private var workoutDays: Int { days.filter { !$0.workoutTypes.isEmpty }.count }
    private var nutritionDays: Int { nutrition.filter { $0.calories > 0 }.count }
    private var goalDays: Int { nutrition.filter { $0.status == "green" }.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            XLHeader(title: "This week", subtitle: weekRange, streak: snapshot?.weeklyStreak ?? 0)

            HStack(spacing: 8) {
                XLReportHero(value: "\(snapshot?.weeklyHealth?.workoutCount ?? 0)", label: "workouts", icon: "dumbbell.fill")
                XLReportHero(value: activeTime, label: "active", icon: "timer")
                XLReportHero(value: "\(goalDays)/7", label: "goal days", icon: "target")
            }

            VStack(alignment: .leading, spacing: 9) {
                XLSectionLabel(title: "YOUR SEVEN DAYS", trailing: "\(workoutDays) training · \(nutritionDays) food logged")
                HStack(spacing: 6) {
                    ForEach(days) { day in
                        XLWeekDayCard(
                            day: day,
                            nutrition: nutrition.first { Calendar.current.isDate($0.date, inSameDayAs: day.date) }
                        )
                    }
                }
            }

            HStack(spacing: 9) {
                XLWeeklyRecoveryCard(weekly: snapshot?.weeklyHealth)
                XLWeeklyNutritionCard(weekly: snapshot?.weeklyHealth, days: nutrition)
            }

            VStack(alignment: .leading, spacing: 8) {
                XLSectionLabel(title: "RECENT TRAINING", trailing: trainingSummary)
                let workouts = Array((snapshot?.recentWorkouts ?? []).prefix(3))
                if workouts.isEmpty {
                    XLWeeklyEmptyRow()
                } else {
                    ForEach(workouts) { workout in
                        XLWeeklyWorkoutRow(workout: workout)
                    }
                }
            }

            XLWeeklyInsight(
                icon: insightIcon,
                title: insightTitle,
                detail: insightDetail
            )
        }
        .padding(18)
    }

    private var activeTime: String {
        let minutes = snapshot?.weeklyHealth?.activeMinutes ?? 0
        if minutes >= 60 { return "\(minutes / 60)h \(minutes % 60)m" }
        return "\(minutes)m"
    }

    private var weekRange: String {
        guard let first = days.first?.date, let last = days.last?.date else { return "Monday – Sunday" }
        return "\(first.formatted(.dateTime.month(.abbreviated).day())) – \(last.formatted(.dateTime.month(.abbreviated).day()))"
    }

    private var trainingSummary: String {
        let counts = Dictionary(grouping: days.flatMap(\.workoutTypes), by: { $0 }).mapValues(\.count)
        guard let top = counts.max(by: { $0.value < $1.value })?.key else { return "Ready when you are" }
        return "Most: \(WidgetTheme.workoutMeta(for: top).label)"
    }

    private var insightIcon: String {
        if workoutDays >= 4 { return "sparkles" }
        if goalDays >= 4 { return "fork.knife.circle.fill" }
        return "arrow.up.right.circle.fill"
    }

    private var insightTitle: String {
        if workoutDays >= 4 { return "A strong training week" }
        if goalDays >= 4 { return "Nutrition stayed on track" }
        return "Your next win is close"
    }

    private var insightDetail: String {
        if workoutDays >= 4 { return "You trained on \(workoutDays) days and built \(activeTime) of active time." }
        if goalDays >= 4 { return "You hit your calorie and protein range on \(goalDays) days." }
        return "One more workout or a fully logged meal can move this week forward."
    }
}

// MARK: - Shared Extra Large components

@available(iOS 27.0, *)
private struct XLHeader: View {
    let title: String
    let subtitle: String
    let streak: Int

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Link(destination: URL(string: "atlas://home")!) {
                HStack(spacing: 9) {
                    AtlasLogoMark(size: 22)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title)
                            .font(.system(size: 20, weight: .bold, design: .rounded))
                        Text(subtitle)
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                            .foregroundStyle(WidgetTheme.warmGray)
                    }
                }
                .foregroundStyle(WidgetTheme.cream)
            }
            Spacer()
            Link(destination: URL(string: "atlas://stats")!) {
                HStack(spacing: 6) {
                    Image(systemName: "flame.fill")
                    Text("\(streak) week streak")
                }
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(WidgetTheme.cream)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(WidgetTheme.cream.opacity(0.10), in: Capsule())
                .overlay(Capsule().stroke(WidgetTheme.cream.opacity(0.18), lineWidth: 1))
            }
        }
    }
}

@available(iOS 27.0, *)
private struct XLTodayHeader: View {
    let date: Date
    let streak: Int

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Link(destination: URL(string: "atlas://home")!) {
                HStack(spacing: 10) {
                    AtlasLogoMark(size: 22)
                    Text(dateTitle)
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .foregroundStyle(WidgetTheme.cream)
            }
            Spacer(minLength: 8)
            Link(destination: URL(string: "atlas://stats")!) {
                HStack(spacing: 6) {
                    Image(systemName: "flame.fill")
                    Text("\(streak) wk")
                }
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(WidgetTheme.cream)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(WidgetTheme.cream.opacity(0.10), in: Capsule())
                .overlay(Capsule().stroke(WidgetTheme.cream.opacity(0.22), lineWidth: 1))
            }
        }
    }

    private var dateTitle: String {
        let calendar = Calendar.autoupdatingCurrent
        let day = calendar.component(.day, from: date)
        let weekday = date.formatted(
            Date.FormatStyle().weekday(.wide).locale(Locale(identifier: "en_US"))
        )
        let month = date.formatted(
            Date.FormatStyle().month(.wide).locale(Locale(identifier: "en_US"))
        )
        return "\(weekday), \(month) \(day)\(ordinalSuffix(for: day))"
    }

    private func ordinalSuffix(for day: Int) -> String {
        if (11...13).contains(day % 100) { return "th" }
        switch day % 10 {
        case 1: return "st"
        case 2: return "nd"
        case 3: return "rd"
        default: return "th"
        }
    }
}

@available(iOS 27.0, *)
private struct XLMetricLink: View {
    let icon: String
    let value: String
    let unit: String
    let label: String
    let destination: String

    var body: some View {
        Link(destination: URL(string: destination)!) {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Image(systemName: icon)
                        .font(.system(size: 12, weight: .semibold))
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(WidgetTheme.warmGray)
                }
                Text(value)
                    .font(.system(size: 24, weight: .bold, design: .rounded).monospacedDigit())
                    .minimumScaleFactor(0.7)
                HStack(spacing: 4) {
                    Text(label.uppercased())
                    Text("· \(unit)")
                        .foregroundStyle(WidgetTheme.warmGray)
                }
                .font(.system(size: 8, weight: .bold, design: .rounded))
            }
            .foregroundStyle(WidgetTheme.cream)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(11)
            .background(WidgetTheme.cream.opacity(0.09), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        }
    }
}

@available(iOS 27.0, *)
private struct XLNutritionCard: View {
    let day: NutritionDay?

    var body: some View {
        Link(destination: URL(string: "atlas://nutrition")!) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("FOOD TODAY")
                            .font(.system(size: 9, weight: .bold, design: .rounded))
                            .foregroundStyle(WidgetTheme.warmGray)
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text(day?.calories.formatted() ?? "—")
                                .font(.system(size: 25, weight: .bold, design: .rounded).monospacedDigit())
                            Text("/ \((day?.calorieGoal ?? 2_200).formatted()) kcal")
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .foregroundStyle(WidgetTheme.warmGray)
                        }
                    }
                    Spacer()
                    XLInlineMacro(value: day.map { "\(Int($0.proteinG.rounded()))g" } ?? "—", label: "Protein")
                    XLInlineMacro(value: day.map { "\(Int($0.carbsG.rounded()))g" } ?? "—", label: "Carbs")
                    XLInlineMacro(value: day.map { "\(Int($0.fiberG.rounded()))g" } ?? "—", label: "Fiber")
                }

                GeometryReader { proxy in
                    let progress = min(1, max(0, Double(day?.calories ?? 0) / Double(max(1, day?.calorieGoal ?? 2_200))))
                    ZStack(alignment: .leading) {
                        Capsule().fill(WidgetTheme.cream.opacity(0.10))
                        Capsule().fill(WidgetTheme.cream.opacity(0.75))
                            .frame(width: proxy.size.width * progress)
                    }
                }
                .frame(height: 4)
            }
            .foregroundStyle(WidgetTheme.cream)
            .padding(12)
            .background(WidgetTheme.cream.opacity(0.07), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }
}

@available(iOS 27.0, *)
private struct XLLogMealButton: View {
    var body: some View {
        Link(destination: URL(string: "atlas://nutrition/log")!) {
            HStack(spacing: 10) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 18, weight: .bold))
                Text("Log a meal")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                Spacer()
                Text("Add food")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(WidgetTheme.warmGray)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
            }
            .foregroundStyle(WidgetTheme.cream)
            .padding(.horizontal, 14)
            .frame(height: 46)
            .background(WidgetTheme.cream.opacity(0.16), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(WidgetTheme.cream.opacity(0.38), lineWidth: 1.25)
            )
            .widgetAccentable()
        }
    }
}

@available(iOS 27.0, *)
private struct XLInlineMacro: View {
    let value: String
    let label: String

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(value)
                .font(.system(size: 14, weight: .bold, design: .rounded).monospacedDigit())
            Text(label.uppercased())
                .font(.system(size: 7, weight: .bold, design: .rounded))
                .foregroundStyle(WidgetTheme.warmGray)
        }
        .frame(minWidth: 44, alignment: .trailing)
    }
}

@available(iOS 27.0, *)
private struct XLRecentWorkoutCard: View {
    let workout: LastWorkoutInfo?

    var body: some View {
        let destination = workout?.id.map { "atlas://history/workout?id=\($0.uuidString.lowercased())" } ?? "atlas://workout/start?type=lift"
        Link(destination: URL(string: destination)!) {
            XLRecentCard(
                eyebrow: "LAST WORKOUT",
                title: workout?.title ?? "Start a workout",
                detail: workout.flatMap { item in item.durationMin.map { "\($0) min · \(item.exercises.count) exercises" } } ?? "Build today’s momentum",
                footnote: workout.map { WidgetTheme.activityDateLabel(for: $0.endedAt) } ?? "Open workouts",
                icon: WidgetTheme.workoutMeta(for: workout?.workoutType).icon
            )
        }
    }
}

@available(iOS 27.0, *)
private struct XLRecentMealCard: View {
    let meal: WidgetMealInfo?

    var body: some View {
        Link(destination: URL(string: "atlas://nutrition")!) {
            XLRecentCard(
                eyebrow: "LAST MEAL",
                title: meal?.title ?? "Nothing logged yet",
                detail: meal.map { "\(($0.calories ?? 0).formatted()) kcal · \(Int(($0.proteinG ?? 0).rounded()))g protein" } ?? "Tap to open nutrition",
                footnote: meal.map { "\($0.mealType) · \(WidgetTheme.activityDateLabel(for: $0.loggedAt))" } ?? "Open nutrition",
                icon: "fork.knife"
            )
        }
    }
}

@available(iOS 27.0, *)
private struct XLRecentCard: View {
    let eyebrow: String
    let title: String
    let detail: String
    let footnote: String
    let icon: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(eyebrow)
                    .font(.system(size: 8, weight: .bold, design: .rounded))
                    .foregroundStyle(WidgetTheme.warmGray)
                    .tracking(0.7)
                Spacer()
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .background(WidgetTheme.cream.opacity(0.10), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            Text(title)
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .lineLimit(1)
            Text(detail)
                .font(.system(size: 9, weight: .semibold, design: .rounded))
                .foregroundStyle(WidgetTheme.warmGray)
                .lineLimit(1)
            HStack {
                Text(footnote)
                    .font(.system(size: 8, weight: .medium, design: .rounded))
                    .foregroundStyle(WidgetTheme.warmGray)
                    .lineLimit(1)
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(WidgetTheme.warmGray)
            }
        }
        .foregroundStyle(WidgetTheme.cream)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(11)
        .background(WidgetTheme.cream.opacity(0.075), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(WidgetTheme.cream.opacity(0.12), lineWidth: 1)
        )
    }
}

@available(iOS 27.0, *)
private struct XLWorkoutGroupButton: View {
    let group: WidgetTemplateGroupInfo?
    let slot: Int

    var body: some View {
        Link(destination: destination) {
            HStack(spacing: 11) {
                Image(systemName: group == nil ? "folder.badge.plus" : "folder.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 34, height: 34)
                    .background(WidgetTheme.cream.opacity(0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(group?.name ?? "Choose group \(slot)")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .lineLimit(1)
                    Text(group.map { "\($0.templates.count) template\($0.templates.count == 1 ? "" : "s")" } ?? "Edit this widget")
                        .font(.system(size: 9, weight: .medium, design: .rounded))
                        .foregroundStyle(WidgetTheme.warmGray)
                        .lineLimit(1)
                }
                Spacer(minLength: 2)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(WidgetTheme.warmGray)
            }
            .foregroundStyle(WidgetTheme.cream)
            .padding(.horizontal, 11)
            .frame(height: 58)
            .background(WidgetTheme.cream.opacity(0.09), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .stroke(WidgetTheme.cream.opacity(0.15), lineWidth: 1)
            )
        }
    }

    private var destination: URL {
        guard let group else { return URL(string: "atlas://home")! }
        return URL(string: "atlas://workout/group?id=\(group.id.uuidString.lowercased())")!
    }
}

@available(iOS 27.0, *)
private struct XLReportHero: View {
    let value: String
    let label: String
    let icon: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
            Text(value)
                .font(.system(size: 24, weight: .bold, design: .rounded).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            Text(label.uppercased())
                .font(.system(size: 8, weight: .bold, design: .rounded))
                .foregroundStyle(WidgetTheme.warmGray)
        }
        .foregroundStyle(WidgetTheme.cream)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(11)
        .background(WidgetTheme.cream.opacity(0.09), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
    }
}

@available(iOS 27.0, *)
private struct XLSectionLabel: View {
    let title: String
    let trailing: String

    var body: some View {
        HStack {
            Text(title)
                .tracking(0.9)
            Spacer()
            Text(trailing)
                .fontWeight(.medium)
        }
        .font(.system(size: 9, weight: .bold, design: .rounded))
        .foregroundStyle(WidgetTheme.warmGray)
    }
}

@available(iOS 27.0, *)
private struct XLWeekDayCard: View {
    let day: DaySummary
    let nutrition: NutritionDay?

    var body: some View {
        Link(destination: URL(string: day.lastWorkoutType.map { "atlas://history?type=\($0)" } ?? "atlas://history")!) {
            VStack(spacing: 6) {
                Text(day.date.formatted(.dateTime.weekday(.narrow)))
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(WidgetTheme.warmGray)
                Image(systemName: day.lastWorkoutType.map { WidgetTheme.workoutMeta(for: $0).icon } ?? "minus")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 29, height: 29)
                    .background(WidgetTheme.cream.opacity(day.workoutTypes.isEmpty ? 0.06 : 0.16), in: Circle())
                HStack(spacing: 3) {
                    Circle()
                        .fill(nutritionColor)
                        .frame(width: 5, height: 5)
                    Text(day.date.formatted(.dateTime.day()))
                        .font(.system(size: 8, weight: .bold, design: .rounded).monospacedDigit())
                }
            }
            .foregroundStyle(WidgetTheme.cream)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(WidgetTheme.cream.opacity(Calendar.current.isDateInToday(day.date) ? 0.12 : 0.06), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
    }

    private var nutritionColor: Color {
        guard let nutrition, nutrition.calories > 0 else { return WidgetTheme.warmGray.opacity(0.35) }
        return WidgetTheme.cream.opacity(nutrition.status == "green" ? 0.95 : 0.55)
    }
}

@available(iOS 27.0, *)
private struct XLWeeklyRecoveryCard: View {
    let weekly: HealthWeekly?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Recovery averages", systemImage: "heart.text.square.fill")
                .font(.system(size: 11, weight: .bold, design: .rounded))
            XLWeeklyStatRow(label: "Sleep", value: weekly?.averageSleepHours.map { String(format: "%.1f h", $0) } ?? "—")
            XLWeeklyStatRow(label: "HRV", value: weekly?.averageHRVMs.map { "\(Int($0)) ms" } ?? "—")
            XLWeeklyStatRow(label: "Resting HR", value: weekly?.averageRHRBpm.map { "\(Int($0)) bpm" } ?? "—")
        }
        .foregroundStyle(WidgetTheme.cream)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(WidgetTheme.cream.opacity(0.07), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

@available(iOS 27.0, *)
private struct XLWeeklyNutritionCard: View {
    let weekly: HealthWeekly?
    let days: [NutritionDay]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Nutrition averages", systemImage: "fork.knife")
                .font(.system(size: 11, weight: .bold, design: .rounded))
            XLWeeklyStatRow(label: "Calories", value: weekly?.averageCalories.map { "\($0.formatted())" } ?? "—")
            XLWeeklyStatRow(label: "Protein", value: weekly?.averageProteinG.map { "\(Int($0.rounded())) g" } ?? "—")
            XLWeeklyStatRow(label: "Fully logged", value: "\(days.filter { $0.calories > 0 }.count) days")
        }
        .foregroundStyle(WidgetTheme.cream)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(WidgetTheme.cream.opacity(0.07), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

@available(iOS 27.0, *)
private struct XLWeeklyStatRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label)
                .foregroundStyle(WidgetTheme.warmGray)
            Spacer()
            Text(value)
                .fontWeight(.bold)
                .monospacedDigit()
        }
        .font(.system(size: 10, weight: .medium, design: .rounded))
    }
}

@available(iOS 27.0, *)
private struct XLWeeklyWorkoutRow: View {
    let workout: WidgetWorkoutInfo

    var body: some View {
        Link(destination: URL(string: "atlas://history/workout?id=\(workout.id.uuidString.lowercased())")!) {
            HStack(spacing: 10) {
                Image(systemName: WidgetTheme.workoutMeta(for: workout.workoutType).icon)
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .background(WidgetTheme.cream.opacity(0.10), in: Circle())
                Text(workout.title)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .lineLimit(1)
                Spacer()
                Text(workout.durationMin.map { "\($0) min" } ?? WidgetTheme.activityDateLabel(for: workout.startedAt))
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundStyle(WidgetTheme.warmGray)
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(WidgetTheme.warmGray)
            }
            .foregroundStyle(WidgetTheme.cream)
            .padding(.horizontal, 10)
            .frame(height: 38)
            .background(WidgetTheme.cream.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}

@available(iOS 27.0, *)
private struct XLWeeklyEmptyRow: View {
    var body: some View {
        Link(destination: URL(string: "atlas://workout/start?type=lift")!) {
            Label("Start your first workout this week", systemImage: "plus.circle.fill")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(WidgetTheme.cream)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(WidgetTheme.cream.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}

@available(iOS 27.0, *)
private struct XLWeeklyInsight: View {
    let icon: String
    let title: String
    let detail: String

    var body: some View {
        Link(destination: URL(string: "atlas://stats")!) {
            HStack(spacing: 11) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 34, height: 34)
                    .background(WidgetTheme.cream.opacity(0.12), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                    Text(detail)
                        .font(.system(size: 9, weight: .medium, design: .rounded))
                        .foregroundStyle(WidgetTheme.warmGray)
                        .lineLimit(2)
                }
                Spacer(minLength: 2)
            }
            .foregroundStyle(WidgetTheme.cream)
            .padding(12)
            .background(WidgetTheme.cream.opacity(0.10), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }
}
