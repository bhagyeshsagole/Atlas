import SwiftUI

extension MealMemory.Item {
    var nutritionLine: String {
        let parts = [kcal.map { "\($0.formatted()) kcal" },
                     proteinG.map { "\($0.formatted(.number.precision(.fractionLength(0...1)))) g protein" }]
        let text = parts.compactMap { $0 }.joined(separator: ", ")
        return text.isEmpty ? "No estimate" : text
    }
    func copyForLog(on target: Date) -> Self {
        .init(id: UUID(), name: name, mealType: mealType, date: target, kcal: kcal,
              proteinG: proteinG, carbsG: carbsG, fatG: fatG, fiberG: fiberG)
    }
}

private extension MealTemplate {
    func item(on date: Date) -> MealMemory.Item {
        MealMemory.Item(id: id, name: name, mealType: mealType, date: date, kcal: Int(kcal.rounded()),
                        proteinG: proteinG, carbsG: carbsG, fatG: fatG)
    }
}

struct MealLibrary: View {
    let stores: AthleteStores
    let target: Date
    var now = Date.now
    var onLogged: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var editing: MealMemory.Item?
    @State private var template: MealTemplate?
    @State private var newTemplate: MealMemory.Item?
    @State private var from = Calendar.current.date(byAdding: .day, value: -1, to: .now) ?? .now
    @State private var copies: [MealMemory.Item] = []
    @State private var copying = false
    @State private var logged: String?
    @State private var removing: MealTemplate?
    @State private var sent = Set<UUID>()
    private var fuel: FuelStore { stores.fuel }

