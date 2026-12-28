import SwiftUI

/// Where you train, which plates are there, and how Atlas estimates strength.
struct GymSettings: View {
    @Bindable var store: StrengthStore
    @State private var editing: GymProfile?
    @State private var removing: GymProfile?
    @State private var mass = ""

    var body: some View {
        AtlasForm {
            Section("Current gym") {
                if store.gyms.isEmpty {
                    Button("Set up my gym") { editing = store.gym }
                    Text("Until you add a gym, Atlas assumes a full gym with \(store.unit.rawValue) plates.")
                        .font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
                }
                ForEach(store.gyms, id: \.id) { gym in
                    HStack {
                        Button {
                            store.gymID = gym.id
                            HapticPlayer.shared.play(.confirm)
                        } label: {
                            HStack {
                                if store.gym.id == gym.id { Image(systemName: "checkmark") }
                                Text(gym.name)
                                Spacer()
                            }.contentShape(Rectangle())
                        }.accessibilityAddTraits(store.gym.id == gym.id ? .isSelected : [])
                        Button("Edit") { editing = gym }
                    }.buttonStyle(.borderless)
                    .swipeActions {
                        Button("Delete", role: .destructive) { removing = gym }
                    }
                }
                Menu("Add gym") {
                    ForEach(GymProfile.Kind.allCases, id: \.self) { kind in
                        Button(kind.rawValue.athleteTitle) {
                            editing = .preset(kind, name: "", unit: store.unit)
                        }
                    }
                }
            }
            Section("Strength estimates") {
                Picker("Formula", selection: $store.formula) {
                    ForEach(OneRepMax.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }
                Text(store.formula.method).font(.footnote)
                TextField("Body weight in \(store.unit.rawValue)", text: $mass).keyboardType(.decimalPad)
                if let value = TypedNumber.value(mass), value > 0, value < 2000 {
                    Button("Save body weight") {
                        store.bodyweightKg = store.unit.kg(value)
                        HapticPlayer.shared.play(.confirm)
                    }.disabled(store.bodyweightKg == store.unit.kg(value))
                } else if !mass.isEmpty { Text("Enter a positive weight under 2,000 \(store.unit.rawValue).") }
                if store.bodyweightKg != nil {
                    Button("Clear body weight", role: .destructive) { store.bodyweightKg = nil; mass = "" }
                }
            }
        }
        .navigationTitle("Gyms and plates")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if let kg = store.bodyweightKg {
                mass = store.unit.from(kg: kg).formatted(.number.grouping(.never).precision(.fractionLength(0...2)))
            }
        }
        .sheet(item: $editing) { gym in
            NavigationStack {
                GymEditor(gym: gym) { updated in
                    store.save(updated)
                    store.gymID = updated.id
                }
            }
            .tint(AtlasDesign.Ink.primary).presentationBackground { AtlasRoom(isCalm: true) }
        }
        .alert("Delete this gym and its setup notes?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { gym in
            Button("Delete gym", role: .destructive) { store.remove(gym) }
            Button("Cancel", role: .cancel) {}
        }
    }
}

private struct GymEditor: View {
    @State var gym: GymProfile
    let save: (GymProfile) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var weight = ""

    var body: some View {
        AtlasForm {
            TextField("Gym name", text: $gym.name)
            Picker("Bar", selection: $gym.bar) {
                ForEach(BarKind.common, id: \.self) { bar in
                    Text("\(bar.name), \(bar.weight.formatted()) \(bar.unit.rawValue)").tag(bar)
                }
            }
            Section("Individual plates") {
                Picker("Rack", selection: $gym.rack.unit) {
                    Text("Pounds").tag(MassUnit.lb)
                    Text("Kilograms").tag(MassUnit.kg)
                }
                ForEach(gym.rack.plates.keys.sorted(by: >), id: \.self) { size in
                    Stepper("\(size.formatted()) \(gym.rack.unit.rawValue) × \(gym.rack.plates[size] ?? 0)",
                            value: Binding(get: { gym.rack.plates[size] ?? 0 }, set: { gym.rack.plates[size] = $0 }), in: 0...40)
                }
                HStack {
                    TextField("Plate weight", text: $weight).keyboardType(.decimalPad)
                    if let size = TypedNumber.value(weight), (0.01...250).contains(size), gym.rack.plates[size] == nil {
                        Button("Add pair") { gym.rack.plates[size] = 2; weight = "" }
                    }
                }
            }
            Section("Equipment") {
                ForEach(Equipment.allCases) { item in
                    Toggle(item.rawValue.athleteTitle, isOn: Binding(get: { gym.equipment.contains(item) }, set: {
                        if $0 { gym.equipment.insert(item) } else { gym.equipment.remove(item) }
                    }))
                }
            }
        }
        .navigationTitle("Gym setup")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    gym.name = gym.name.trimmed
                    save(gym)
                    dismiss()
                }.disabled(gym.name.trimmed.isEmpty)
            }
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        }
    }
}
