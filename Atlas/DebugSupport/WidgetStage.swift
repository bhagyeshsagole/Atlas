#if DEBUG
import SwiftUI
import WidgetKit

/// Every widget and session at the sizes of a phone, for screenshots. `ATLAS_OPEN` picks the group.
struct WidgetStage: View {
    let stores: AthleteStores
    let open: String

    private var small: Bool { (UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen.bounds.width }.first ?? 402) < 390 }
    private var wide: CGFloat { small ? 321 : 338 }
    private var low: CGFloat { small ? 148 : 158 }
    private var high: CGFloat { small ? 324 : 354 }
    private var snapshot: WidgetSnapshot { .stage(stores) }
    private var isFlat: Bool { open.hasSuffix("flat") }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                switch open.replacing("flat", with: "") {
                case "today":
                    frame(wide, low) { TodayGlance(snapshot: snapshot, now: .now, size: .medium) }
                    frame(wide, high) { TodayGlance(snapshot: snapshot, now: .now, size: .large) }
                case "tall": frame(wide, 760) { TodayGlance(snapshot: snapshot, now: .now, size: .tall, groups: [snapshot.templateGroups?.first, nil]) }
                case "week":
                    frame(wide, low) { WeekGlance(snapshot: snapshot, now: .now, size: .medium) }
                    frame(wide, high) { WeekGlance(snapshot: snapshot, now: .now, size: .large) }
                case "tallweek": frame(wide, 760) { WeekGlance(snapshot: snapshot, now: .now, size: .tall) }
                case "food":
                    HStack(spacing: 14) { frame(low, low) { FoodGlance(snapshot: snapshot, now: .now, size: .small) }; frame(low, low) { StreakGlance(snapshot: snapshot, now: .now, size: .small) } }
                    frame(wide, low) { FoodGlance(snapshot: snapshot, now: .now, size: .medium) }
                    frame(wide, high) { FoodGlance(snapshot: snapshot, now: .now, size: .large) }
                case "streak":
                    HStack(spacing: 14) { frame(low, low) { StartGlance() }; frame(low, low) { GroupGlance(group: snapshot.templateGroups?.first, size: .small) } }
                    frame(wide, low) { StreakGlance(snapshot: snapshot, now: .now, size: .medium) }
                    frame(wide, high) { StreakGlance(snapshot: snapshot, now: .now, size: .large) }
                case "start":
                    frame(wide, low) { TemplatesGlance(templates: snapshot.templates, size: .medium) }
                    frame(wide, low) { GroupGlance(group: snapshot.templateGroups?.first, size: .medium) }
                    frame(wide, high) { TemplatesGlance(templates: snapshot.templates, size: .large) }
                case "friends":
                    frame(wide, low) { FriendsGlance(activities: snapshot.socialActivities ?? [], now: .now, size: .medium) }
                    frame(wide, high) { FriendsGlance(activities: snapshot.socialActivities ?? [], now: .now, size: .large) }
                    frame(wide, low) { FriendsGlance(activities: [], now: .now, size: .medium) }
                case "empty":
                    let blank = WidgetSnapshot(generatedAt: .now, weeklyStreak: 0, last7Days: snapshot.last7Days.map { .init(date: $0.date, workoutTypes: []) }, monthDays: [], templates: [], nutrition7d: [], nutrition30d: [])
                    frame(wide, low) { TodayGlance(snapshot: blank, now: .now, size: .medium) }
                    HStack(spacing: 14) { frame(low, low) { FoodGlance(snapshot: blank, now: .now, size: .small) }; frame(low, low) { StreakGlance(snapshot: blank, now: .now, size: .small) } }
                    HStack(spacing: 14) { frame(low, low) { GlanceSignedOut() }; frame(low, low) { GroupGlance(group: nil, size: .small) } }
                    frame(wide, low) { WeekGlance(snapshot: blank, now: .now, size: .medium) }
                    frame(wide, low) { TemplatesGlance(templates: [], size: .medium) }
                case "lock": lock
                case "island": island
                default: Text("today, tall, week, tallweek, food, streak, start, friends, empty, lock, island")
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
        }
        .background(isFlat ? Color(red: 0.16, green: 0.2, blue: 0.3) : Color(white: 0.82))
    }

    private func frame(_ width: CGFloat, _ height: CGFloat, @ViewBuilder _ content: () -> some View) -> some View {
        GlanceSurface(colors: Look.shared.colors.rawValue, background: Look.shared.background?.rawValue, content: content)
            .frame(width: width, height: height, alignment: .topLeading)
            .background { if isFlat { Color.white.opacity(0.12) } else { GlanceRoom(colors: Look.shared.colors.rawValue, background: Look.shared.background?.rawValue) } }
            .clipShape(.rect(cornerRadius: 24))
            .environment(\.widgetRenderingMode, isFlat ? .accented : .fullColor)
    }

    private var lock: some View {
        VStack(spacing: 14) {
            HStack(spacing: 20) {
                GlanceSurface(isOnBlack: true) { TrainingGlanceView(glance: snapshot.athlete, date: .now, size: .circular) }.frame(width: 72, height: 72)
                GlanceSurface(isOnBlack: true) { TrainingGlanceView(glance: snapshot.athlete, date: .now, size: .lock) }.frame(width: 160, height: 72)
            }
            .environment(\.widgetRenderingMode, .vibrant)
            .padding()
            .background(Color(red: 0.2, green: 0.26, blue: 0.36), in: .rect(cornerRadius: 24))
            ForEach(Array(LiveSession.samples.enumerated()), id: \.offset) { _, session in
                SessionLockScreen(session: session).frame(width: wide + 34).glassEffect(.regular, in: .rect(cornerRadius: 24))
            }
        }
    }

    private var island: some View {
        ForEach(Array(LiveSession.samples.enumerated()), id: \.offset) { _, session in
            GlanceSurface(colors: Look.shared.colors.rawValue, isOnBlack: true) {
                VStack(spacing: 14) {
                    HStack { IslandLeading(session: session); Spacer(); IslandTrailing(session: session) }.padding(.horizontal, 10).frame(width: 240, height: 37).background(.black, in: .capsule)
                    IslandMinimal(session: session).frame(width: 37, height: 37).background(.black, in: .circle)
                    LiveSessionLines(session: session).padding(20).frame(width: wide + 34).background(.black, in: .rect(cornerRadius: 40))
                }
            }
        }
    }
}

