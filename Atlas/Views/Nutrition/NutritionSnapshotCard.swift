import SwiftUI

// MARK: - NutritionSnapshotCard
// Drawn offscreen by ImageRenderer and shared as a picture, so it uses no glass.

struct NutritionSnapshotCard: View {

    let dateLabel: String               // "Wed, 3 Jun 2026"  |  "June 2026"
    let dateSubtitle: String?           // nil for a day
    let calories: Int
    let calorieGoal: Int?               // nil for the average of a month
    let protein: Double
    let carbs: Double
    let fat: Double
    let fiber: Double
    let sugar: Double
    let sodium: Double
    let scoreValue: Int?                // nil hides the score
    let scoreLabel: String?
    let scoreColor: Color?
    let statusPhrases: [(String, Color)]

    private var palette: DotPalette { Look.shared.palette }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Atlas").font(AtlasDesign.TypeStyle.wordmark)
                Spacer()
                VStack(alignment: .trailing, spacing: 0) {
                    Text(dateLabel)
                    if let dateSubtitle { Text(dateSubtitle).foregroundStyle(AtlasDesign.Ink.secondary) }
                }
                .font(.subheadline)
            }
            DotPicture.Still(picture: .meals([calories], target: calorieGoal, protein: [protein], proteinTarget: nil, palette: palette), use: DisplayUse.now(false)).frame(height: 104).padding(.vertical, 28)
            Figure(value: Words.whole(Double(calories)), note: calorieGoal.map { "of \(Words.whole(Double($0))) kcal" } ?? "kcal")
            VStack(spacing: 0) {
                HStack(spacing: 0) { fact("Protein", protein); fact("Carbs", carbs); fact("Fat", fat) }
                HStack(spacing: 0) { fact("Fiber", fiber); fact("Sugar", sugar); fact("Sodium", sodium, "mg") }.padding(.top, 16)
            }
            .padding(.top, 24)
            Spacer(minLength: 0)
            if let scoreValue, let scoreLabel, !statusPhrases.isEmpty {
                Text("\(scoreValue) of 100, \(scoreLabel.lowercased())").font(.headline)
                Text(statusPhrases.prefix(3).map(\.0).formatted(.list(type: .and, width: .narrow))).font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
            }
        }
        .foregroundStyle(AtlasDesign.Ink.primary)
        .padding(28)
        .frame(width: 400, height: 560)
        .background { AtlasRoom() }
        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        // The picture has one size, whatever text size the person reads with.
        .dynamicTypeSize(.large)
    }

    private func fact(_ label: String, _ amount: Double, _ unit: String = "g") -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
            Text("\(Words.whole(amount.rounded())) \(unit)").font(.title3.monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
