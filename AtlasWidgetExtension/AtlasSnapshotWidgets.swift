import SwiftUI
import WidgetKit

struct AtlasSnapshotEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
}

struct AtlasSnapshotProvider: TimelineProvider {
    func placeholder(in context: Context) -> AtlasSnapshotEntry {
        AtlasSnapshotEntry(date: Date(), snapshot: .placeholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (AtlasSnapshotEntry) -> Void) {
        completion(AtlasSnapshotEntry(date: Date(), snapshot: WidgetSnapshotStore.load()?.on(.now) ?? .placeholder))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<AtlasSnapshotEntry>) -> Void) {
        completion(SnapshotTimeline.make { AtlasSnapshotEntry(date: $0, snapshot: $1) })
    }
}

extension WidgetSnapshot {
    static var placeholder: WidgetSnapshot {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        var isoCalendar = Calendar(identifier: .iso8601)
        isoCalendar.timeZone = calendar.timeZone
        let monday = isoCalendar.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        let days = (0..<7).compactMap {
            calendar.date(byAdding: .day, value: $0, to: monday)
        }
        let summaries = days.enumerated().map { index, date in
            DaySummary(
                date: date,
                workoutTypes: index % 2 == 0 ? [index % 4 == 0 ? "lift" : "run"] : [],
                lastWorkoutType: index % 2 == 0 ? (index % 4 == 0 ? "lift" : "run") : nil,
                nutritionStatus: ["green", "yellow", "red", "inProgress"][index % 4]
            )
        }
        let nutrition = days.enumerated().map { index, date in
            NutritionDay(
                date: date, calories: 1_840 + index * 25, proteinG: 132, carbsG: 210,
                fatG: 62, fiberG: 21, calorieGoal: 2_200, proteinGoalG: 160,
                fiberGoalG: 30, status: ["green", "yellow", "red", "inProgress"][index % 4]
            )
        }
        return WidgetSnapshot(
            generatedAt: Date(), weeklyStreak: 6,
            lastWorkout: LastWorkoutInfo(
                id: UUID(),
                title: "Push Day", workoutType: "lift", endedAt: Date().addingTimeInterval(-3600),
                durationMin: 58,
                exercises: [ExerciseSummary(name: "Bench Press", sets: 4, topWeightLb: 185, topReps: 8)]
            ),
            last7Days: summaries, monthDays: summaries,
            templates: [
                TemplateInfo(id: UUID(), name: "Push Day", workoutType: "lift", exerciseCount: 5),
                TemplateInfo(id: UUID(), name: "Mobility", workoutType: "stretch", exerciseCount: 6),
                TemplateInfo(id: UUID(), name: "Bouldering", workoutType: "climb", exerciseCount: 0)
            ],
            templateGroups: [
                WidgetTemplateGroupInfo(
                    id: UUID(),
                    name: "Upper / Lower",
                    templates: [
                        TemplateInfo(id: UUID(), name: "Upper A", workoutType: "lift", exerciseCount: 7),
                        TemplateInfo(id: UUID(), name: "Lower A", workoutType: "lift", exerciseCount: 8),
                        TemplateInfo(id: UUID(), name: "Upper B", workoutType: "lift", exerciseCount: 6)
                    ]
                )
            ],
            nutritionToday: nutrition.last, nutrition7d: nutrition, nutrition30d: nutrition,
            profile: nil,
            health: HealthToday(date: Date(), sleepHours: 7.8, hrvMs: 62, rhrBpm: 52),
            weeklyHealth: HealthWeekly(
                averageSleepHours: 7.5, averageHRVMs: 60, averageRHRBpm: 54,
                averageCalories: 2_080, averageProteinG: 148,
                workoutCount: 4, activeMinutes: 236
            ),
            recentWorkouts: [
                WidgetWorkoutInfo(id: UUID(), title: "Upper C", workoutType: "lift", startedAt: Date(), durationMin: 58),
                WidgetWorkoutInfo(id: UUID(), title: "Easy Run", workoutType: "run", startedAt: Date().addingTimeInterval(-86_400), durationMin: 36)
            ],
            socialActivities: [
                SocialActivityInfo(
                    id: "sample-workout", kind: "workout", friendId: UUID(), itemId: UUID(),
                    friendName: "Alex", title: "Upper Body", detail: "54 min", occurredAt: Date().addingTimeInterval(-1_800)
                ),
                SocialActivityInfo(
                    id: "sample-meal", kind: "meal", friendId: UUID(), itemId: UUID(),
                    friendName: "Sam", title: "Lunch", detail: "620 kcal", occurredAt: Date().addingTimeInterval(-7_200)
                ),
                SocialActivityInfo(
                    id: "sample-sleep", kind: "sleep", friendId: UUID(), itemId: UUID(),
                    friendName: "Maya", title: "Sleep", detail: "7.8 h", occurredAt: Date().addingTimeInterval(-14_400)
                )
            ],
            lastMeal: WidgetMealInfo(
                id: UUID(), mealType: "Lunch", title: "Chicken rice bowl",
                loggedAt: Date().addingTimeInterval(-7_200), calories: 620, proteinG: 46
            ),
            mediaItems: [
                WidgetMediaInfo(
                    id: UUID(), title: "Upper body focus", urlString: "https://www.youtube.com/",
                    platform: "youtube"
                ),
                WidgetMediaInfo(
                    id: UUID(), title: "Training playlist", urlString: "https://open.spotify.com/",
                    platform: "spotify"
                ),
                WidgetMediaInfo(
                    id: UUID(), title: "Mobility flow", urlString: "https://www.youtube.com/",
                    platform: "youtube"
                ),
                WidgetMediaInfo(
                    id: UUID(), title: "Run mix", urlString: "https://music.apple.com/",
                    platform: "appleMusic"
                )
            ]
        )
    }
}

