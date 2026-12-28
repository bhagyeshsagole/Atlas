import SwiftUI

/// How the kinds of training look and read everywhere.
enum WorkoutLook {
    static func symbol(_ type: String) -> String {
        switch type {
        case "lift": "dumbbell"
        case "run": "figure.run"
        case "swim": "figure.pool.swim"
        case "cycle": "figure.outdoor.cycle"
        case "climb": "figure.climbing"
        case "stretch": "figure.flexibility"
        case "yoga": "figure.mind.and.body"
        case "hike": "figure.hiking"
        case "walk": "figure.walk"
        default: "figure.mixed.cardio"
        }
    }

    /// The name of a filter or a group of workouts.
    static func group(_ type: String) -> String {
        switch type {
        case "all": "All"
        case "lift": "Lifting"
        case "run": "Runs"
        case "swim": "Swims"
        case "cycle": "Rides"
        case "climb": "Climbing"
        case "stretch": "Stretching"
        case "yoga": "Yoga"
        case "hike": "Hikes"
        case "walk": "Walks"
        default: "Other"
        }
    }

    static func when(_ date: Date) -> String { "\(Words.day(date)), \(Words.time(date))" }
    /// Under a heading such as "This week", where the weekday is enough.
    static func whenThisWeek(_ date: Date) -> String {
        let calendar = Calendar.current
        return calendar.isDateInToday(date) || calendar.isDateInYesterday(date) ? when(date) : "\(date.formatted(.dateTime.weekday(.wide))), \(Words.time(date))"
    }
    static func length(_ seconds: Int?) -> String? { seconds.flatMap { $0 >= 60 ? Words.minutes($0 / 60) : nil } }
}

/// Small labels with their values, side by side as far as the width allows.
struct Facts: View {
    struct Fact: Identifiable {
        let label: String, value: String
        var id: String { label }
        init(_ label: String, _ value: String) { (self.label, self.value) = (label, value) }
        /// Nothing without a value, so pages never show a dash.
        init?(_ label: String, _ value: String?) { guard let value else { return nil }; self.init(label, value) }
    }

    let facts: [Fact]
    init(_ facts: [Fact?]) { self.facts = facts.compactMap(\.self) }

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 16, alignment: .topLeading)], alignment: .leading, spacing: 16) {
            ForEach(facts) { fact in
                VStack(alignment: .leading, spacing: 2) {
                    Text(fact.label).font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary)
                    Text(fact.value).font(.title3.weight(.regular).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .foregroundStyle(AtlasDesign.Ink.primary)
    }
}

/// One workout in a list.
struct WorkoutLine: View {
    let type: String, title: String, detail: String
    var value: String?
    var opens = true

    var body: some View { AtlasRow(title, detail: detail, value: value, opens: opens) { PartBadge(role: .training, symbol: WorkoutLook.symbol(type), size: 36) } }
}

extension DotPicture {
    /// A lift session: one column for each set, one dot for each rep. The gaps separate the exercises.
    static func lift(_ exercises: [[(reps: Int, isWarmup: Bool)]], palette: DotPalette) -> DotPicture {
        let tall = 10
        var columns: [(reps: Int, isWarmup: Bool, exercise: Int)?] = []
        for (index, sets) in exercises.enumerated() where !sets.isEmpty {
            if !columns.isEmpty { columns.append(nil) }
            columns += sets.map { ($0.reps, $0.isWarmup, index) }
        }
        return grid(columns: max(columns.count, 28), rows: tall, palette: palette) { x, y in
            guard columns.indices.contains(x), let column = columns[x] else { return Cell(.training) }
            return Cell(.training, lit: tall - y <= max(min(column.reps, tall), 1) ? 1 : 0, part: column.exercise + 1, shade: column.isWarmup ? 0.75 : 0.46 - 0.16 * Double(column.exercise % 2))
        }
    }

    /// A distance: ten dots for each kilometer or mile, one column after the other. Long ones count in fives.
    static func distance(_ units: Double, palette: DotPalette) -> DotPicture {
        let each = units > 30 ? 0.5 : 0.1, dots = Int((units / each).rounded())
        return grid(columns: max((dots + 9) / 10, 28), rows: 10, palette: palette) { x, y in Cell(.training, lit: x * 10 + (9 - y) < dots ? 1 : 0) }
    }

    /// One dot for each minute.
    static func minutes(_ minutes: Int, palette: DotPalette) -> DotPicture {
        let rows = 6
        return grid(columns: max((min(minutes, 300) + rows - 1) / rows, 28), rows: rows, palette: palette) { x, y in Cell(.training, lit: x * rows + (rows - 1 - y) < minutes ? 1 : 0) }
    }

    /// One column for each climb, one dot for each try. Sends are full, tries without a send stay light.
    static func climbs(_ climbs: [(attempts: Int, isSent: Bool)], palette: DotPalette) -> DotPicture {
        columns((0..<max(climbs.count, 14)).map { index in
            guard climbs.indices.contains(index) else { return Column(nil, .training) }
            let height = Double(min(max(climbs[index].attempts, 1), 6)) / 6
            return climbs[index].isSent ? Column(height, .training, part: index + 1) : Column(nil, .training, usual: 0...height, part: index + 1)
        }, rows: 6, thick: 1, gap: 1, palette: palette)
    }

    /// How many workouts each week had, the newest week on the right.
    static func weeks(_ counts: [Int], palette: DotPalette) -> DotPicture {
        columns(counts.map { Column($0 == 0 ? nil : min(Double($0) / 7, 1), .training) }, rows: 7, thick: 2, gap: 1, palette: palette)
    }

    /// A day of food: energy above, protein below. Each meal is a block, and the light dots reach to the target.
    static func meals(_ kcal: [Int], target: Int?, protein: [Double], proteinTarget: Int?, palette: DotPalette) -> DotPicture {
        let columns = 28
        func blocks(_ values: [Double], _ target: Double?) -> (dots: [Int?], goal: Int) {
            let most = max(values.reduce(0, +), target ?? 0, 1)
            var dots = [Int?](repeating: nil, count: columns), sum = 0.0
            for (index, value) in values.enumerated() where value > 0 {
                let from = Int((sum / most * Double(columns)).rounded())
                sum += value
                for x in from..<max(from + 1, Int((sum / most * Double(columns)).rounded())) where x < columns { dots[x] = index }
            }
            return (dots, target.map { Int(($0 / most * Double(columns)).rounded()) } ?? 0)
        }
        let energy = blocks(kcal.map(Double.init), target.map(Double.init)), grams = blocks(protein, proteinTarget.map(Double.init))
        return grid(columns: columns, rows: 8, palette: palette) { x, y in
            guard y != 5 else { return nil }
            let band = y < 5 ? energy : grams, meal = band.dots[x]
            return Cell(y < 5 ? .energy : .protein, lit: meal == nil ? 0 : 1, hint: x < band.goal ? 0.6 : 0, part: (meal ?? 0) + (y < 5 ? 1 : 20), shade: (meal ?? 0) % 2 == 0 ? 0.42 : 0.66)
        }
    }
}
