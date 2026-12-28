import SwiftUI

extension IntroScene {
    @ViewBuilder var notes: some View {
        let weights = units.kg ? [85, 60, 55] : [185, 135, 120], reps = [8, 10, 12]
        VStack(alignment: .leading, spacing: 8) {
            ForEach(0..<3, id: \.self) { index in
                Text("\(["bench", "row", "lat pulldown"][index]) \(weights[index]) 3x\(reps[index])").font(.body.monospaced()).opacity(part(index, of: 3) > 0.5 ? 1 : 0.5)
            }
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading).background(AtlasDesign.Ink.recessed, in: .rect(cornerRadius: 22))
        DotPicture.Still(picture: sets(reps.enumerated().map { ($1, part($0, of: 3)) })).frame(maxWidth: .infinity, maxHeight: 110)
        Figure(value: "\(Int((Double(units.volume) * part(2, of: 3)).rounded()).formatted()) \(units.unit)", note: "moved in 9 sets", isSmall: true)
    }

    /// Three exercises with three sets each, one dot for a rep.
    private func sets(_ lifts: [(reps: Int, share: Double)]) -> DotPicture {
        .grid(columns: 29, rows: 12, palette: palette) { x, y in
            guard x % 10 != 9 else { return nil }
            let lift = x / 10, set = x % 10 / 3, rep = 11 - y, shown = Double(set) < lifts[lift].share * 3
            return .init(.training, lit: shown && rep < lifts[lift].reps ? 1 : 0, shade: set % 2 == 0 ? 0.34 : 0.5)
        }
    }

    @ViewBuilder var history: some View {
        let entries: [(name: String, detail: String, value: String, picture: DotPicture)] = [
            ("Run", "Today, from Apple Health", units.distance, .distance(units.miles ? 5 : 8, palette: palette)),
            ("Upper body", "Yesterday, logged in Atlas", "9 sets", sets([(8, 1), (10, 1), (12, 1)])),
            ("Bouldering", "Friday, logged in Atlas", "7 sends", .climbs([(1, true), (2, true), (1, true), (4, false), (3, true), (1, true), (5, true), (2, true), (6, false)], palette: palette)),
        ]
        ForEach(Array(entries.enumerated()), id: \.offset) { index, entry in
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.name).font(.headline)
                        Text(entry.detail).font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
                    }
                    Spacer()
                    Text(entry.value)
                }
                DotPicture.Still(picture: entry.picture).frame(height: 42)
            }
            .opacity(part(index, of: 3))
        }
    }
}