// MARK: - Template quick start

struct TemplateQuickStartWidget: Widget {
    let kind = "Atlas.TemplateQuickStart.v4"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: AtlasSnapshotProvider()) { entry in
            TemplateQuickStartView(snapshot: entry.snapshot)
                .containerBackground(for: .widget) { WidgetTheme.statsBackdrop }
        }
        .configurationDisplayName("Template Quick Start")
        .description("Start a recent Atlas workout template.")
        .supportedFamilies([.systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

private struct TemplateQuickStartView: View {
    @Environment(\.widgetFamily) private var family
    let snapshot: WidgetSnapshot?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if family == .systemLarge {
                HStack(spacing: 8) {
                    AtlasLogoMark(size: 18)
                    Text("Quick Start")
                        .font(.system(size: 18, weight: .semibold, design: .rounded))
                        .foregroundStyle(WidgetTheme.cream)
                    Spacer()
                }
            }
            let limit = family == .systemLarge ? 6 : 3
            if let templates = snapshot?.templates, !templates.isEmpty {
                ForEach(templates.prefix(limit)) { template in
                    Link(destination: URL(string: "atlas://workout/start-template?id=\(template.id.uuidString.lowercased())")!) {
                        TemplateRow(template: template)
                    }
                }
            } else {
                Spacer()
                Link(destination: URL(string: "atlas://workout/start?type=lift")!) {
                    Label("No templates yet", systemImage: "plus.circle")
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(WidgetTheme.warmGray)
                }
                Spacer()
            }
        }
        .padding(16)
    }
}

