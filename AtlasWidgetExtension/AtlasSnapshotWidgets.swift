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
        completion(AtlasSnapshotEntry(date: Date(), snapshot: WidgetSnapshotStore.load()?.on(.now) ?? (context.isPreview ? .placeholder : nil)))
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
            ],
            athlete: .placeholder
        )
    }
}

extension AthleteGlance {
    /// Only for the widget gallery, which the system redacts or labels as a preview.
    static var placeholder: AthleteGlance {
        AthleteGlance(
            asOf: Date(),
            day: Day(corners: [
                .init(name: "sleep", share: 0.92, isDone: true, isOver: false), .init(name: "energy", share: 0.84, isDone: false, isOver: false),
                .init(name: "protein", share: 0.72, isDone: false, isOver: false), .init(name: "training", share: 1, isDone: true, isOver: false),
                .init(name: "goalStep", share: 0.4, isDone: false, isOver: false)
            ], signs: [.init(name: "hrv", share: 0.62), .init(name: "breathing", share: 0.5), .init(name: "restingPulse", share: 0.7)], isComplete: false),
            recovery: Recovery(score: 72, band: "steady", confidence: "high"), load: "usual", streakWeeks: 6
        )
    }
}

extension WidgetFamily {
    var glance: GlanceSize {
        switch self {
        case .systemSmall: .small
        case .systemMedium: .medium
        case .systemLarge: .large
        default: .tall
        }
    }
}

/// The frame around every widget: the person's colors, their family's size and the background of the app.
struct SnapshotFrame<Content: View>: View {
    let snapshot: WidgetSnapshot?
    /// Some widgets have something to say before anyone signed in.
    var needsAccount = true
    @ViewBuilder let content: (GlanceSize) -> Content
    @Environment(\.widgetFamily) private var family

    var body: some View {
        GlanceSurface(colors: snapshot?.athlete?.colors, background: snapshot?.athlete?.background) {
            Group { if snapshot == nil && needsAccount { GlanceSignedOut() } else { content(family.glance).privacySensitive(needsAccount) } }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .containerBackground(for: .widget) { GlanceRoom(colors: snapshot?.athlete?.colors, background: snapshot?.athlete?.background) }
    }
}

struct TemplateQuickStartWidget: Widget {
    let kind = "Atlas.TemplateQuickStart.v4"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: AtlasSnapshotProvider()) { entry in
            SnapshotFrame(snapshot: entry.snapshot) { TemplatesGlance(templates: entry.snapshot?.templates ?? [], size: $0) }
        }
        .configurationDisplayName("Start a routine")
        .description("Start one of the routines you used last.")
        .supportedFamilies([.systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

struct QuickStartWidget: Widget {
    let kind = "Atlas.WorkoutQuickStart.Small.v3"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: AtlasSnapshotProvider()) { entry in
            SnapshotFrame(snapshot: entry.snapshot, needsAccount: false) { _ in StartGlance() }
        }
        .configurationDisplayName("Start a workout")
        .description("Start lifting, stretching, climbing or running.")
        .supportedFamilies([.systemSmall])
        .contentMarginsDisabled()
    }
}

struct StreakWidget: Widget {
    let kind = "StreakWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: AtlasSnapshotProvider()) { entry in
            SnapshotFrame(snapshot: entry.snapshot) { StreakGlance(snapshot: entry.snapshot, now: entry.date, size: $0) }
                .widgetURL(URL(string: "atlas://stats"))
        }
        .configurationDisplayName("Training streak")
        .description("Your weeks in a row and the days you trained.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

struct NutritionWidget: Widget {
    let kind = "Atlas.Nutrition.v4"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: AtlasSnapshotProvider()) { entry in
            SnapshotFrame(snapshot: entry.snapshot) { FoodGlance(snapshot: entry.snapshot, now: entry.date, size: $0) }
                .widgetURL(URL(string: "atlas://nutrition"))
        }
        .configurationDisplayName("Food")
        .description("Energy and protein today, and the days you were in range.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

struct DailyAthleteProfileWidget: Widget {
    let kind = "Atlas.Today.v4"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: AtlasSnapshotProvider()) { entry in
            SnapshotFrame(snapshot: entry.snapshot) { size in
                if let snapshot = entry.snapshot { TodayGlance(snapshot: snapshot, now: entry.date, size: size) }
            }
        }
        .configurationDisplayName("Today")
        .description("Your day as a pentagon, with recovery, food and your last workout.")
        .supportedFamilies([.systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

struct WeeklyAthleteProfileWidget: Widget {
    let kind = "Atlas.ThisWeek.v4"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: AtlasSnapshotProvider()) { entry in
            SnapshotFrame(snapshot: entry.snapshot) { size in
                if let snapshot = entry.snapshot { WeekGlance(snapshot: snapshot, now: entry.date, size: size) }
            }
        }
        .configurationDisplayName("This week")
        .description("Training and food from Monday to Sunday, with your averages.")
        .supportedFamilies([.systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

struct SocialActivityWidget: Widget {
    let kind = "Atlas.SocialActivity.v4"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: AtlasSnapshotProvider()) { entry in
            SnapshotFrame(snapshot: entry.snapshot) { FriendsGlance(activities: entry.snapshot?.socialActivities ?? [], now: entry.date, size: $0) }
        }
        .configurationDisplayName("Friends")
        .description("Workouts, meals and sleep that you and your friends share.")
        .supportedFamilies([.systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}
