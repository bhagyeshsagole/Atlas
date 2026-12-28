import SwiftUI

/// Asks for the facts that Apple Health couldn't fill in. The pentagon already wears the colors that belong to the answer.
struct AboutPrimer: View {
    let stores: AthleteStores
    let onContinue: () -> Void
    @State private var year = ""
    @State private var height = ""
    @State private var weight = ""

    private var preferences: PreferenceStore { stores.preferences }
    private var unit: MassUnit { stores.strength.unit }
    private var isYearWrong: Bool { !year.trimmed.isEmpty && ProfileInput.birthYear(year) == nil }
    private var isHeightWrong: Bool { !height.trimmed.isEmpty && ProfileInput.heightCm(height) == nil }
    private var isWeightWrong: Bool { !weight.trimmed.isEmpty && ProfileInput.weightKg(weight, unit: unit.rawValue) == nil }

    /// Someone who answered on another phone, or whose Health app knows the answer, doesn't see this page.
    static func isNeeded(_ stores: AthleteStores?) -> Bool { stores != nil && stores?.preferences.current.sex == nil }

    var body: some View {
        PermissionPage(picture: .sample(DotPalette(colors: preferences.colors)), title: "About you",
                       introduction: "Atlas uses this for its colors, your rankings and safe weight goals. Friends never see it.") {
            row { SexPicker(preferences: preferences).pickerStyle(.menu).labelsHidden().frame(maxWidth: .infinity, alignment: .trailing).overlay(alignment: .leading) { Text("Sex").accessibilityHidden(true) } }
            row { SettingField(title: "Year of birth", hint: "2001", text: $year, keys: .numberPad, problem: isYearWrong ? "Enter a year with four digits." : nil) }
            row { SettingField(title: "Height", hint: "175 or 5'9\"", text: $height, unit: "cm", keys: .numbersAndPunctuation, problem: isHeightWrong ? "Enter centimeters, or feet and inches such as 5'9\"." : nil) }
            row { SettingField(title: "Weight", hint: unit == .kg ? "70" : "155", text: $weight, unit: unit.rawValue, problem: isWeightWrong ? "Check your weight and its unit." : nil) }
        } note: {
            Text("You can change this under Settings, About you.")
        } actions: {
            Button("Continue") { save(); onContinue() }
                .buttonStyle(AtlasActionStyle(emphasis: .primary)).disabled(preferences.current.sex == nil || isYearWrong || isHeightWrong || isWeightWrong).accessibilityIdentifier("about.continue")
            Button("Skip for now", action: onContinue).buttonStyle(AtlasActionStyle(emphasis: .secondary)).accessibilityIdentifier("about.skip")
        }
        .scrollDismissesKeyboard(.interactively)
        .animation(.smooth(duration: 0.24), value: preferences.colors)
        .onAppear(perform: show)
    }

    private func row(@ViewBuilder _ content: () -> some View) -> some View {
        content().padding(.vertical, AtlasDesign.Space.related).frame(minHeight: 48)
            .overlay(alignment: .bottom) { Rectangle().fill(AtlasDesign.Ink.rule).frame(height: 0.5) }
    }

    private func show() {
        let choice = preferences.current
        year = choice.birthYear.map(String.init) ?? ""
        height = (ProfileService.shared.profile?.height_cm ?? choice.heightCm).map { MealNumbers.text($0) } ?? ""
        weight = (stores.fuel.weighings.last?.kg ?? ProfileService.shared.profile?.weight_kg).map { ProfileInput.weight($0, unit: unit.rawValue) } ?? ""
    }

    private func save() {
        preferences.change { choice in
            choice.birthYear = ProfileInput.birthYear(year) ?? choice.birthYear
            choice.heightCm = ProfileInput.heightCm(height) ?? choice.heightCm
        }
        let last = stores.fuel.weighings.last?.kg
        if let kg = ProfileInput.weightKg(weight, unit: unit.rawValue, current: last), kg != last { stores.fuel.logWeight(kg: kg) }
    }
}
