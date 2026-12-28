import SwiftUI

extension DotPicture {
    /// A bar from nothing to today's strength. What was there on the first day is pale and low, and what came on top is full and stands higher, so it reads without color. A loss leaves an open end.
    static func thenAndNow(_ first: Double, _ now: Double, palette: DotPalette) -> DotPicture {
        let columns = 30, most = max(first, now, 0.001)
        let old = Int((first / most * Double(columns)).rounded()), new = Int((now / most * Double(columns)).rounded())
        return grid(columns: columns, rows: 4, palette: palette) { x, y in
            guard y >= 2 || (old..<max(new, old)).contains(x) else { return nil }
            return x >= new ? Cell(.training, hint: x < old ? 1 : 0) : Cell(.training, lit: 1, part: x < old ? 1 : 2, shade: x < old ? 0.86 : 0.2)
        }
    }
}

/// Where each lift started and where it is, with the dates under both ends.
struct ThenAndNowBox: View {
    let stores: AthleteStores
    @State private var lifts: [ThenAndNow] = []
    @State private var showsAll = false
    private static let few = 4

    var body: some View {
        AtlasBox("Where you started and where you are") {
            if lifts.isEmpty {
                Text("Log the same lift on two days, and Atlas shows both here with their dates.").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
            } else {
                VStack(spacing: AtlasDesign.Space.group) {
                    ForEach(showsAll ? lifts : Array(lifts.prefix(Self.few))) { lift in
                        NavigationLink { LiftProgress(stores: stores, id: lift.lift) } label: { ThenAndNowRow(stores: stores, lift: lift) }.buttonStyle(PressStyle())
                    }
                }
                if lifts.count > Self.few {
                    Button(showsAll ? "Show fewer" : "Show all \(lifts.count) lifts") { withAnimation(.smooth) { showsAll.toggle() } }.buttonStyle(WordsStyle())
                }
                Text("Each number is the most you could lift once, estimated from your sets.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
            }
        }
        .task(id: stores.history.revision) {
            let log = stores.history.current
            lifts = ThenAndNow.all(log.log, names: log.exercises.mapValues(\.name), now: .now)
        }
    }
}

private struct ThenAndNowRow: View {
    let stores: AthleteStores
    let lift: ThenAndNow

    private func load(_ kg: Double) -> String { GoalWords.load(kg, stores) }
    /// The difference of the two rounded numbers on screen.
    private var change: String {
        let unit = stores.strength.unit, step = unit == .lb ? 1.0 : 0.5
        func shown(_ kg: Double) -> Double { (unit.from(kg: kg) / step).rounded() * step }
        let gained = shown(lift.now.kg) - shown(lift.first.kg)
        return gained == 0 ? "Same" : "\(gained > 0 ? "+" : "\u{2212}")\(Words.tenth(abs(gained))) \(unit.rawValue)"
    }

    private func end(_ title: String, _ mark: ThenAndNow.Mark, _ side: HorizontalAlignment) -> some View {
        VStack(alignment: side, spacing: 0) {
            Text(load(mark.kg)).font(.title3.weight(side == .leading ? .light : .medium).monospacedDigit())
            Text("\(title) \(GoalWords.pastDate(mark.date))").font(.footnote.monospacedDigit()).foregroundStyle(AtlasDesign.Ink.secondary)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(lift.name).font(.headline)
                Spacer(minLength: 8)
                Text(change).font(.headline.monospacedDigit()).fixedSize()
                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(AtlasDesign.Ink.secondary.opacity(0.6))
            }
            DotPicture.still(.thenAndNow(lift.first.kg, lift.now.kg, palette: Look.shared.palette)).frame(maxWidth: .infinity)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top) {
                    end("Started", lift.first, .leading)
                    Spacer(minLength: 12)
                    end("Now,", lift.now, .trailing)
                }
                VStack(alignment: .leading, spacing: 6) {
                    end("Started", lift.first, .leading)
                    end("Now,", lift.now, .leading)
                }
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(lift.name). Started \(GoalWords.pastDate(lift.first.date)) with \(load(lift.first.kg)). Now \(load(lift.now.kg)), \(GoalWords.pastDate(lift.now.date)). \(change).")
    }
}

/// What the colors of the body mean, for the states that are on it right now.
struct BodyLegend: View {
    let marks: [MuscleMark]

    private var entries: [(name: String, cell: DotPicture.Cell)] {
        let states = marks.map(\.state)
        var found: [(String, DotPicture.Cell)] = []
        if states.contains(.stronger) { found.append(("Stronger", .init(.training, lit: 1, shade: 0.35))) }
        if states.contains(.weaker) { found.append(("Weaker", .init(.breathing, lit: 1, shade: 0.45))) }
        if states.contains(.tooClose) { found.append(("About the same", .init(.protein, lit: 1, shade: 0.8))) }
        if states.contains(where: { if case .learning = $0 { true } else { $0 == .startingMark } }) { found.append(("Too early to say", .init(.training, hint: 1))) }
        if marks.count < BodyMap.muscles.count { found.append(("Not trained yet", .init(.training))) }
        return found
    }

    var body: some View {
        ChipFlow(spacing: 14) {
            ForEach(entries, id: \.name) { entry in
                HStack(spacing: 6) {
                    DotPicture.still(.grid(columns: 2, rows: 2, palette: Look.shared.palette) { _, _ in entry.cell }).frame(width: 18, height: 18)
                    Text(entry.name).font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine).accessibilityLabel("The colors: " + entries.map(\.name).joined(separator: ", "))
    }
}