private struct TemplateRow: View {
    let template: TemplateInfo
    var body: some View {
        let meta = WidgetTheme.workoutMeta(for: template.workoutType)
        HStack(spacing: 10) {
            Image(systemName: meta.icon).foregroundStyle(meta.color).frame(width: 20)
            Text(template.name)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(WidgetTheme.cream).lineLimit(1)
            Spacer()
            Text("\(template.exerciseCount) exercises")
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundStyle(WidgetTheme.warmGray)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(WidgetTheme.cream.opacity(0.16), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - Type quick start

struct QuickStartWidget: Widget {
    let kind = "Atlas.WorkoutQuickStart.Small.v3"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: AtlasSnapshotProvider()) { _ in
            QuickStartView().containerBackground(for: .widget) { WidgetTheme.statsBackdrop }
        }
        .configurationDisplayName("Workout Quick Start")
        .description("Start weights, stretching, climbing, or running.")
        .supportedFamilies([.systemSmall])
        .contentMarginsDisabled()
    }
}

private struct QuickStartView: View {
    private let types = ["lift", "stretch", "climb", "run"]
    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
            ForEach(types, id: \.self) { type in
                let meta = WidgetTheme.workoutMeta(for: type)
                Link(destination: URL(string: "atlas://workout/start?type=\(type)")!) {
                    VStack(spacing: 5) {
                        Image(systemName: meta.icon).font(.system(size: 18, weight: .semibold)).foregroundStyle(meta.color)
                        Text(meta.label).font(.system(size: 10, weight: .bold, design: .rounded))
                            .foregroundStyle(WidgetTheme.cream).lineLimit(1).minimumScaleFactor(0.65)
                    }
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(WidgetTheme.cream.opacity(0.16), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
        }
        .padding(12)
    }
}

// MARK: - Streak

struct StreakWidget: Widget {
    let kind = "StreakWidget"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: AtlasSnapshotProvider()) { entry in
            StreakWidgetView(snapshot: entry.snapshot)
                .widgetURL(URL(string: "atlas://stats"))
                .containerBackground(for: .widget) { WidgetTheme.statsBackdrop }
        }
        .configurationDisplayName("Atlas Streak")
        .description("Your weekly streak and workout calendar.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

private struct StreakWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let snapshot: WidgetSnapshot?
    var body: some View {
        Group {
            switch family {
            case .systemSmall: small
            case .systemMedium: medium
            default: large
            }
        }.padding(16)
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { AtlasLogoMark(size: 15); Text("Atlas").font(.system(size: 15, weight: .semibold, design: .rounded)); Spacer() }
                .foregroundStyle(WidgetTheme.cream)
            StreakPill(value: snapshot?.weeklyStreak ?? 0)
            Spacer()
            Image(systemName: WidgetTheme.workoutMeta(for: snapshot?.lastWorkout?.workoutType).icon).font(.system(size: 34))
        }
    }

    private var medium: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 9) {
                HStack { AtlasLogoMark(size: 15); Text("Atlas").font(.system(size: 14, weight: .semibold, design: .rounded)) }
                StreakPill(value: snapshot?.weeklyStreak ?? 0)
            }.foregroundStyle(WidgetTheme.cream)
            Spacer()
            SevenDayWorkoutRow(days: snapshot?.last7Days ?? [])
        }
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack { AtlasLogoMark(size: 16); Text("Workout Streak").font(.system(size: 17, weight: .semibold, design: .rounded)); Spacer(); StreakPill(value: snapshot?.weeklyStreak ?? 0) }
                .foregroundStyle(WidgetTheme.cream)
            MonthWorkoutGrid(days: snapshot?.monthDays ?? [])
        }
    }
}

private struct StreakPill: View {
    let value: Int
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "bolt.fill").font(.system(size: 9, weight: .bold))
            Text("\(value) wk").font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
        }
        .foregroundStyle(value > 0 ? WidgetTheme.green : WidgetTheme.warmGray)
        .padding(.horizontal, 9).padding(.vertical, 6)
        .background((value > 0 ? WidgetTheme.green : WidgetTheme.warmGray).opacity(0.13), in: Capsule())
        .overlay(Capsule().stroke((value > 0 ? WidgetTheme.green : WidgetTheme.warmGray).opacity(0.3), lineWidth: 1))
    }
}

private struct SevenDayWorkoutRow: View {
    let days: [DaySummary]
    var body: some View {
        HStack(spacing: 5) {
            ForEach(days.suffix(7)) { day in
                VStack(spacing: 5) {
                    Text(day.date.formatted(.dateTime.weekday(.narrow))).font(.system(size: 10, weight: .bold)).foregroundStyle(WidgetTheme.warmGray.opacity(0.65))
                    WorkoutBubble(day: day, size: 28)
                }
            }
        }
    }
}

