import SwiftUI

/// Whether food is part of the day, and the daily targets.
struct FoodSettings: View {
    let account: UUID

    var body: some View {
        AtlasForm {
            if let stores = AthleteSession.shared.stores, stores.account == account {
                Section {
                    SettingToggle("Track food", isOn: Binding { stores.preferences.current.tracksFood } set: { isOn in stores.preferences.change { $0.tracksFood = isOn } })
                } footer: { Text("When this is off, Today shows no meals or targets. What you logged stays, and you can turn it back on.") }
            }
            NutritionGoalsSection(userId: account)
        }
        .navigationTitle("Food").navigationBarTitleDisplayMode(.inline)
    }
}

/// The daily targets as a section of a form.
struct NutritionGoalsSection: View {
    let userId: UUID
    @State private var service = NutritionService.shared
    @State private var input = NutritionGoalInput()
    @State private var wasTried = false
    @State private var isLoaded = false

    var body: some View {
        let wrong = wasTried ? input.invalid() : []
        Section {
            SettingField(title: "Energy", hint: "2200", text: $input.calories, unit: "kcal", keys: .numberPad, problem: wrong.contains(.calories) ? "Enter calories as a positive whole number." : nil)
            SettingField(title: "Protein", hint: "140", text: $input.protein, unit: "g", keys: .numberPad, problem: wrong.contains(.protein) ? "Enter protein as a positive whole number." : nil)
            SettingField(title: "Fiber", hint: "Optional", text: $input.fiber, unit: "g", keys: .numberPad, problem: wrong.contains(.fiber) ? "Enter fiber as a positive whole number." : nil)
        } header: { Text("Daily targets") } footer: { Text("A weight goal sets its own energy and protein for each week.") }
        .task {
            guard !isLoaded else { return }
            isLoaded = true
            await service.loadToday(userId: userId)
            if let goals = service.goals { input = NutritionGoalInput(calories: "\(goals.daily_calorie_target)", protein: "\(goals.daily_protein_target_g)", fiber: goals.daily_fiber_target_g.map(String.init) ?? "") }
        }
        SaveRow("Save targets", save: save)
    }

    private func save() async throws {
        wasTried = true
        guard let goals = input.goals() else { throw FormProblem("Check the marked targets.") }
        try await service.saveGoals(userId: userId, calorieTarget: goals.calories, proteinTargetG: goals.protein, fiberTargetG: goals.fiber)
        if let stores = AthleteSession.shared.stores, stores.account == userId { await stores.fuel.load() }
    }
}
