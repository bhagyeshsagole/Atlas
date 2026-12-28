import SwiftUI

/// What an entry looks like when it fills no part of the day: a meal without a food target, a drink, a weigh-in or a tag.
struct EntryPicture: View {
    let stores: AthleteStores
    let entries: [AskEntry]
    let isSaved: Bool

    var body: some View {
        let macros = macros
        if macros.contains(where: { $0.grams > 0 }) { food(macros) } else if let entry = entries.first {
            switch entry.what {
            case .drink(let kind, _): drinks(kind, on: entry.day)
            case .weight(let kg): weight(kg)
            case .tag(let tag): days(tag, until: entry.day)
            case .food, .night, .workout: EmptyView()
            }
        }
    }

    private var macros: [(name: String, grams: Double, role: DotRole)] {
        var sums = [0.0, 0, 0]
        for entry in entries { if case .food(_, _, let protein, let carbs, let fat) = entry.what { sums = [sums[0] + protein, sums[1] + carbs, sums[2] + fat] } }
        return [("Protein", sums[0], .protein), ("Carbs", sums[1], .energy), ("Fat", sums[2], .goalStep)]
    }

    /// The three nutrients on one scale. The dots are half as big until the meal is saved.
    private func food(_ macros: [(name: String, grams: Double, role: DotRole)]) -> some View {
        let most = max(macros.map(\.grams).max() ?? 1, 1)
        return VStack(alignment: .leading, spacing: AtlasDesign.Space.related) {
            ForEach(macros, id: \.name) { macro in
                VStack(alignment: .leading, spacing: 5) {
                    line(macro.name, "\(Words.whole(macro.grams)) g")
                    DotView(picture: .bar(isSaved ? macro.grams / most : 0, macro.role, dots: 36, usual: isSaved ? nil : macro.grams / most, palette: Look.shared.palette)).frame(maxWidth: .infinity).accessibilityHidden(true)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// Every dot is the same amount, so a glass always looks the same.
    private func drinks(_ kind: IntakeEntry.Kind, on day: Date) -> some View {
        let each = kind == .caffeine ? 10.0 : 50, before = stores.fuel.total(kind, on: day)
        let new = isSaved ? 0 : entries.reduce(0.0) { sum, entry in if case .drink(kind, let amount) = entry.what { sum + amount } else { sum } }
        let full = Int((before / each).rounded()), count = min(Int(((before + new) / each).rounded()), 240), columns = 24
        return VStack(alignment: .leading, spacing: 6) {
            line("\(kind == .caffeine ? "Caffeine" : "Water") \(Words.day(day).lowercasedDay)", "\(Words.whole(before + new)) \(kind.quantityUnit)")
            DotView(picture: .grid(columns: columns, rows: max((count + columns - 1) / columns, 1), palette: Look.shared.palette) { x, y in
                let place = y * columns + x
                return place < count ? .init(kind == .caffeine ? .energy : .protein, lit: place < full ? 1 : 0, hint: place < full ? 0 : 1) : nil
            })
            .frame(maxWidth: .infinity).accessibilityHidden(true)
            Text("One dot is \(Words.whole(each)) \(kind.quantityUnit).").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func weight(_ kg: Double) -> some View {
        let past = stores.fuel.weighings.suffix(isSaved ? 14 : 13).map { (day: $0.day, kg: $0.kg) }, all = isSaved ? past : past + [(entries[0].day, kg)]
        if all.count > 1 {
            DotChart(bars: all.map { .init($0.kg, name: $0.day.formatted(.dateTime.month(.abbreviated).day()), text: GoalWords.load($0.kg, stores)) }, role: .goalStep, form: .level, name: "Your last weigh-ins", tallest: 110, chosen: .constant(nil))
        }
    }

    /// Two weeks, with a dot for every day that has the tag.
    private func days(_ tag: JournalTag, until day: Date) -> some View {
        let calendar = Calendar.current, dates = (0..<14).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: day) }
        let marked = dates.map { date in stores.journal.entries(on: date).contains { $0.tag == tag } }, count = marked.count(where: \.self) + (isSaved || marked.last == true ? 0 : 1)
        return VStack(alignment: .leading, spacing: 6) {
            line(tag.rawValue.athleteTitle, "\(count) of 14 days")
            DotView(picture: .grid(columns: 14, rows: 1, palette: Look.shared.palette) { x, _ in .init(.sleep, lit: marked[x] ? 1 : 0, hint: x == 13 && !marked[x] ? 1 : 0) }).frame(maxWidth: .infinity).accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }

    private func line(_ name: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(name)
            Spacer(minLength: 8)
            Text(value).fontWeight(.medium).monospacedDigit()
        }
        .font(.subheadline)
    }
}
