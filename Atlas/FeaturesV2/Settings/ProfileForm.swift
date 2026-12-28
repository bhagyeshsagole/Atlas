import SwiftUI

/// Name, height, weight and the units for the whole app.
struct ProfileForm: View {
    let userId: UUID
    @State private var service = ProfileService.shared
    @State private var name = ""
    @State private var height = ""
    @State private var weight = ""
    @State private var unit = "lb"
    @State private var loadedUnit: String?
    @State private var distance = "km"
    @State private var isLoaded = false

    private var isHeightWrong: Bool { !height.trimmed.isEmpty && ProfileInput.heightCm(height) == nil }
    private var isWeightWrong: Bool { !weight.trimmed.isEmpty && ProfileInput.weightKg(weight, unit: unit, current: service.profile?.weight_kg) == nil }

    var body: some View {
        AtlasForm {
            Section {
                LabeledContent("Name") { TextField("Your name", text: $name).multilineTextAlignment(.trailing).autocorrectionDisabled().textContentType(.name) }
                SettingField(title: "Height", hint: "175 or 5'9\"", text: $height, unit: "cm", keys: .numbersAndPunctuation, problem: isHeightWrong ? "Enter centimeters, or feet and inches such as 5'9\"." : nil)
                SettingField(title: "Weight", hint: unit == "kg" ? "70" : "155", text: $weight, unit: unit, problem: isWeightWrong ? "Check your weight and the selected unit." : nil)
            } footer: { Text("Friends see your name. Height and weight stay with you and the coach you connect.") }
            Section("Units") {
                Picker("Weights", selection: $unit) { Text("Pounds").tag("lb"); Text("Kilograms").tag("kg") }
                Picker("Distances", selection: $distance) { Text("Kilometers").tag("km"); Text("Miles").tag("mi") }
            }
            SaveRow("Save profile", save: save)
        }
        .navigationTitle("Profile").navigationBarTitleDisplayMode(.inline)
        .task {
            guard !isLoaded else { return }
            isLoaded = true
            await service.load(userId: userId)
            guard let profile = service.profile else { return }
            name = profile.display_name
            // Someone who gave these at the start or in Apple Health doesn't type them again.
            let stores = AthleteSession.shared.stores?.account == userId ? AthleteSession.shared.stores : nil
            height = (profile.height_cm ?? stores?.preferences.current.heightCm).map { MealNumbers.text($0) } ?? ""
            if unit != profile.preferred_unit { loadedUnit = profile.preferred_unit }
            unit = profile.preferred_unit
            distance = profile.preferred_distance_unit ?? "km"
            weight = (profile.weight_kg ?? stores?.fuel.weighings.last?.kg).map { ProfileInput.weight($0, unit: unit) } ?? ""
        }
        .onChange(of: unit) { old, new in
            // The text already is in the unit that was loaded.
            guard loadedUnit != new else { loadedUnit = nil; return }
            loadedUnit = nil
            guard let kg = ProfileInput.weightKg(weight, unit: old, current: service.profile?.weight_kg) else { return }
            weight = ProfileInput.weight(kg, unit: new)
        }
    }

    private func save() async throws {
        guard !isHeightWrong, !isWeightWrong else { throw FormProblem("Check the marked measurements before saving.") }
        try await service.save(userId: userId, displayName: name.trimmed, heightCm: ProfileInput.heightCm(height),
                               weightKg: ProfileInput.weightKg(weight, unit: unit, current: service.profile?.weight_kg), preferredUnit: unit, preferredDistanceUnit: distance)
    }
}
