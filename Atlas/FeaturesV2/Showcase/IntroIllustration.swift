import SwiftUI

/// These are illustrations only. Their data never enters the athlete's stores.
struct IntroIllustration: View, Equatable {
    let card: IntroCard
    let units: IntroUnits
    let clock: IntroPlayback?
    let manual: Bool
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.card == rhs.card && lhs.units == rhs.units && lhs.clock === rhs.clock && lhs.manual == rhs.manual
    }

    var body: some View {
        let scene = IntroScene(units: units, time: manual ? ShowcaseTuning.end : clock?.elapsed ?? 0)
        VStack(alignment: .leading, spacing: 18) {
            switch card {
            case .day: scene.day
            case .goal: scene.goal
            case .notes: scene.notes
            case .history: scene.history
            case .recovery: scene.recovery
            case .strength: scene.strength
            case .food: scene.food
            }
        }
        .frame(width: ShowcaseTuning.width, height: ShowcaseTuning.height)
        .foregroundStyle(AtlasDesign.Ink.primary)
        .monospacedDigit()
        .lineLimit(1)
    }
}

@MainActor struct IntroScene {
    typealias Tune = ShowcaseTuning
    let units: IntroUnits
    let time: Double
    var palette: DotPalette { Look.shared.palette }

    /// How far one of several parts is, when they light up one after the other.
    func part(_ index: Int, of count: Int) -> Double {
        let all = Tune.light.upperBound - Tune.light.lowerBound, each = min(all / Double(count) * 1.4, all), step = (all - each) / Double(max(count - 1, 1))
        return Tune.ease((time - Tune.light.lowerBound - Double(index) * step) / each)
    }

    // MARK: - The day and the goal

    @ViewBuilder var day: some View {
        let sides: [(role: DotRole, symbol: String, value: Double)] = [(.sleep, "moon", 0.94), (.energy, "fork.knife", 0.7), (.protein, "leaf", 0.82), (.training, "dumbbell", 1), (.goalStep, "flag", 1)]
        let middle = part(5, of: 6)
        DotPicture.Still(picture: .pentagon(size: 11, core: 4, parts: sides.enumerated().map { .init($1.role, $1.value * part($0, of: 6)) }, body: [.init(.hrv, middle), .init(.breathing, middle), .init(.pulse, middle)], palette: palette))
            .frame(maxWidth: .infinity, maxHeight: 268)
        HStack(spacing: 14) {
            ForEach(Array(sides.enumerated()), id: \.offset) { index, side in PartBadge(role: side.role, symbol: side.symbol, isOn: part(index, of: 6) > 0.5) }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder var goal: some View {
        let count = 10, reached = Int((6 * part(0, of: 1)).rounded())
        let weeks = (1...count).map { week in
            let mark: GoalMark? = week == 4 || week == 8 || week == count ? GoalMark(expected: 7, measured: week <= reached ? 7.2 : nil, isLowerBetter: false) : nil
            return GoalWeek(number: week, slots: (0..<7).map { week <= reached && ($0 + week) % 7 != 2 ? .done : .ahead }, needed: 5, mark: mark, result: week <= reached ? .reached : .ahead)
        }
        DotPicture.Still(picture: .goal(GoalPlan(id: UUID(), kind: .sleep, startedOn: .now, start: 6.5, target: 7.5, weeks: weeks), palette: palette))
            .frame(maxWidth: .infinity, maxHeight: 268)
        Text(reached == 0 ? "Start" : "Week \(reached) of \(count)").font(.headline).frame(maxWidth: .infinity)
    }

    // MARK: - The body and food

    @ViewBuilder var recovery: some View {
        let shift = part(0, of: 1)
        DotPicture.Still(picture: .levels([(.hrv, 1.7 * shift), (.pulse, -1.4 * shift), (.breathing, 0.1)], palette: palette)).frame(maxWidth: .infinity, maxHeight: 130)
        VStack(spacing: 0) {
            AtlasRow("Heart rate variability", detail: "Higher than usual", value: "68 ms")
            AtlasRow("Resting pulse", detail: "Lower than usual", value: "52 bpm")
            AtlasRow("Breathing", detail: "As usual", value: "14.2 a minute")
        }
    }

    @ViewBuilder var food: some View {
        let meals: [(kcal: Int, protein: Double)] = [(520, 32), (680, 47), (740, 53)]
        let shown = (0..<3).filter { part($0, of: 3) > 0.35 }.map { meals[$0] }, kcal = shown.map(\.kcal).reduce(0, +)
        DotPicture.Still(picture: .meals(shown.map(\.kcal), target: 2_200, protein: shown.map(\.protein), proteinTarget: 150, palette: palette)).frame(maxWidth: .infinity, maxHeight: 96)
        Figure(value: (2_200 - kcal).formatted(), note: "kcal left")
        VStack(spacing: 0) {
            ForEach(0..<3, id: \.self) { index in
                AtlasRow(["Breakfast", "Lunch", "Dinner"][index], value: "\(meals[index].kcal) kcal").opacity(part(index, of: 3) > 0.35 ? 1 : 0.3)
            }
        }
    }
}