private struct MonthWorkoutGrid: View {
    let days: [DaySummary]
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 7), count: 7)
    var body: some View {
        VStack(spacing: 7) {
            HStack { ForEach(["M","T","W","T","F","S","S"].indices, id: \.self) { i in Text(["M","T","W","T","F","S","S"][i]).frame(maxWidth: .infinity) } }
                .font(.system(size: 12, weight: .bold)).foregroundStyle(WidgetTheme.warmGray.opacity(0.65))
            LazyVGrid(columns: columns, spacing: 7) {
                ForEach(0..<leadingBlanks, id: \.self) { _ in Color.clear.frame(height: 28) }
                ForEach(allMonthDates, id: \.self) { date in
                    let day = days.first { Calendar.current.isDate($0.date, inSameDayAs: date) }
                    WorkoutBubble(day: day ?? DaySummary(date: date, workoutTypes: [], lastWorkoutType: nil, nutritionStatus: nil), size: 28)
                        .opacity(date > Date() ? 0.28 : 1)
                }
            }
        }
    }
    private var monthDate: Date { days.first?.date ?? Date() }
    private var allMonthDates: [Date] {
        let c = Calendar.current
        guard let interval = c.dateInterval(of: .month, for: monthDate), let count = c.range(of: .day, in: .month, for: monthDate)?.count else { return [] }
        return (0..<count).compactMap { c.date(byAdding: .day, value: $0, to: interval.start) }
    }
    private var leadingBlanks: Int {
        let weekday = Calendar.current.component(.weekday, from: allMonthDates.first ?? Date())
        return (weekday + 5) % 7
    }
}

private struct WorkoutBubble: View {
    let day: DaySummary
    let size: CGFloat
    var body: some View {
        ZStack {
            Circle().fill(WidgetTheme.cream.opacity(day.lastWorkoutType == nil ? 0.05 : 0.16))
            if let type = day.lastWorkoutType { Image(systemName: WidgetTheme.workoutMeta(for: type).icon).font(.system(size: size * 0.38, weight: .semibold)).foregroundStyle(WidgetTheme.cream) }
            else { Text(day.date.formatted(.dateTime.day())).font(.system(size: size * 0.48, weight: .medium, design: .rounded)).foregroundStyle(WidgetTheme.cream) }
            if Calendar.current.isDateInToday(day.date) { Circle().stroke(WidgetTheme.cream.opacity(0.55), lineWidth: 1.5) }
        }.frame(width: size, height: size)
    }
}

// MARK: - Nutrition

struct NutritionWidget: Widget {
    let kind = "Atlas.Nutrition.v4"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: AtlasSnapshotProvider()) { entry in
            NutritionWidgetView(snapshot: entry.snapshot)
                .widgetURL(URL(string: "atlas://nutrition"))
                .containerBackground(for: .widget) { WidgetTheme.nutritionBackdrop }
        }
        .configurationDisplayName("Nutrition")
        .description("Today's nutrition and goal history.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

private struct NutritionWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let snapshot: WidgetSnapshot?
    var body: some View { Group { switch family { case .systemSmall: small; case .systemMedium: medium; default: large } }.padding(16) }
    private var today: NutritionDay? { snapshot?.nutritionToday }

    private var small: some View {
        VStack(alignment: .leading, spacing: 6) {
            HeroCalories(day: today, size: 40)
            Spacer()
            HStack(spacing: 6) {
                MacroCell(value: today.map { "\(Int($0.proteinG.rounded())) g" } ?? "—", label: "PROTEIN", color: WidgetTheme.green)
                MacroCell(value: today.map { "\(Int($0.fiberG.rounded())) g" } ?? "—", label: "FIBER", color: WidgetTheme.green)
            }
        }
    }
    private var medium: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                HeroCalories(day: today, size: 32)
                Spacer(minLength: 8)
                LogMealLink()
            }
            HStack(spacing: 6) {
                MacroCell(value: today.map { "\(Int($0.proteinG.rounded())) g" } ?? "—", label: "PROTEIN", color: WidgetTheme.green)
                MacroCell(value: today.map { "\(Int($0.carbsG.rounded())) g" } ?? "—", label: "CARBS", color: WidgetTheme.green)
                MacroCell(value: today.map { "\(Int($0.fiberG.rounded())) g" } ?? "—", label: "FIBER", color: WidgetTheme.green)
            }
        }
    }
    private var large: some View {
        VStack(alignment: .leading, spacing: 12) {
            HeroCalories(day: today, size: 48)
            NutritionMonthGrid(days: snapshot?.nutrition30d ?? [])
        }
    }
}

