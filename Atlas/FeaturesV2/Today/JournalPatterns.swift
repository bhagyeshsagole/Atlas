import SwiftUI

extension DotPicture {
    /// Two piles of days along one scale: mornings after a tag on top, the other mornings below. One dot is one day.
    static func piles(with: [Double], without: [Double], role: DotRole, palette: DotPalette) -> DotPicture {
        let columns = 28, all = with + without, low = all.min() ?? 0, room = max((all.max() ?? 1) - low, 0.0001)
        func piles(_ values: [Double]) -> [Int] {
            var counts = Array(repeating: 0, count: columns)
            for value in values { counts[min(Int((value - low) / room * Double(columns)), columns - 1)] += 1 }
            return counts
        }
        let top = piles(with), bottom = piles(without), high = max(top.max() ?? 0, bottom.max() ?? 0, 4)
        return grid(columns: columns, rows: high * 2 + 1, palette: palette) { x, y in
            if y == high { return nil }
            return y < high ? Cell(role, lit: high - y <= top[x] ? 1 : 0, part: 1) : Cell(role, hint: high * 2 + 1 - y <= bottom[x] ? 1 : 0, part: 2)
        }
    }
}

/// Mornings after a tagged day beside all the others.
struct JournalPatterns: View {
    let stores: AthleteStores
    @State private var tag: JournalTag = .stress
    @State private var vital: Vital = .sleepHours
    private var entries: [JournalEntry] { (stores.journal.state.value ?? []).filter { $0.tag == tag }.sorted { $0.day > $1.day } }

    var body: some View {
        AtlasPage {
            if let series = stores.recovery.vitals[vital] { answer(series) } else {
                EmptyPicture(picture: .piles(with: [], without: [], role: vital.role, palette: Look.shared.palette), sentence: "No readings to compare yet.")
            }
            AtlasPanel {
                VStack(spacing: 8) {
                    choice("Day before") { Picker("Day before", selection: $tag) { ForEach(JournalTag.allCases) { Text($0.rawValue.athleteTitle).tag($0) } } }
                    choice("Next morning") { Picker("Next morning", selection: $vital) { ForEach(Vital.allCases, id: \.self) { Text($0.readingName).tag($0) } } }
                }
            }
            if let series = stores.recovery.vitals[vital] {
                let others = stores.journal.patterns(for: series).filter { $0.tag != tag }
                if !others.isEmpty {
                    AtlasSection("Other tags with enough days") { VStack(spacing: 0) { ForEach(others, id: \.tag) { pattern in Button { tag = pattern.tag } label: { AtlasRow(pattern.tag.rawValue.athleteTitle, opens: true) }.buttonStyle(PressStyle()) } } }
                }
            }
            AtlasSection("Days with this tag") {
                if entries.isEmpty { Text("None yet.").foregroundStyle(AtlasDesign.Ink.secondary) }
                LazyVStack(spacing: 0) {
                    ForEach(entries, id: \.day) { entry in
                        AtlasRow(entry.day.formatted(date: .long, time: .omitted), detail: [entry.region?.rawValue.athleteTitle, entry.note].compactMap(\.self).joined(separator: ", "), value: entry.level.map { "\($0) of 5" })
                    }
                }
            }
        }
        .navigationTitle("Journal patterns").navigationBarTitleDisplayMode(.inline)
    }

    private func choice(_ title: String, @ViewBuilder picker: () -> some View) -> some View {
        HStack { Text(title); Spacer(minLength: 8); picker().labelsHidden() }.frame(minHeight: 44)
    }

    @ViewBuilder private func answer(_ series: DailyVital) -> some View {
        let result = TagPattern.find(tag, in: stores.journal.state.value ?? [], journaled: stores.journal.journaled, against: series), groups = groups(series)
        let picture = DotPicture.piles(with: groups.with, without: groups.without, role: vital.role, palette: Look.shared.palette)
        VStack(alignment: .leading, spacing: 12) {
            switch result {
            case .ready(let comparison):
                let difference = comparison.difference
                PageLead(picture: picture, meaning: "\(comparison.withTag) mornings after a tagged day above, \(comparison.without) others below", figure: comparison.isClear ? vital.amount(abs(difference)) : "About the same", note: comparison.isClear ? (difference >= 0 ? "higher" : "lower") : nil,
                         sentence: comparison.isClear ? "\(vital.readingName) on mornings after a day with \(tag.rawValue.athleteTitle.lowercased())." : "No clear difference between the two groups.")
                Text("One dot is one morning, from low on the left to high on the right. The full dots on top are the \(comparison.withTag) mornings after the tag, below are \(comparison.without) others. A pattern can’t tell you the cause.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
            case .insufficientData(let days, let required):
                PageLead(picture: picture, meaning: "Not enough days yet", sentence: "\(required - days) more \(required - days == 1 ? "day" : "days") and you can compare. Each group needs five finished entries with a reading the next morning.")
            default:
                EmptyPicture(picture: picture, sentence: "Finish a journal entry and record a reading the next morning to start a comparison.")
            }
        }
    }

    /// Values of mornings whose day before has a finished entry.
    private func groups(_ series: DailyVital) -> (with: [Double], without: [Double]) {
        let calendar = Calendar.current, tagged = Set(entries.map { calendar.startOfDay(for: $0.day) })
        var with: [Double] = [], without: [Double] = []
        for sample in series.days where !sample.isSubstitute {
            guard let day = calendar.date(byAdding: .day, value: -1, to: sample.day), stores.journal.journaled.contains(day) else { continue }
            if tagged.contains(day) { with.append(sample.value) } else { without.append(sample.value) }
        }
        return (with, without)
    }
}
