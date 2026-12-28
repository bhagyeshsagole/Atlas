import SwiftUI

/// What was drunk or taken in the last seven days.
struct DrinkHistory: View {
    let stores: AthleteStores
    let kind: IntakeEntry.Kind
    let now: Date
    @Binding var input: String
    @Binding var name: String
    @State private var chosen: Int?

    private var fuel: FuelStore { stores.fuel }
    private var entries: [IntakeEntry] { fuel.drinks.filter { $0.kind == kind }.sorted { $0.date > $1.date } }
    /// Creatine comes in milligrams and other supplements in servings, so they don't add up.
    private var addsUp: Bool { kind != .supplement || !entries.contains { $0.name == "creatine" } }

    private var bars: [DotChart.Bar] {
        let calendar = Calendar.current, today = calendar.startOfDay(for: now)
        return (-6...0).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }.map { day in
            let total = entries.contains { calendar.isDate($0.date, inSameDayAs: day) } ? fuel.total(kind, on: day) : nil
            return .init(total, name: day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()), text: "\(total?.formatted() ?? "") \(kind.quantityUnit)")
        }
    }

    var body: some View {
        if case .failed = fuel.state {
            LoadRetry("Couldn’t load your entries.") { await fuel.load() }
        } else if case .offline = fuel.state {
            LoadRetry("Offline. Showing entries on this device.") { await fuel.load() }
        }
        VStack(alignment: .leading, spacing: AtlasDesign.Space.inset) {
            if addsUp { DotChart(bars: bars, role: .energy, name: kind.rawValue.capitalizedFirst, tallest: 120, chosen: $chosen) }
            if let last = entries.first {
                VStack(alignment: .leading, spacing: AtlasDesign.Space.hair) {
                    if addsUp, Calendar.current.isDate(last.date, inSameDayAs: now) { Figure(value: "\(fuel.total(kind, on: now).formatted()) \(kind.quantityUnit)", note: "today") }
                    Text("Last entry: \(last.quantity), \(last.date.formatted(date: .abbreviated, time: .shortened))").foregroundStyle(AtlasDesign.Ink.secondary)
                }
                if kind == .caffeine, let estimate = fuel.caffeine(at: now) {
                    Text("About \(Int(estimate.low.rounded())) to \(Int(estimate.high.rounded())) mg left. Caffeine’s half-life varies from about 1.5 to 9.5 hours.")
                    if let bedtime = stores.today.bedtime {
                        Text("For \(last.quantity), estimated cutoff \(Words.time(CaffeineEstimate.cutoff(mg: last.amount, bedtime: bedtime))) for a \(Words.time(bedtime)) bedtime.").foregroundStyle(AtlasDesign.Ink.secondary)
                    }
                }
                if stores.sharing.scope.canEdit, addsUp {
                    Button("Use \(last.quantity) again") {
                        (input, name) = (MealNumbers.text(last.amount), last.name ?? "")
                        HapticPlayer.shared.play(.tick)
                    }
                    .buttonStyle(ChipStyle())
                }
            } else { Text("No entries yet.").font(.title3) }
        }
    }
}

extension IntakeEntry {
    /// The amount with its unit.
    var quantity: String { "\(amount.formatted()) \(kind == .supplement && name == "creatine" ? "mg" : kind.quantityUnit)" }
}

/// Every entry of one kind, with a way to delete it.
struct DrinkEntries: View {
    let stores: AthleteStores
    let kind: IntakeEntry.Kind
    @State private var failed: IntakeEntry?
    @State private var deleting: UUID?

    var body: some View {
        let entries = stores.fuel.drinks.filter { $0.kind == kind }.sorted { $0.date > $1.date }
        if !entries.isEmpty {
            AtlasSection("Entries") {
                if let failed { LoadRetry("Couldn’t remove the entry.") { await remove(failed) } }
                LazyVStack(spacing: 0) {
                    ForEach(entries) { entry in
                        HStack(spacing: 0) {
                            AtlasRow(entry.name.map { "\($0.capitalizedFirst), \(entry.quantity)" } ?? entry.quantity, detail: entry.date.formatted(date: .abbreviated, time: .shortened))
                            if stores.sharing.scope.canEdit {
                                Button("Delete \(entry.quantity)", systemImage: "trash") { Task { await remove(entry) } }
                                    .labelStyle(TapIcon()).foregroundStyle(AtlasDesign.Ink.secondary).disabled(deleting != nil)
                            }
                        }
                    }
                }
            }
        }
    }

    private func remove(_ entry: IntakeEntry) async {
        guard deleting == nil else { return }
        deleting = entry.id
        defer { deleting = nil }
        do {
            try await stores.fuel.remove(entry)
            failed = nil
        } catch { failed = entry }
    }
}

struct FoodReviewHeader: View {
    let review: FoodReview
    let foods: [MealDraft.Food]
    var body: some View {
        VStack(alignment: .leading, spacing: AtlasDesign.Space.tight) {
            Figure(value: "\(Int(review.low.rounded())) to \(Int(review.high.rounded()))", note: "kcal, estimated", isSmall: true)
            if !review.first.isEmpty {
                Label("Check these portions first", systemImage: "exclamationmark.circle").font(.headline)
                ForEach(review.first, id: \.self) { id in
                    if let food = foods.first(where: { $0.id == id }),
                       let check = review.checks.first(where: { $0.id == id }) {
                        Text(food.item.name + ": " + check.doubts.map(reason).joined(separator: ", "))
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func reason(_ doubt: FoodReview.Doubt) -> String {
        switch doubt {
        case .numbersDisagree: "calories and macros don’t match"
        case .noPortion: "no portion size"
        case .unusualPortion: "unusual portion size"
        case .assistantUnsure: "uncertain estimate"
        }
    }
}