private struct HeroCalories: View {
    let day: NutritionDay?; let size: CGFloat
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(day?.calories.formatted() ?? "—").font(.system(size: size, weight: .bold, design: .rounded).monospacedDigit()).foregroundStyle(WidgetTheme.cream)
                .shadow(color: WidgetTheme.nutritionGlow.opacity(0.8), radius: 18).lineLimit(1).minimumScaleFactor(0.6)
            Text(day.map { "of \($0.calorieGoal.formatted()) kcal" } ?? "Open Atlas to load")
                .font(.system(size: 10, weight: .medium, design: .rounded)).foregroundStyle(WidgetTheme.cream.opacity(0.75))
        }
    }
}

private struct LogMealLink: View {
    var body: some View {
        Link(destination: URL(string: "atlas://nutrition/log")!) {
            Label("Log", systemImage: "plus.circle.fill")
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(WidgetTheme.cream)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(WidgetTheme.cream.opacity(0.16), in: Capsule())
        }
    }
}

private struct MacroCell: View {
    let value: String; let label: String; let color: Color
    var body: some View { VStack(alignment: .leading, spacing: 2) { Text(value).font(.system(size: 13, weight: .semibold, design: .rounded)).foregroundStyle(color); Text(label).font(.system(size: 9, weight: .bold)).foregroundStyle(WidgetTheme.warmGray) }.frame(maxWidth: .infinity, alignment: .leading) }
}


private struct NutritionMonthGrid: View {
    let days: [NutritionDay]
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 7), count: 7)
    var body: some View {
        VStack(spacing: 7) {
            HStack { ForEach(["M","T","W","T","F","S","S"].indices, id: \.self) { i in Text(["M","T","W","T","F","S","S"][i]).frame(maxWidth: .infinity) } }.font(.system(size: 11, weight: .bold)).foregroundStyle(WidgetTheme.warmGray.opacity(0.65))
            LazyVGrid(columns: columns, spacing: 7) {
                ForEach(0..<leadingBlanks, id: \.self) { _ in Color.clear.frame(height: 25) }
                ForEach(allMonthDates, id: \.self) { date in
                    let day = days.first { Calendar.current.isDate($0.date, inSameDayAs: date) }
                    ZStack {
                        Circle().fill(day.map { WidgetTheme.nutritionStatusColor($0.status) } ?? WidgetTheme.cream.opacity(0.05))
                        Text(date.formatted(.dateTime.day())).font(.system(size: 10, weight: .bold, design: .rounded)).foregroundStyle(WidgetTheme.cream)
                        if Calendar.current.isDateInToday(date) { Circle().stroke(WidgetTheme.cream.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [3,2])) }
                    }.frame(width: 25, height: 25).opacity(date > Date() ? 0.28 : 1)
                }
            }
        }
    }
    private var monthDate: Date { days.first?.date ?? Date() }
    private var allMonthDates: [Date] { let c = Calendar.current; guard let start = c.dateInterval(of: .month, for: monthDate)?.start, let count = c.range(of: .day, in: .month, for: monthDate)?.count else { return [] }; return (0..<count).compactMap { c.date(byAdding: .day, value: $0, to: start) } }
    private var leadingBlanks: Int { (Calendar.current.component(.weekday, from: allMonthDates.first ?? Date()) + 5) % 7 }
}

// MARK: - Daily athlete profile

