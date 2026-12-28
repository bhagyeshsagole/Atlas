import SwiftUI

struct CragPage: View {
    let store: ClimbingStore
    @State var place: String
    @State private var reading: CragConditions?
    @State private var failed: Problem?
    @State private var busy = false
    @State private var temp = ""
    @State private var humidity = ""
    @State private var wind = ""
    @State private var friction: CragConditions.Friction?
    @State private var rain: Bool?

    var body: some View {
        AtlasForm {
            Section("Crag") {
                TextField("Location", text: $place)
                    .disabled(busy)
                    .onChange(of: place) { _, _ in reading = nil; failed = nil }
                if case .needsSetup = failed {
                    Text("Enter the conditions you observed.")
                } else {
                    Button(failed == nil ? "Check weather" : "Try weather again") {
                        Task { await weather() }
                    }.disabled(place.trimmed.isEmpty || busy)
                    if busy { ProgressView("Checking conditions") }
                    if let failed {
                        Text(failed == .unreadable ? "No match for this place. Check the name or enter your own observations." :
                                "Couldn’t load the weather. You can still add your own observations.")
                    }
                }
            }
            if let reading, let credit = reading.credit {
                Section("Weather") {
                    Text(reading.found ?? reading.place).font(.headline)
                    Link(destination: credit.legalPage) {
                        AsyncImage(url: credit.markForLight) { phase in
                            if let mark = phase.image {
                                mark.resizable().scaledToFit().frame(height: 24).accessibilityLabel(credit.name)
                            } else { Text(credit.name) }
                        }
                    }
                    conditions(reading)
                    Text("Weather readings stay on this screen. Only observations you enter below are saved.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
                }
            }
            Section("Your observations") {
                Picker("Friction", selection: $friction) {
                    Text("Unrated").tag(nil as CragConditions.Friction?)
                    ForEach(CragConditions.Friction.allCases, id: \.self) { Text($0.rawValue.capitalized).tag(Optional($0)) }
                }
                TextField("Temperature in °C", text: $temp).keyboardType(.numbersAndPunctuation)
                TextField("Humidity in percent", text: $humidity).keyboardType(.decimalPad)
                TextField("Wind in km/h", text: $wind).keyboardType(.decimalPad)
                Picker("Rain in the last day", selection: $rain) {
                    Text("Unknown").tag(nil as Bool?)
                    Text("Yes").tag(Optional(true))
                    Text("No").tag(Optional(false))
                }
                if !valid { Text("Check the numbers. Humidity runs from 0 to 100 and wind speed can’t be negative.") }
            }
            FormAction("Save observations", isReady: valid && !place.trimmed.isEmpty && !(temp.isEmpty && humidity.isEmpty && wind.isEmpty && rain == nil && friction == nil)) {
                store.save(CragConditions(date: .now, place: place.trimmed, celsius: TypedNumber.value(temp),
                                          humidity: TypedNumber.value(humidity), windKph: TypedNumber.value(wind),
                                          rainedWithinADay: rain, friction: friction))
                temp = ""
                humidity = ""
                wind = ""
                rain = nil
                friction = nil
                HapticPlayer.shared.play(.confirm)
            }
            let notes = store.cragNotes.filter { $0.place.localizedCaseInsensitiveCompare(place.trimmed) == .orderedSame }
            if !notes.isEmpty {
                Section("Past observations") {
                    ForEach(notes.indices, id: \.self) { i in
                        DisclosureGroup(WorkoutLook.when(notes[i].date)) { conditions(notes[i]) }
                    }
                }
            }
        }
        .navigationTitle("Crag conditions").navigationBarTitleDisplayMode(.inline)
    }

    private var valid: Bool {
        (temp.isEmpty || TypedNumber.value(temp) != nil) &&
        (humidity.isEmpty || TypedNumber.value(humidity).map { (0...100).contains($0) } == true) &&
        (wind.isEmpty || (TypedNumber.value(wind) ?? -1) >= 0)
    }
    private func weather() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        switch await store.conditions(at: place.trimmed) {
        case .success(let data):
            if data.credit == nil { failed = .unreadable }
            else { reading = data; failed = nil }
        case .failure(let error): failed = error
        }
    }
    @ViewBuilder private func conditions(_ value: CragConditions) -> some View {
        if let friction = value.friction { LabeledContent("Friction", value: friction.rawValue.capitalized) }
        if let t = value.celsius { LabeledContent("Temperature", value: "\(t.formatted()) °C") }
        if let h = value.humidity { LabeledContent("Humidity", value: "\(h.formatted())%") }
        if let w = value.windKph { LabeledContent("Wind", value: "\(w.formatted()) km/h") }
        if let r = value.rainedWithinADay { LabeledContent("Rain in the last day", value: r ? "Yes" : "No") }
    }
}
