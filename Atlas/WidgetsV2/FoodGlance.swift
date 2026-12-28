import SwiftUI
import WidgetKit

/// How much is left to eat today? Energy and protein fill up toward their targets.
struct FoodGlance: View {
    let snapshot: WidgetSnapshot?
    let now: Date
    let size: GlanceSize
    @Environment(\.glance) private var style

    private var today: NutritionDay? { snapshot?.nutritionToday }

    var body: some View {
        switch size {
        case .small: small
        case .medium: medium
        case .large, .tall: large
        }
    }

    private var energy: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let today {
                Text(today.calories.formatted()).font(.system(size == .small ? .title : .largeTitle, weight: .light).monospacedDigit())
                Text(today.calorieGoal > 0 ? "of \(today.calorieGoal.formatted()) kcal" : "kcal, no target yet").font(.caption).foregroundStyle(style.soft)
            } else {
                Text("Open Atlas to load your food.").font(.subheadline)
            }
        }
        .lineLimit(today == nil ? 3 : 1)
        .minimumScaleFactor(0.7)
        .accessibilityElement(children: .combine)
    }

    private func bar(_ role: DotRole, _ value: Double?, _ target: Double?, dots: Int) -> some View {
        let share = value.flatMap { value in target.flatMap { $0 > 0 ? value / $0 : nil } } ?? 0
        return GlanceDots(picture: .bar(share, role, dots: dots, rows: 2, palette: style.palette)).accessibilityHidden(true)
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 0) {
            energy
            Spacer(minLength: 6)
            VStack(spacing: 5) {
                bar(.energy, today.map { Double($0.calories) }, today.map { Double($0.calorieGoal) }, dots: 18)
                bar(.protein, today?.proteinG, today.map { Double($0.proteinGoalG) }, dots: 18)
            }
            Spacer(minLength: 6)
            HStack(spacing: 6) {
                GlanceFigure(label: "Protein", value: today.map { GlanceWords.grams($0.proteinG) }, unit: "g")
                GlanceFigure(label: "Fiber", value: today.map { GlanceWords.grams($0.fiberG) }, unit: "g")
            }
        }
        .padding(14)
    }

    private var medium: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) { energy; Spacer(minLength: 8); log }
            Spacer(minLength: 6)
            VStack(spacing: 5) {
                bar(.energy, today.map { Double($0.calories) }, today.map { Double($0.calorieGoal) }, dots: 42)
                bar(.protein, today?.proteinG, today.map { Double($0.proteinGoalG) }, dots: 42)
            }
            Spacer(minLength: 6)
            macros
        }
        .padding(14)
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) { energy; Spacer(minLength: 8); log }
            Spacer(minLength: 6)
            VStack(spacing: 4) {
                bar(.energy, today.map { Double($0.calories) }, today.map { Double($0.calorieGoal) }, dots: 48)
                bar(.protein, today?.proteinG, today.map { Double($0.proteinGoalG) }, dots: 48)
            }
            Spacer(minLength: 6)
            macros
            GlanceRule().padding(.vertical, 7)
            GlanceMonth(role: .energy, now: now, size: 25, form: { .init(food: day($0)?.status) }) { GlanceDay.Form(food: day($0)?.status).food }
        }
        .padding(16)
    }

    private var macros: some View {
        HStack(spacing: 6) {
            GlanceFigure(label: today.map { $0.proteinGoalG > 0 ? "of \($0.proteinGoalG) g protein" : "Protein" } ?? "Protein", value: today.map { GlanceWords.grams($0.proteinG) }, unit: "g")
            GlanceFigure(label: "Carbs", value: today.map { GlanceWords.grams($0.carbsG) }, unit: "g")
            GlanceFigure(label: "Fiber", value: today.map { GlanceWords.grams($0.fiberG) }, unit: "g")
        }
    }

    private func day(_ date: Date) -> NutritionDay? { snapshot?.nutrition30d.first { Calendar.current.isDate($0.date, inSameDayAs: date) } }

    private var log: some View {
        Link(destination: GlanceLink.url("nutrition/log")) {
            Label("Log a meal", systemImage: "plus")
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 13)
                .frame(minHeight: 34)
                .background(style.isOnBlack ? Color.white.opacity(0.2) : .white.opacity(0.5), in: .capsule)
        }
    }
}
