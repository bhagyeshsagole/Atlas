import SwiftUI
import WidgetKit

/// How is today going? The pentagon answers, and the numbers beside it open their pages.
struct TodayGlance: View {
    let snapshot: WidgetSnapshot
    let now: Date
    let size: GlanceSize
    /// The two groups someone chose for the tallest widget.
    var groups: [WidgetTemplateGroupInfo?] = []
    @Environment(\.glance) private var style

    private var today: AthleteGlance? { snapshot.today(at: now) }
    private var food: NutritionDay? { snapshot.nutritionToday }

    var body: some View {
        switch size {
        case .small, .medium: medium
        case .large: large
        case .tall: tall
        }
    }

    // MARK: Medium

    private var medium: some View {
        HStack(spacing: 14) {
            Link(destination: GlanceLink.url("home")) { GlancePentagon(day: today?.day) }
            VStack(alignment: .leading, spacing: 0) {
                TrainingGlanceView(glance: snapshot.athlete, date: now, size: .today)
                Spacer(minLength: 4)
                vitals(isShort: true)
                Spacer(minLength: 4)
                HStack(spacing: 8) {
                    GlanceWeek(kind: .training, days: snapshot.last7Days, now: now, size: 14, showsLetters: false)
                    streak
                }
                Spacer(minLength: 4)
                workout(isShort: true)
            }
        }
        .padding(14)
    }

    @ViewBuilder private var streak: some View {
        if let weeks = snapshot.streak(at: now), weeks > 0 {
            Link(destination: GlanceLink.url("stats")) {
                Text("\(weeks) wk").font(.caption2.monospacedDigit()).foregroundStyle(style.soft).accessibilityLabel(GlanceWords.count(weeks, "week in a row", "weeks in a row"))
            }
        }
    }

    private func vitals(isShort: Bool) -> some View {
        HStack(alignment: .bottom, spacing: 6) {
            Link(destination: GlanceLink.url("stats/sleep")) { GlanceFigure(label: "Sleep", value: snapshot.health?.sleepHours.map { isShort ? $0.formatted(.number.precision(.fractionLength(1))) : GlanceWords.hours($0) }, unit: isShort ? "h" : nil, isSmall: isShort) }
            Link(destination: GlanceLink.url("stats/hrv")) { GlanceFigure(label: "HRV", value: snapshot.health?.hrvMs.map { "\(Int($0.rounded()))" }, unit: "ms", isSmall: isShort) }
            Link(destination: GlanceLink.url("stats/rhr")) { GlanceFigure(label: "Pulse", value: snapshot.health?.rhrBpm.map { "\(Int($0.rounded()))" }, isSmall: isShort) }
            if isShort { Link(destination: GlanceLink.url("nutrition")) { GlanceFigure(label: "kcal", value: food.map { $0.calories.formatted() }, isSmall: true) } }
        }
    }

    @ViewBuilder private func workout(isShort: Bool) -> some View {
        if let last = snapshot.lastWorkout {
            let day = GlanceWords.day(last.endedAt, now: now), length = last.durationMin.map(GlanceWords.minutes)
            Link(destination: last.id.map(GlanceLink.workout) ?? GlanceLink.url("history")) {
                if isShort {
                    HStack(spacing: 5) {
                        Image(systemName: GlanceSport.symbol(last.workoutType)).foregroundStyle(style.words(.training))
                        Text(last.title)
                        Spacer(minLength: 4)
                        Text(day).foregroundStyle(style.soft)
                    }
                    .font(.caption)
                    .lineLimit(1)
                } else {
                    GlanceRow(role: .training, symbol: GlanceSport.symbol(last.workoutType), title: last.title, detail: [day, length].compactMap(\.self).joined(separator: ", "))
                }
            }
        } else {
            Link(destination: GlanceLink.url("workout/start?type=lift")) {
                if isShort { Label("Start a workout", systemImage: "dumbbell").font(.caption).foregroundStyle(style.words(.training)) }
                else { GlanceRow(role: .training, symbol: "dumbbell", title: "Start a workout", detail: "Nothing logged yet") }
            }
        }
    }

    // MARK: Large

    private var large: some View {
        VStack(alignment: .leading, spacing: 0) {
            top
            Spacer(minLength: 8)
            vitals(isShort: false)
            GlanceRule().padding(.vertical, 8)
            foodLine
            GlanceRule().padding(.vertical, 8)
            workout(isShort: false)
        }
        .padding(16)
    }