extension LiveSession {
    static var samples: [LiveSession] {
        typealias Row = State.SetRow
        let rows = [Row(setNumber: 1, weightLb: 185, reps: 8, isDone: true), Row(setNumber: 2, weightLb: 185, reps: 8, isDone: true), Row(setNumber: 3, weightLb: 190, reps: 6, isDone: true), Row(setNumber: 4, isDone: false)]
        let log = [State.ExerciseLogEntry(exerciseName: "Bench press", sets: 3, reps: 22), .init(exerciseName: "Incline dumbbell press", sets: 0, reps: 0)]
        var lift = State(currentExercise: "Bench press", totalSets: 3, totalReps: 22, setsCompleted: 1, totalSetsPlanned: 5, currentExerciseSets: rows, exerciseLog: log, colors: Look.shared.colors.rawValue)
        let start = Date.now.addingTimeInterval(-1_520)
        var all = [LiveSession(name: "Push day", startedAt: start, state: lift)]
        lift.timer = SessionTimer(kind: .rest, startedAt: .now.addingTimeInterval(-40), endsAt: .now.addingTimeInterval(80))
        all.append(LiveSession(name: "Push day", startedAt: start, state: lift))
        let climbs = [State.ClimbRow(id: UUID(), grade: "V5", color: "Yellow", attempts: 4, result: "project", resultLabel: "Project"), .init(id: UUID(), grade: "V4", color: "Blue", attempts: 2, result: "send", resultLabel: "Send"), .init(id: UUID(), grade: "V3", color: "Pink", attempts: 1, result: "flash", resultLabel: "Flash")]
        all.append(LiveSession(name: "Bouldering", startedAt: start, state: State(activityKind: "climb", currentExercise: "V5", totalSets: 0, totalReps: 0, setsCompleted: 2, totalSetsPlanned: 3, currentExerciseSets: [], exerciseLog: [], climbSends: 2, climbAttempts: 7, climbTop: "V4", recentClimbs: climbs, colors: Look.shared.colors.rawValue)))
        all.append(LiveSession(name: "Run", startedAt: start, state: State(activityKind: "run", currentExercise: "", totalSets: 0, totalReps: 0, setsCompleted: 0, totalSetsPlanned: 0, currentExerciseSets: [], exerciseLog: [], colors: Look.shared.colors.rawValue)))
        return all
    }
}

