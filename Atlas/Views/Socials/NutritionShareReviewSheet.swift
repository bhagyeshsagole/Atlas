import SwiftUI

struct NutritionShareReviewSheet: View {
    let share: SocialShare
    @State var payload: NutritionSharePayload
    let userId: String
    private let types = ["breakfast", "lunch", "dinner", "snack", "pre_workout", "post_workout"]

    var body: some View {
        ShareReview(share: share, title: "Review meal", from: "Logged for you by", accept: "Log this meal", payload: .nutrition(payload), canAccept: !payload.description.trimmed.isEmpty, userId: userId) {
            Section("Meal") {
                TextField("What was it?", text: $payload.description, axis: .vertical)
                Picker("Type", selection: $payload.meal_type) { ForEach(types, id: \.self) { Text($0.athleteTitle).tag($0) } }
            }
            Section("Nutrition") {
                amount("Energy", "kcal", Binding(get: { payload.calories.map(Double.init) }, set: { payload.calories = $0.map { Int($0) } }))
                amount("Protein", "g", $payload.protein_g)
                amount("Carbs", "g", $payload.carbs_g)
                amount("Fat", "g", $payload.fat_g)
            }
        }
    }

    private func amount(_ name: String, _ unit: String, _ value: Binding<Double?>) -> some View {
        LabeledContent(name) {
            HStack(spacing: 4) {
                TextField("0", value: value, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing).accessibilityLabel(name)
                Text(unit).foregroundStyle(AtlasDesign.Ink.secondary)
            }
        }
    }
}