    private var top: some View {
        HStack(spacing: 16) {
            Link(destination: GlanceLink.url("home")) { GlancePentagon(day: today?.day, size: 9, core: 3) }.frame(maxWidth: 158)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Link(destination: GlanceLink.url("profile")) { GlanceRing(size: 16) }
                    Spacer(minLength: 4)
                    streak
                }
                Spacer(minLength: 0)
                Link(destination: GlanceLink.url("go/recovery")) {
                    if let score = today?.recovery?.score {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("\(score)").font(.system(.largeTitle, weight: .light).monospacedDigit())
                            Text("Recovery").font(.caption).foregroundStyle(style.soft)
                        }
                    } else {
                        Text(TrainingGlanceView(glance: snapshot.athlete, date: now, size: .today).headline).font(.headline)
                    }
                }
                Text(today?.day?.sentence ?? "Open Atlas to load today.").font(.caption).lineLimit(2)
                if let action = today?.actions.first, let name = TrainingGlanceView.actionName(action) {
                    Link(name, destination: action).font(.subheadline.weight(.medium)).foregroundStyle(style.words(.goalStep))
                }
                Spacer(minLength: 0)
                GlanceWeek(kind: .training, days: snapshot.last7Days, now: now, size: 15)
            }
            .minimumScaleFactor(0.8)
        }
    }

    private var foodLine: some View {
        HStack(alignment: .bottom, spacing: 6) {
            Link(destination: GlanceLink.url("nutrition")) { GlanceFigure(label: food.map { $0.calorieGoal > 0 ? "of \($0.calorieGoal.formatted()) kcal" : "kcal" } ?? "kcal", value: food.map { $0.calories.formatted() }) }
            GlanceFigure(label: "Protein", value: food.map { GlanceWords.grams($0.proteinG) }, unit: "g")
            GlanceFigure(label: "Carbs", value: food.map { GlanceWords.grams($0.carbsG) }, unit: "g")
            GlanceFigure(label: "Fiber", value: food.map { GlanceWords.grams($0.fiberG) }, unit: "g")
        }
    }

    // MARK: Tall

    private var tall: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Link(destination: GlanceLink.url("home")) {
                    HStack(spacing: 8) { GlanceRing(size: 18); Text(now, format: .dateTime.weekday(.wide).day().month(.wide)).font(.headline) }
                }
                Spacer(minLength: 8)
                streak
            }
            Spacer(minLength: 8)
            Link(destination: GlanceLink.url("home")) { GlancePentagon(day: today?.day, size: 11, core: 4) }.frame(maxWidth: .infinity)
            Text(today?.day?.sentence ?? "Open Atlas to load today.").font(.subheadline).frame(maxWidth: .infinity).padding(.top, 6)
            Spacer(minLength: 8)
            TrainingGlanceView(glance: snapshot.athlete, date: now, size: .extended)
            GlanceRule().padding(.vertical, 9)
            vitals(isShort: false)
            GlanceRule().padding(.vertical, 9)
            foodLine
            GlanceRule().padding(.vertical, 9)
            workout(isShort: false)
            meal.padding(.top, 8)
            GlanceRule().padding(.vertical, 9)
            HStack(spacing: 12) {
                ForEach(groups.indices, id: \.self) { index in group(groups[index], index) }
            }
        }
        .lineLimit(1)
        .padding(18)
    }

    private var meal: some View {
        HStack(spacing: 8) {
            Link(destination: GlanceLink.url("nutrition")) {
                GlanceRow(role: .energy, symbol: "fork.knife", title: snapshot.lastMeal?.title ?? "No meal logged yet",
                          detail: snapshot.lastMeal.map { "\($0.mealType), \(($0.calories ?? 0).formatted()) kcal, \(GlanceWords.grams($0.proteinG ?? 0)) g protein" })
            }
            Link("Log a meal", destination: GlanceLink.url("nutrition/log")).font(.subheadline.weight(.medium)).foregroundStyle(style.words(.goalStep)).fixedSize()
        }
    }

    private func group(_ group: WidgetTemplateGroupInfo?, _ index: Int) -> some View {
        Link(destination: group.map { GlanceLink.url("workout/group?id=\($0.id.uuidString.lowercased())") } ?? GlanceLink.url("home")) {
            GlanceRow(role: .training, symbol: group == nil ? "folder.badge.plus" : "folder", title: group?.name ?? "Choose group \(index + 1)",
                      detail: group.map { GlanceWords.count($0.templates.count, "template", "templates") } ?? "Edit this widget")
        }
        .frame(maxWidth: .infinity)
    }
}
