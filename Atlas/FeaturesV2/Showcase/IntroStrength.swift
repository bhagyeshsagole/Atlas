import SwiftUI

extension IntroScene {
    @ViewBuilder var strength: some View {
        let weights: [Double] = units.kg ? [70, 72.5, 75, 75, 77.5, 80, 82.5, 85] : [155, 160, 165, 165, 170, 175, 180, 185]
        let shown = max(1, Int((Double(weights.count) * part(0, of: 1)).rounded())), best = shown == weights.count
        Text("Bench press").font(.headline)
        DotPicture.Still(picture: .columns(weights.enumerated().map { index, weight in
            .init(index < shown ? 0.3 + 0.7 * (weight - weights[0]) / (weights[7] - weights[0]) : nil, best && index == 7 ? .breathing : .training)
        }, rows: 12, thick: 3, gap: 1, palette: palette)).frame(maxWidth: .infinity, maxHeight: 170)
        Figure(value: "\(Words.tenth(weights[shown - 1])) \(units.unit)", note: best ? "for 8 reps, a new best" : "for 8 reps")
    }
}