extension WidgetSnapshot {
    /// The scene's own glance, with made-up rows around it.
    @MainActor static func stage(_ stores: AthleteStores) -> WidgetSnapshot {
        let calendar = Calendar.current, today = calendar.startOfDay(for: .now)
        let week = calendar.mondayWeek(of: .now)?.start ?? today, month = calendar.dateInterval(of: .month, for: .now)?.start ?? today
        func dates(_ start: Date, _ count: Int) -> [Date] { (0..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: start) } }
        let types = [["lift"], [], ["run"], ["lift", "run"], [], ["climb"], []], states = ["green", "yellow", "green", "red", "green", "inProgress", "noData"]
        func day(_ date: Date) -> DaySummary {
            let index = calendar.component(.day, from: date) % 7, isOver = date <= today
            return DaySummary(date: date, workoutTypes: isOver ? types[index] : [], lastWorkoutType: isOver ? types[index].last : nil, nutritionStatus: isOver ? (date == today ? "inProgress" : states[index]) : "noData")
        }
        func food(_ date: Date) -> NutritionDay {
            NutritionDay(date: date, calories: date <= today ? 1_640 : 0, proteinG: 118, carbsG: 190, fatG: 55, fiberG: 21, calorieGoal: 2_300, proteinGoalG: 160, fiberGoalG: 30, status: day(date).nutritionStatus ?? "noData")
        }
        let templates = [("Push day", "lift", 6), ("Easy run", "run", 0), ("Lower body and core", "lift", 7), ("Mobility", "stretch", 8), ("Bouldering", "climb", 0)].map { TemplateInfo(id: UUID(), name: $0.0, workoutType: $0.1, exerciseCount: $0.2) }
        let friends = [("Alex", "workout", "Upper body", "54 min"), ("Sam", "meal", "Lunch", "620 kcal"), ("Maya", "sleep", "Sleep", "7 h 48")].enumerated().map { index, row in
            SocialActivityInfo(id: "\(index)", kind: row.1, friendId: UUID(), itemId: UUID(), friendName: row.0, title: row.2, detail: row.3, occurredAt: .now.addingTimeInterval(-1_800 * Double(index * 3 + 1)))
        }
        return WidgetSnapshot(
            generatedAt: .now, weeklyStreak: 6,
            lastWorkout: LastWorkoutInfo(id: UUID(), title: "Push day", workoutType: "lift", endedAt: .now.addingTimeInterval(-86_000), durationMin: 58, exercises: []),
            last7Days: dates(week, 7).map(day), monthDays: dates(month, calendar.component(.day, from: .now)).map(day), templates: templates,
            templateGroups: [WidgetTemplateGroupInfo(id: UUID(), name: "Upper and lower", templates: Array(templates.prefix(4)))],
            nutritionToday: food(today), nutrition7d: dates(week, 7).map(food), nutrition30d: dates(month, calendar.component(.day, from: .now)).map(food),
            health: HealthToday(date: today, sleepHours: 7.6, hrvMs: 62, rhrBpm: 52),
            weeklyHealth: HealthWeekly(averageSleepHours: 7.3, averageHRVMs: 60, averageRHRBpm: 54, averageCalories: 2_080, averageProteinG: 148, workoutCount: 4, activeMinutes: 236),
            recentWorkouts: [("Push day", "lift", 58), ("Easy run", "run", 36), ("Bouldering", "climb", 92)].enumerated().map { WidgetWorkoutInfo(id: UUID(), title: $1.0, workoutType: $1.1, startedAt: .now.addingTimeInterval(-86_400 * Double($0 + 1)), durationMin: $1.2) },
            socialActivities: friends, lastMeal: WidgetMealInfo(id: UUID(), mealType: "Lunch", title: "Chicken rice bowl", loggedAt: .now, calories: 620, proteinG: 46), athlete: stores.glance()
        )
    }
}
#endif
