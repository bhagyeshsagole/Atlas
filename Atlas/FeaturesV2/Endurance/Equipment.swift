import SwiftUI

struct ShoePage: View {
    let stores: AthleteStores
    @State private var editor: Shoe?
    @State private var deleting: Shoe?
    @State private var use = Shoe.Use.daily
    @State private var isOver = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var store: EnduranceStore { stores.endurance }

    var body: some View {
        let worn = store.shoes.filter { $0.retiredOn == nil }
        AtlasPage {
            RecordsStatus(stores: stores)
            if store.shoes.isEmpty, case .ready = stores.records.status {
                EmptyPicture(picture: .bar(0, .training, dots: 28, rows: 4, palette: Look.shared.palette), sentence: "Add the shoes you run in, then choose a pair on each run.", action: stores.sharing.scope.canEdit ? "Add a pair" : nil) { editor = Shoe(name: "", use: use) }
            }
            if !store.shoes.isEmpty {
                VStack(alignment: .leading, spacing: AtlasDesign.Space.related) {
                    Picker("Run type", selection: $use) { ForEach(Shoe.Use.allCases, id: \.self) { Text($0.rawValue.athleteTitle) } }.pickerStyle(.segmented)
                    if let choice = store.shoe(for: use) { Text("Wear \(choice.name) next.").font(.title3) }
                }
                VStack(spacing: AtlasDesign.Space.inset) { ForEach(worn) { shoe in pair(shoe).swipeActions(edge: .trailing) { if stores.sharing.scope.canEdit { Button("Retire pair") { retire(shoe) } } } } }
                AtlasSection("Hall of Fame") {
                    ForEach(store.hallOfFame) { story in
                        pair(story.shoe)
                        if let run = story.bestRun { RunLine(run: run) }
                    }
                    if stores.sharing.scope.canEdit, !worn.isEmpty {
                        Label("Drag a pair here to retire it", systemImage: "archivebox").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
                            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .dropDestination(for: String.self) { values, _ in
                    guard stores.sharing.scope.canEdit, let shoe = worn.first(where: { $0.id.uuidString == values.first }) else { return false }
                    retire(shoe)
                    return true
                } isTargeted: { isOver = $0 }
                .background(isOver ? AtlasDesign.Ink.primary.opacity(0.06) : .clear, in: .rect(cornerRadius: 16))
            }
        }
        .swipesOnPages()
        .navigationTitle("Running shoes").navigationBarTitleDisplayMode(.inline)
        .toolbar { if stores.sharing.scope.canEdit, !store.shoes.isEmpty { ToolbarItem(placement: .primaryAction) { Button("Add a pair", systemImage: "plus") { editor = Shoe(name: "", use: use) } } } }
        .sheet(item: $editor) { shoe in ShoeEditor(store: store, shoe: shoe).presentationBackground { AtlasRoom(isCalm: true) } }
        .alert("Delete this pair?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { shoe in
            Button("Delete pair", role: .destructive) { store.remove(shoe) }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func retire(_ shoe: Shoe) {
        var copy = shoe
        copy.retiredOn = shoe.retiredOn == nil ? Date() : nil
        withAnimation(MotionBudgetPolicy.current(reduceMotion: reduced).level == .still ? .easeInOut(duration: 0.15) : .spring(duration: 0.4, bounce: 0.05)) { store.save(copy) }
        HapticPlayer.shared.play(.confirm)
    }
    private func pair(_ shoe: Shoe) -> some View {
        let wear = shoe.wear(store.runs), runs = store.runs.filter { $0.shoe == shoe.id }
        let monthly = Dictionary(grouping: runs) { Calendar.current.dateInterval(of: .month, for: $0.date)?.start ?? $0.date }
        return DisclosureGroup {
            VStack(alignment: .leading, spacing: AtlasDesign.Space.inset) {
                if stores.sharing.scope.canEdit {
                    HStack {
                        Button("Edit") { editor = shoe }.buttonStyle(ChipStyle())
                        Button(shoe.retiredOn == nil ? "Retire pair" : "Use again") { retire(shoe) }.buttonStyle(ChipStyle())
                        Button("Delete", role: .destructive) { deleting = shoe }.buttonStyle(ChipStyle())
                    }
                }
                Facts([.init("Runs", wear.runs.formatted()), .init("Last worn", wear.lastUsed?.formatted(.dateTime.month(.abbreviated).day())), .init("Price per km", wear.costPerKm?.trainingNumber)])
                if wear.needsLook { Label("Check the soles for wear.", systemImage: "exclamationmark.triangle") }
                EndurancePlot(question: "Distance by month", readings: monthly.map { ($0.key, $0.value.map(\.meters).reduce(0, +) / 1_000) }) { TrendWords.distance($0) }
                LazyVStack(spacing: 0) { ForEach(runs) { RunLine(run: $0) } }
            }
            .padding(.top, AtlasDesign.Space.related)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(shoe.name).font(.headline)
                    Spacer()
                    Text("\(TrendWords.distance(wear.km)) of \(TrendWords.distance(shoe.limitKm))").font(.subheadline.monospacedDigit()).foregroundStyle(AtlasDesign.Ink.secondary)
                }
                DotView(picture: .bar(min(1, max(0, wear.share)), .training, dots: 32, rows: 3, palette: Look.shared.palette)).frame(maxWidth: .infinity, maxHeight: 34).accessibilityHidden(true)
            }
            .contentShape(Rectangle())
            // The name line carries the drag. On the whole row the button of the disclosure took the long press first.
            .modifier(PairDrag(id: shoe.retiredOn == nil && stores.sharing.scope.canEdit ? shoe.id : nil, name: shoe.name))
        }
    }
}

private struct PairDrag: ViewModifier {
    let id: UUID?
    let name: String
    func body(content: Content) -> some View {
        if let id { content.draggable(id.uuidString) { Text(name).font(.headline).padding() } } else { content }
    }
}

private struct ShoeEditor: View {
    let store: EnduranceStore
    @State var shoe: Shoe
    @Environment(\.dismiss) private var dismiss
    @State private var start = ""
    @State private var price = ""
    @State private var limit = ""
    var body: some View {
        NavigationStack {
            AtlasForm {
                TextField("Pair name", text: $shoe.name)
                Picker("Use", selection: $shoe.use) { ForEach(Shoe.Use.allCases, id: \.self) { Text($0.rawValue.athleteTitle) } }
                TrainingField("Distance before Atlas in km", $start)
                TrainingField("Check soles after this many km", $limit)
                TrainingField("Price", $price)
                FormAction("Save pair", isReady: !(shoe.name.trimmed.isEmpty || limit.trainingValue == nil || (!start.isEmpty && start.trainingValue == nil && TypedNumber.value(start) != 0) || (!price.isEmpty && price.trainingValue == nil))) {
                    guard let km = limit.trainingValue else { return }
                    shoe.startKm = start.trainingValue ?? 0
                    shoe.limitKm = km
                    shoe.price = price.trainingValue
                    store.save(shoe)
                    HapticPlayer.shared.play(.confirm)
                    dismiss()
                }
            }.navigationTitle("Running shoes").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
                .onAppear {
                    if store.shoes.contains(where: { $0.id == shoe.id }) { limit = MealNumbers.text(shoe.limitKm) }
                    if shoe.startKm > 0 { start = MealNumbers.text(shoe.startKm) }
                    if let value = shoe.price { price = MealNumbers.text(value) }
                }
        }.tint(AtlasDesign.Ink.primary)
    }
}

struct GearPage: View {
    let stores: AthleteStores
    @State private var editing: GearItem?
    private var store: EnduranceStore { stores.endurance }
    var body: some View {
        AtlasPage {
            RecordsStatus(stores: stores)
            if store.gear.isEmpty {
                EmptyPicture(picture: .bar(0, .goalStep, dots: 28, rows: 4, palette: Look.shared.palette), sentence: "Add a bike, a wetsuit or anything that needs service, and see when it’s due.", action: stores.sharing.scope.canEdit ? "Add gear" : nil) { add() }
            }
            ForEach(store.gear) { item in
                AtlasSection(item.name) {
                    if let due = store.service.first(where: { $0.item.id == item.id }) { Label(due.share >= 1 ? "Due for service" : "Close to its service", systemImage: "wrench").font(.subheadline) }
                    VStack(spacing: 0) {
                        AtlasRow(item.kind.rawValue.athleteTitle, detail: item.note, value: TrendWords.distance(item.km))
                        ForEach(item.services.indices.reversed(), id: \.self) { index in
                            let event = item.services[index]
                            AtlasRow("Serviced \(event.date.formatted(.dateTime.month(.abbreviated).day().year()))", value: "at \(TrendWords.distance(event.atKm))")
                        }
                    }
                    if stores.sharing.scope.canEdit {
                        HStack {
                            Button("Serviced today") {
                                var changed = item
                                changed.serviced(at: .now)
                                store.save(changed)
                                HapticPlayer.shared.play(.confirm)
                            }
                            .buttonStyle(ChipStyle(isOn: true))
                            Button("Edit") { editing = item }.buttonStyle(ChipStyle())
                        }
                    }
                }
            }
        }
        .navigationTitle("Gear care").navigationBarTitleDisplayMode(.inline)
        .toolbar { if stores.sharing.scope.canEdit, !store.gear.isEmpty { ToolbarItem(placement: .primaryAction) { Button("Add gear", systemImage: "plus") { add() } } } }
        .sheet(item: $editing) { GearEditor(store: store, item: $0).presentationBackground { AtlasRoom(isCalm: true) } }
    }

    private func add() { editing = GearItem(name: "", kind: .bike, addedOn: .now) }
}

private struct GearEditor: View {
    let store: EnduranceStore
    @State var item: GearItem
    @Environment(\.dismiss) private var dismiss
    @State private var note = ""
    @State private var km = ""
    @State private var distance = ""
    @State private var days = ""
    @State private var removing = false
    var body: some View {
        NavigationStack {
            AtlasForm {
                TextField("Name", text: $item.name)
                Picker("Kind", selection: $item.kind) {
                    ForEach(GearItem.Kind.allCases, id: \.self) { Text($0.rawValue.athleteTitle) }
                }
                DatePicker("Added", selection: $item.addedOn, in: ...Date.now, displayedComponents: .date)
                TrainingField("Distance in km", $km)
                TrainingField("Service interval in km", $distance)
                TrainingField("Service interval in days", $days)
                TextField("Notes", text: $note, axis: .vertical)
                FormAction("Save gear", isReady: !item.name.trimmed.isEmpty && (km.isEmpty || km.trainingValue != nil || TypedNumber.value(km) == 0)
                    && (distance.isEmpty || distance.trainingValue != nil) && (days.isEmpty || (Int(days) ?? 0) > 0)) {
                    item.km = km.trainingValue ?? 0
                    item.everyKm = distance.trainingValue
                    item.everyDays = Int(days)
                    item.note = note.isEmpty ? nil : note
                    store.save(item)
                    HapticPlayer.shared.play(.confirm)
                    dismiss()
                }
                if store.gear.contains(where: { $0.id == item.id }) {
                    Button("Delete gear", role: .destructive) { removing = true }
                        .confirmationDialog("Delete this item?", isPresented: $removing) {
                            Button("Delete gear", role: .destructive) { store.remove(item); dismiss() }
                        }
                }
            }.navigationTitle("Gear details").navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }.onAppear {
                note = item.note ?? ""
                if item.km > 0 { km = MealNumbers.text(item.km) }
                distance = item.everyKm.map { MealNumbers.text($0) } ?? ""
                days = item.everyDays.map(String.init) ?? ""
            }
        }.tint(AtlasDesign.Ink.primary)
    }
}