struct DailyAthleteProfileWidget: Widget {
    let kind = "Atlas.Today.v4"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: AtlasSnapshotProvider()) { entry in
            DailyAthleteProfileView(snapshot: entry.snapshot)
                .containerBackground(for: .widget) { WidgetTheme.statsBackdrop }
        }
        .configurationDisplayName("Today")
        .description("Today’s recovery, nutrition, and latest activity.")
        .supportedFamilies([.systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

private struct DailyAthleteProfileView: View {
    @Environment(\.widgetFamily) private var family
    let snapshot: WidgetSnapshot?

    var body: some View {
        VStack(alignment: .leading, spacing: family == .systemLarge ? 14 : 10) {
            ProfileHeader(streak: snapshot?.weeklyStreak ?? 0)
            HStack(spacing: 8) {
                Link(destination: URL(string: "atlas://stats/sleep")!) {
                    ProfileMetric(value: snapshot?.health?.sleepHours.map { String(format: "%.1fh", $0) } ?? "—", label: "SLEEP")
                }
                Link(destination: URL(string: "atlas://stats/hrv")!) {
                    ProfileMetric(value: snapshot?.health?.hrvMs.map { "\(Int($0))" } ?? "—", label: "HRV")
                }
                Link(destination: URL(string: "atlas://stats/rhr")!) {
                    ProfileMetric(value: snapshot?.health?.rhrBpm.map { "\(Int($0))" } ?? "—", label: "RHR")
                }
                Link(destination: URL(string: "atlas://nutrition")!) {
                    ProfileMetric(value: snapshot?.nutritionToday.map { $0.calories.formatted() } ?? "—", label: "KCAL")
                }
            }
            if let workout = snapshot?.lastWorkout {
                ActivityPill(
                    title: workout.title, type: workout.workoutType,
                    detail: workout.durationMin.map { "\($0) min" } ?? "Today",
                    destination: workout.id.map { "atlas://history/workout?id=\($0.uuidString.lowercased())" } ?? "atlas://history"
                )
            } else {
                ActivityPill(title: "No activity yet", type: nil, detail: "Start a workout", destination: "atlas://workout/start?type=lift")
            }
            if family == .systemLarge {
                HStack(spacing: 8) {
                    ProfileMetric(value: snapshot?.nutritionToday.map { "\(Int($0.proteinG))g" } ?? "—", label: "PROTEIN")
                    ProfileMetric(value: snapshot?.nutritionToday.map { "\(Int($0.carbsG))g" } ?? "—", label: "CARBS")
                    ProfileMetric(value: snapshot?.nutritionToday.map { "\(Int($0.fiberG))g" } ?? "—", label: "FIBER")
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
    }
}

// MARK: - Weekly athlete profile

struct WeeklyAthleteProfileWidget: Widget {
    let kind = "Atlas.ThisWeek.v4"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: AtlasSnapshotProvider()) { entry in
            WeeklyAthleteProfileView(snapshot: entry.snapshot)
                .containerBackground(for: .widget) { WidgetTheme.statsBackdrop }
        }
        .configurationDisplayName("This Week")
        .description("Monday-through-Sunday averages, consistency, and workout history.")
        .supportedFamilies([.systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

private struct WeeklyAthleteProfileView: View {
    @Environment(\.widgetFamily) private var family
    let snapshot: WidgetSnapshot?

    var body: some View {
        VStack(alignment: .leading, spacing: family == .systemLarge ? 13 : 9) {
            ProfileHeader(streak: snapshot?.weeklyStreak ?? 0)
            HStack(spacing: 8) {
                Link(destination: URL(string: "atlas://stats/sleep")!) {
                    ProfileMetric(value: snapshot?.weeklyHealth?.averageSleepHours.map { String(format: "%.1fh", $0) } ?? "—", label: "AVG SLEEP")
                }
                Link(destination: URL(string: "atlas://nutrition")!) {
                    ProfileMetric(value: snapshot?.weeklyHealth?.averageCalories.map { $0.formatted() } ?? "—", label: "AVG KCAL")
                }
                Link(destination: URL(string: "atlas://history")!) {
                    ProfileMetric(value: "\(snapshot?.weeklyHealth?.workoutCount ?? 0)", label: "WORKOUTS")
                }
                Link(destination: URL(string: "atlas://history")!) {
                    ProfileMetric(value: "\(snapshot?.weeklyHealth?.activeMinutes ?? 0)", label: "MINUTES")
                }
            }
            WeeklyActivityStrip(days: snapshot?.last7Days ?? [], compact: family == .systemMedium)
            WeeklyNutritionStrip(days: snapshot?.nutrition7d ?? [], compact: family == .systemMedium)
            if family == .systemLarge {
                VStack(spacing: 8) {
                    ForEach((snapshot?.recentWorkouts ?? []).prefix(2)) { workout in
                        ActivityPill(
                            title: workout.title, type: workout.workoutType,
                            detail: WidgetTheme.activityDateLabel(for: workout.startedAt),
                            destination: "atlas://history/workout?id=\(workout.id.uuidString.lowercased())"
                        )
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
    }
}

private struct ProfileHeader: View {
    let streak: Int
    var body: some View {
        HStack(spacing: 9) {
            Link(destination: URL(string: "atlas://profile")!) { AtlasLogoMark(size: 20) }
            Spacer()
            HStack(spacing: 4) {
                Image(systemName: "flame.fill").font(.system(size: 9, weight: .bold))
                Text("\(streak) wk").font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
            }
            .foregroundStyle(WidgetTheme.cream)
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(WidgetTheme.cream.opacity(0.10), in: Capsule())
            .overlay(Capsule().stroke(WidgetTheme.cream.opacity(0.18), lineWidth: 1))
        }
    }
}

private struct ProfileMetric: View {
    let value: String
    let label: String
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value).font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit()).foregroundStyle(WidgetTheme.cream).minimumScaleFactor(0.65)
            Text(label).font(.system(size: 8, weight: .bold, design: .rounded)).foregroundStyle(WidgetTheme.warmGray).lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 9).padding(.vertical, 9)
        .background(WidgetTheme.cream.opacity(0.09), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct ActivityPill: View {
    let title: String
    let type: String?
    let detail: String
    let destination: String
    var body: some View {
        Link(destination: URL(string: destination)!) {
            HStack(spacing: 10) {
                Image(systemName: WidgetTheme.workoutMeta(for: type).icon)
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(WidgetTheme.cream)
                    .frame(width: 30, height: 30)
                    .overlay(Circle().stroke(WidgetTheme.cream.opacity(0.45), lineWidth: 1))
                Text(title).font(.system(size: 13, weight: .semibold, design: .rounded)).foregroundStyle(WidgetTheme.cream).lineLimit(1)
                Spacer()
                Text(detail).font(.system(size: 10, weight: .medium, design: .rounded)).foregroundStyle(WidgetTheme.warmGray).lineLimit(1)
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(WidgetTheme.warmGray)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(WidgetTheme.cream.opacity(0.09), in: Capsule())
        }
    }
}

private struct WeeklyActivityStrip: View {
    let days: [DaySummary]
    let compact: Bool
    var body: some View {
        HStack(spacing: 5) {
            ForEach(days.suffix(7)) { day in
                let meta = WidgetTheme.workoutMeta(for: day.lastWorkoutType)
                Link(destination: URL(string: day.lastWorkoutType.map { "atlas://history?type=\($0)" } ?? "atlas://history")!) {
                    VStack(spacing: 5) {
                        if !compact {
                            Text(day.date.formatted(.dateTime.weekday(.narrow)))
                                .font(.system(size: 9, weight: .bold)).foregroundStyle(WidgetTheme.warmGray)
                        }
                        Image(systemName: day.lastWorkoutType == nil ? "minus" : meta.icon)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(day.lastWorkoutType == nil ? WidgetTheme.warmGray : WidgetTheme.cream)
                            .frame(width: compact ? 21 : 27, height: compact ? 21 : 27)
                            .background(WidgetTheme.cream.opacity(day.lastWorkoutType == nil ? 0.08 : 0.18), in: Circle())
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }
}

private struct WeeklyNutritionStrip: View {
    let days: [NutritionDay]
    let compact: Bool
    var body: some View {
        HStack(spacing: 5) {
            ForEach(days.suffix(7)) { day in
                let logged = day.calories > 0
                Link(destination: URL(string: "atlas://nutrition")!) {
                    VStack(spacing: 5) {
                        if !compact {
                            Text(day.date.formatted(.dateTime.weekday(.narrow)))
                                .font(.system(size: 9, weight: .bold)).foregroundStyle(WidgetTheme.warmGray)
                        }
                        Image(systemName: logged ? "fork.knife" : "minus")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(logged ? WidgetTheme.cream : WidgetTheme.warmGray)
                            .frame(width: compact ? 21 : 27, height: compact ? 21 : 27)
                            .background(WidgetTheme.cream.opacity(logged ? 0.18 : 0.08), in: Circle())
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }
}

// MARK: - Social activity

struct SocialActivityWidget: Widget {
    let kind = "Atlas.SocialActivity.v4"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: AtlasSnapshotProvider()) { entry in
            SocialActivityWidgetView(snapshot: entry.snapshot)
                .containerBackground(for: .widget) { WidgetTheme.statsBackdrop }
        }
        .configurationDisplayName("Social Activity")
        .description("Mutually shared workouts, meals, and sleep from your friends.")
        .supportedFamilies([.systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

private struct SocialActivityWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let snapshot: WidgetSnapshot?

    private var activities: [SocialActivityInfo] {
        Array((snapshot?.socialActivities ?? []).prefix(family == .systemLarge ? 6 : 3))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: family == .systemLarge ? 10 : 7) {
            HStack(spacing: 8) {
                AtlasLogoMark(size: 18)
                Text("Friends")
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundStyle(WidgetTheme.cream)
                Spacer()
                Link(destination: URL(string: "atlas://profile")!) {
                    Image(systemName: "hand.raised.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(WidgetTheme.warmGray)
                        .widgetAccentable()
                }
            }

            if activities.isEmpty {
                Spacer()
                Link(destination: URL(string: "atlas://social/friend-requests")!) {
                    VStack(spacing: 7) {
                        Image(systemName: "person.2")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(WidgetTheme.cream)
                            .widgetAccentable()
                        Text("No mutually shared activity yet")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(WidgetTheme.cream)
                        Text("Both friends choose what to share in Settings")
                            .font(.system(size: 9, weight: .medium, design: .rounded))
                            .foregroundStyle(WidgetTheme.warmGray)
                    }
                    .frame(maxWidth: .infinity)
                }
                Spacer()
            } else {
                ForEach(activities) { activity in
                    SocialActivityRow(activity: activity)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(16)
    }
}

private struct SocialActivityRow: View {
    let activity: SocialActivityInfo

    private var icon: String {
        switch activity.kind {
        case "meal": return "fork.knife"
        case "sleep": return "moon.zzz.fill"
        default: return "dumbbell.fill"
        }
    }

    private var destination: URL {
        let friendID = activity.friendId.uuidString.lowercased()
        if activity.kind == "workout", let itemID = activity.itemId {
            return URL(string: "atlas://social/friend-workout?friendId=\(friendID)&workoutId=\(itemID.uuidString.lowercased())")!
        }
        return URL(string: "atlas://social/friend-meal?friendId=\(friendID)")!
    }

    var body: some View {
        Link(destination: destination) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(WidgetTheme.cream)
                    .frame(width: 28, height: 28)
                    .overlay(Circle().stroke(WidgetTheme.cream.opacity(0.35), lineWidth: 1))
                    .widgetAccentable()

                VStack(alignment: .leading, spacing: 2) {
                    Text(activity.friendName)
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(WidgetTheme.warmGray)
                        .lineLimit(1)
                    Text(activity.title)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(WidgetTheme.cream)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(activity.detail)
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(WidgetTheme.cream)
                        .lineLimit(1)
                    Text(activity.occurredAt, style: .relative)
                        .font(.system(size: 9, weight: .medium, design: .rounded))
                        .foregroundStyle(WidgetTheme.warmGray)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(WidgetTheme.cream.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}