    var body: some View {
        let frequent = fuel.memory.frequent(now: now)
        AtlasPage {
            if let logged { Label(logged, systemImage: "checkmark").font(.title3) }
            RecordsStatus(stores: stores)
            if case .failed = fuel.state {
                LoadRetry("Couldn’t load previous meals.") { await fuel.load() }
            } else if case .offline = fuel.state {
                LoadRetry("Offline. Showing meals on this device.") { await fuel.load() }
            }
            if fuel.meals.isEmpty, fuel.templates.isEmpty, case .empty = fuel.state {
                EmptyPicture(picture: .weeks(Array(repeating: 0, count: 7), palette: Look.shared.palette), sentence: "Log your first meal to reuse it here.")
            }
            if !fuel.templates.isEmpty {
                AtlasSection("Saved meals") {
                    VStack(spacing: 0) {
                        ForEach(fuel.templates, id: \.id) { value in
                            let item = value.item(on: target)
                            meal(item, isFavorite: value.isFavorite) {
                                Button("Edit before logging", systemImage: "pencil") { editing = item }
                                Button("Edit saved meal", systemImage: "square.and.pencil") { template = value }
                                Button(value.isFavorite ? "Remove from favorites" : "Add to favorites", systemImage: value.isFavorite ? "star.slash" : "star") {
                                    var updated = value
                                    updated.isFavorite.toggle()
                                    fuel.save(updated)
                                }
                                Button("Delete saved meal", systemImage: "trash", role: .destructive) { removing = value }
                            }
                        }
                    }
                }
            }
            if !frequent.isEmpty {
                AtlasSection("Usual meals") {
                    VStack(spacing: 0) {
                        ForEach(frequent) { recent in
                            meal(recent.item, note: "\(recent.count) times in 60 days") { options(recent.item) }
                        }
                    }
                }
            }
            if !fuel.meals.isEmpty {
                AtlasSection("Copy a day") {
                    AtlasPanel {
                        VStack(alignment: .leading, spacing: AtlasDesign.Space.related) {
                            DatePicker("From", selection: $from, in: ...now, displayedComponents: .date)
                            LabeledContent("To", value: target.formatted(date: .abbreviated, time: .omitted))
                            Button("Review meals") {
                                copies = fuel.memory.copies(of: from, to: target)
                                copying = true
                            }
                            .buttonStyle(AtlasActionStyle(emphasis: .secondary)).disabled(Calendar.current.isDate(from, inSameDayAs: target))
                        }
                    }
                }
                AtlasSection("Recent entries") {
                    LazyVStack(spacing: 0) { ForEach(fuel.meals.sorted { $0.date > $1.date }.prefix(24)) { item in meal(item, note: Words.day(item.date)) { options(item) } } }
                }
            }
        }
        .navigationTitle("Saved meals").navigationBarTitleDisplayMode(.inline)
        .onAppear { from = Calendar.current.date(byAdding: .day, value: -1, to: now) ?? now }
        .sheet(item: $editing) { item in
            MealCopyEditor(item: item.copyForLog(on: target)) { value, _ in
                log([value])
            }
        }
        .sheet(item: $newTemplate) { source in
            MealCopyEditor(item: source, creating: true) { item, favorite in
                guard let kcal = item.kcal, let protein = item.proteinG, let carbs = item.carbsG, let fat = item.fatG else { return }
                fuel.save(MealTemplate(name: item.name, mealType: item.mealType, kcal: Double(kcal),
                                       proteinG: protein, carbsG: carbs, fatG: fat, isFavorite: favorite))
            }
        }
        .sheet(item: $template) { value in
            MealCopyEditor(item: value.item(on: target), saved: value) { item, favorite in
                guard let kcal = item.kcal, let protein = item.proteinG, let carbs = item.carbsG, let fat = item.fatG else { return }
                fuel.save(MealTemplate(id: value.id, name: item.name, mealType: item.mealType, kcal: Double(kcal),
                                       proteinG: protein, carbsG: carbs, fatG: fat, isFavorite: favorite))
            }
        }
        .sheet(isPresented: $copying) {
            AtlasSheet("Copy meals", done: "Cancel") {
                if copies.isEmpty { Text("No meals are available for this day.").font(.title3) } else {
                    Text("These meals keep their original times on \(target.formatted(date: .long, time: .omitted)).")
                    VStack(spacing: 0) {
                        ForEach(copies) { item in
                            HStack(spacing: 0) {
                                AtlasRow(item.name, value: Words.time(item.date))
                                Button("Leave out \(item.name)", systemImage: "minus.circle") { copies.removeAll { $0.id == item.id } }.labelStyle(TapIcon())
                            }
                        }
                    }
                    Button("Copy \(TrendWords.count(copies.count, "meal", "meals"))") { copying = false; log(copies) }.buttonStyle(AtlasActionStyle(emphasis: .primary))
                }
            }
        }
        .alert("Delete this saved meal?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { item in
            Button("Delete meal", role: .destructive) { fuel.remove(item) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("Previous entries stay in your log.") }
    }

    @ViewBuilder private func options(_ item: MealMemory.Item) -> some View {
        Button("Edit before logging", systemImage: "pencil") { editing = item }
        Button("Save as favorite", systemImage: "star") { startTemplate(item) }
    }

    /// A tap adds the meal. The menu changes it first.
    private func meal(_ value: MealMemory.Item, isFavorite: Bool = false, note: String? = nil, @ViewBuilder options: () -> some View) -> some View {
        HStack(spacing: 0) {
            Button {
                guard sent.insert(value.id).inserted else { return }
                log([value.copyForLog(on: target)])
            } label: {
                AtlasRow(value.name, detail: [isFavorite ? "Favorite" : nil, value.nutritionLine, note].compactMap(\.self).joined(separator: ", ")) {
                    Image(systemName: sent.contains(value.id) ? "checkmark" : "plus").frame(width: 28).accessibilityHidden(true)
                }
            }
            .buttonStyle(PressStyle()).accessibilityHint("Adds it to your log").accessibilityAction(named: "Edit before logging") { editing = value }
            OptionsMenu("Options for \(value.name)") { options() }
        }
    }

    private func startTemplate(_ item: MealMemory.Item) {
        newTemplate = item
    }

    private func log(_ items: [MealMemory.Item]) {
        guard stores.sharing.scope.canEdit, !items.isEmpty else { return }
        fuel.save(items)
        NotificationService.shared.recordMealLogged(at: target)
        HapticPlayer.shared.play(.confirm)
        logged = items.count == 1 ? "Added \(items[0].name)" : "Added \(items.count) meals"
        if let onLogged { onLogged(); dismiss() }
    }
}


private struct MealCopyEditor: View {
    let item: MealMemory.Item
    var saved: MealTemplate?
    var creating = false
    private var isTemplate: Bool { creating || saved != nil }
    let commit: (MealMemory.Item, Bool) -> Void
    @State private var title = ""
    @State private var kcal = ""
    @State private var protein = ""
    @State private var carbs = ""
    @State private var fat = ""
    @State private var favorite = false
    @State private var confirm = false
    @Environment(\.dismiss) private var dismiss
    private var input: MealNumbers? { MealNumbers(calories: kcal, protein: protein, carbs: carbs, fat: fat, fiber: "") }
    private var valid: Bool {
        !title.trimmed.isEmpty && input != nil && (!isTemplate || ![kcal, protein, carbs, fat].contains(where: \.isEmpty))
    }
    var body: some View {
        NavigationStack {
            AtlasForm {
                Section { LabeledContent("Name") { TextField("Food", text: $title).multilineTextAlignment(.trailing) } }
                Section {
                    SettingField(title: "Energy", hint: "0", text: $kcal, unit: "kcal")
                    SettingField(title: "Protein", hint: "0", text: $protein, unit: "g")
                    SettingField(title: "Carbs", hint: "0", text: $carbs, unit: "g")
                    SettingField(title: "Fat", hint: "0", text: $fat, unit: "g")
                } footer: { if !valid { Text(isTemplate ? "Check the name and amounts. Saved meals need energy and all three macros." : "Check the name and amounts.") } }
                if isTemplate { Toggle("Favorite", isOn: $favorite) }
            }
            .onAppear {
                title = item.name
                kcal = item.kcal.map(String.init) ?? ""
                protein = item.proteinG.map { MealNumbers.text($0) } ?? ""
                carbs = item.carbsG.map { MealNumbers.text($0) } ?? ""
                fat = item.fatG.map { MealNumbers.text($0) } ?? ""
                favorite = saved?.isFavorite ?? creating
            }
            .navigationTitle(!isTemplate ? "Edit copy" : "Saved meal").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(!isTemplate ? "Log meal" : "Save") {
                        if input?.unusual == true { confirm = true } else { save() }
                    }.disabled(!valid)
                }
            }
            .alert("These amounts look unusually high. Keep them?", isPresented: $confirm) {
                Button("Keep amounts", action: save)
                Button("Check amounts", role: .cancel) {}
            }
        }
        .tint(AtlasDesign.Ink.primary)
        .presentationBackground { AtlasRoom(isCalm: true) }
    }
    private func save() {
        guard let values = input?.macros else { return }
        commit(.init(id: item.id, name: title.trimmed, mealType: item.mealType, date: item.date, kcal: values.calories,
                     proteinG: values.proteinG, carbsG: values.carbsG, fatG: values.fatG, fiberG: item.fiberG), favorite)
        HapticPlayer.shared.play(.confirm)
        dismiss()
    }
}
