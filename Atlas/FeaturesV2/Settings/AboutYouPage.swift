import SwiftUI

/// What comparisons, safety checks and the colors need. Everything can stay empty.
struct AboutYouPage: View {
    let stores: AthleteStores
    @State private var year = ""
    @State private var height = ""

    private var yearBorn: Int? { ProfileInput.birthYear(year) }
    private var tall: Double? { ProfileInput.heightCm(height) }

    var body: some View {
        AtlasForm {
            Section {
                SexPicker(preferences: stores.preferences)
                SettingField(title: "Year of birth", hint: "2001", text: $year, keys: .numberPad, problem: year.trimmed.isEmpty || yearBorn != nil ? nil : "Enter a year with four digits.")
                if ProfileService.shared.profile?.height_cm == nil {
                    SettingField(title: "Height", hint: "175 or 5'9\"", text: $height, unit: "cm", keys: .numbersAndPunctuation, problem: height.trimmed.isEmpty || tall != nil ? nil : "Enter centimeters, or feet and inches such as 5'9\".")
                }
            } footer: {
                Text("Rankings compare your lifts and runs with people of your sex and age. A weight goal uses your age and height to stay within a safe range. The colors of the app follow your sex. Friends don’t see any of this.")
            }
            if HealthKitService.shared.isAvailable, stores.preferences.current.sex == nil || stores.preferences.current.birthYear == nil {
                Section { HealthFill(stores: stores, title: "Fill in from Apple Health") }
            }
        }
        .navigationTitle("About you").navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: show)
        .onChange(of: stores.preferences.current) { show() }
        .onChange(of: year) { if year.trimmed.isEmpty || yearBorn != nil { stores.preferences.change { $0.birthYear = yearBorn } } }
        .onChange(of: height) { if height.trimmed.isEmpty || tall != nil { stores.preferences.change { $0.heightCm = tall } } }
    }

    /// Keeps what is being typed, and shows what arrived from Health or another phone.
    private func show() {
        let choice = stores.preferences.current
        if yearBorn != choice.birthYear { year = choice.birthYear.map(String.init) ?? "" }
        if tall != choice.heightCm { height = choice.heightCm.map { MealNumbers.text($0) } ?? "" }
    }
}

/// Three answers, or none yet. The colors of the app follow at once.
struct SexPicker: View {
    let preferences: PreferenceStore

    var body: some View {
        Picker("Sex", selection: Binding { preferences.current.sex } set: { sex in preferences.change { $0.sex = sex } }) {
            if preferences.current.sex == nil { Text("Not set").tag(Sex?.none) }
            Text("Female").tag(Sex?.some(.female))
            Text("Male").tag(Sex?.some(.male))
            Text("Other").tag(Sex?.some(.other))
        }
        .accessibilityIdentifier("about.sex")
    }
}

/// Asks Apple Health for the facts about the person. Health shows its own page only for what it hasn't been asked before.
struct HealthFill: View {
    let stores: AthleteStores
    let title: String
    var done: () -> Void = {}
    @State private var isAsking = false
    @State private var isMissing = false

    var body: some View {
        VStack(alignment: .leading, spacing: AtlasDesign.Space.tight) {
            Button(title) {
                isAsking = true
                Task {
                    defer { isAsking = false }
                    try? await HealthKitService.shared.requestAuthorization()
                    await stores.preferences.fillFromHealth()
                    isMissing = stores.preferences.current.sex == nil
                    done()
                }
            }
            .buttonStyle(AtlasActionStyle(emphasis: .secondary, showsProgress: isAsking)).disabled(isAsking).accessibilityIdentifier("about.health")
            if isMissing { Text("Apple Health has no answer, or Atlas may not read it. You can fill it in here.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary) }
        }
    }
}
