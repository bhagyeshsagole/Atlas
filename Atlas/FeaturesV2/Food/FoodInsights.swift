import SwiftUI

struct FoodInsights: View {
    let stores: AthleteStores
    var now = Date.now
    @State private var adjust = false
    @State private var editingGoals = false
    @State private var adding: MealMemory.Item?
    @State private var copied: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduced

    private var fuel: FuelStore { stores.fuel }
    private var start: Date { Calendar.current.date(byAdding: .day, value: -Expenditure.window, to: now) ?? now }
    private var editable: Bool { stores.sharing.scope.canEdit }

    var body: some View {
        AtlasPage {
            lead
            if let goal = fuel.goal {
                AtlasSection("Your targets") {
                    VStack(spacing: 0) {
                        AtlasRow("Energy", value: "\(goal.kcal.formatted()) kcal")
                        AtlasRow("Protein", value: "\(goal.proteinG) g")
                        AtlasRow("Carbs", value: "\(goal.carbsG) g")
                        AtlasRow("Fat", value: "\(goal.fatG) g")
                    }
                    Toggle("Compare with today’s training", isOn: $adjust.animation(.smooth(duration: 0.25))).frame(minHeight: 44)
                    if adjust, let target = fuel.targets(for: fuel.demand) {
                        AtlasRow(fuel.demand.rawValue.athleteTitle, detail: "\(target.proteinG) g protein, \(target.carbsG) g carbs, \(target.fatG) g fat", value: "\(target.kcal.formatted()) kcal")
                        Text("Based on logged training. Your saved targets stay as they are.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
                    }
                    if editable { ideas }
                } more: { if editable { Button("Change") { editingGoals = true } } }
            } else if editable {
                if case .ready = fuel.state { goalButton }
                else if case .empty = fuel.state { goalButton }
            }
            expenditure
            VStack(spacing: 0) {
                NavigationLink { WeightPage(stores: stores, now: now) } label: { AtlasRow("Weight and recovery", opens: true) }
                if editable {
                    ForEach(IntakeEntry.Kind.allCases, id: \.self) { kind in
                        NavigationLink { IntakeForm(stores: stores, kind: kind, now: now) } label: { AtlasRow(kind.rawValue.capitalized, opens: true) }
                    }
                    NavigationLink { MealLibrary(stores: stores, target: now, now: now) } label: { AtlasRow("Saved meals", detail: "Repeat a meal or copy a day", opens: true) }
                }
            }
            .buttonStyle(PressStyle())
            dayList
        }
        .navigationTitle("Food and training")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $editingGoals) { FormSheet { FoodSettings(account: stores.account) } }
        .refreshable { await fuel.load() }
        .confirmationDialog("Add this meal to today?", isPresented: Binding(get: { adding != nil }, set: { if !$0 { adding = nil } }), presenting: adding) { item in
            Button("Add \(item.name)") {
                guard copied != item.id else { return }
                fuel.save([item.copyForLog(on: now)])
                copied = item.id
                HapticPlayer.shared.play(.confirm)
            }
        }
    }

    /// The last four weeks, one column for each day, against the target.
    @ViewBuilder private var lead: some View {
        let calendar = Calendar.current, today = calendar.startOfDay(for: now), known = fuel.state.value ?? []
        let days = (0..<28).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
        let eaten = days.map { day in known.first { calendar.isDate($0.day, inSameDayAs: day) }.map(\.kcal).flatMap { $0 > 0 ? Double($0) : nil } }
        let most = max(eaten.compactMap(\.self).max() ?? 0, Double(fuel.goal?.kcal ?? 0) * 1.15, 1)
        let usual = fuel.goal.map { goal in (Double(goal.kcal) * 0.93 / most)...(Double(goal.kcal) * 1.07 / most) }
        PageLead(picture: .columns(eaten.map { .init($0.map { $0 / most }, .energy, usual: usual) }, rows: 9, palette: Look.shared.palette), meaning: "Energy eaten on each of the last 28 days, with your target as light dots",
                 figure: fuel.remaining.map { Words.whole(Double(abs($0.kcal))) }, note: fuel.remaining.map { $0.kcal >= 0 ? "kcal left today" : "kcal over today" }, sentence: leadSentence, tallest: 120)
    }

    private var leadSentence: String? {
        guard let left = fuel.remaining else { return nil }
        let open = [("protein", left.proteinG), ("carbs", left.carbsG), ("fat", left.fatG)].filter { $0.1 > 0 }.map { "\($0.1) g \($0.0)" }
        let missing = fuel.meals.contains { Calendar.current.isDate($0.date, inSameDayAs: now) && $0.kcal == nil } ? " Meals without a calorie estimate aren’t counted." : ""
        return (open.isEmpty ? "Protein, carbs and fat are covered." : "\(open.formatted(.list(type: .and))) to go.") + missing
    }

    private var goalButton: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("With a daily target for energy and protein, Atlas shows what is left after each meal.").font(.title3)
            Button("Set food targets") { editingGoals = true }.buttonStyle(AtlasActionStyle(emphasis: .primary))
        }
    }

    @ViewBuilder private var ideas: some View {
        if let meal = fuel.ideas.first?.item, let left = fuel.remaining, let kcal = meal.kcal {
            let remainder = left.kcal - kcal
            Button { adding = meal } label: {
                AtlasRow(copied == meal.id ? "Added to today" : "Would fit now: \(meal.name)", detail: "\(meal.nutritionLine). \(remainder >= 0 ? "\(remainder) kcal would remain." : "\(abs(remainder)) kcal over your target.")") {
                    Image(systemName: copied == meal.id ? "checkmark" : "plus").frame(width: 28)
                }
            }
            .buttonStyle(PressStyle()).disabled(copied == meal.id)
        }
    }

    private var expenditure: some View {
        AtlasSection("What your body uses") {
            if case .insufficientData(let count, let required) = fuel.expenditure {
                let unit = required == Expenditure.requiredDays ? "complete days" : required == Expenditure.requiredWeighings ? "weigh-ins" : "days between weight readings"
                Text("\(count) of \(required) \(unit)")
                Text("The estimate starts with ten complete days of food and six weigh-ins over at least two of the last four weeks.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
            } else {
                AthleteState(state: fuel.expenditure, name: "energy use", retry: { await fuel.load() }) { estimate in
                    Figure(value: Words.whole(estimate.kcal.rounded()), note: "kcal a day, estimated", isSmall: true)
                    Text("Between \(Words.whole(estimate.low.rounded())) and \(Words.whole(estimate.high.rounded())) kcal, from \(estimate.completeDays) complete days.").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
                    if !estimate.partialDays.isEmpty {
                        DisclosureGroup("Days left out") {
                            ForEach(estimate.partialDays, id: \.self) { date in
                                HStack {
                                    Text(date, style: .date)
                                    Spacer()
                                    if editable { Button("Mark complete") { mark(true, date) }.buttonStyle(ChipStyle()) }
                                }
                            }
                        }
                    }
                } empty: {
                    Text("Log meals and your weight, and Atlas estimates how much energy you use.")
                }
            }
        }
    }

    @ViewBuilder private var dayList: some View {
        if let days = fuel.state.value?.filter({ $0.day >= Calendar.current.startOfDay(for: start) }), !days.isEmpty {
            AtlasSection("Last 28 days") {
                VStack(spacing: 0) {
                    ForEach(days.reversed(), id: \.day) { day in
                        DisclosureGroup {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(fuel.meals.filter { Calendar.current.isDate($0.date, inSameDayAs: day.day) }) { meal in LabeledContent(meal.name, value: meal.kcal.map { "\($0) kcal" } ?? "No estimate") }
                                if editable {
                                    HStack {
                                        Button(day.isComplete == true ? "Mark partial" : "Mark complete") { mark(day.isComplete != true, day.day) }.buttonStyle(ChipStyle())
                                        if day.isComplete == nil { Button("Mark partial") { mark(false, day.day) }.buttonStyle(ChipStyle()) }
                                    }
                                }
                            }
                            .font(.subheadline).padding(.vertical, 8)
                        } label: {
                            HStack(alignment: .firstTextBaseline) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(Words.day(day.day))
                                    Text(day.isComplete.map { $0 ? "Complete" : "Partial" } ?? "Not confirmed").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
                                }
                                Spacer()
                                Text("\(Words.whole(Double(day.kcal))) kcal").monospacedDigit().foregroundStyle(AtlasDesign.Ink.secondary)
                            }
                            .frame(minHeight: 48)
                        }
                        Rectangle().fill(AtlasDesign.Ink.rule).frame(height: 0.5)
                    }
                }
            }
        }
    }

    private func mark(_ value: Bool, _ day: Date) {
        fuel.setComplete(value, on: day)
        HapticPlayer.shared.play(.confirm)
    }
}

struct WeightPage: View {
    let stores: AthleteStores
    var now = Date.now
    @State private var chosen: Int?
    private var fuel: FuelStore { stores.fuel }

    /// The trend on each of the last 28 days. The scale's own number shows when a day is chosen.
    private func bars(_ points: [(day: Date, kg: Double)], _ raw: [(day: Date, kg: Double)]) -> [DotChart.Bar] {
        let calendar = Calendar.current, today = calendar.startOfDay(for: now), unit = stores.strength.unit
        return (-27...0).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }.map { day in
            let trend = points.first { calendar.isDate($0.day, inSameDayAs: day) }?.kg, scale = raw.last { calendar.isDate($0.day, inSameDayAs: day) }?.kg
            let text = trend.map { "Trend \(stores.strength.displayMass($0))" + (scale.map { ", scale \(stores.strength.displayMass($0))" } ?? "") }
            return .init(trend.map { unit.from(kg: $0) }, name: day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()), text: text ?? "")
        }
    }

    var body: some View {
        let start = Calendar.current.date(byAdding: .day, value: -28, to: now) ?? now
        let points = fuel.weightTrend.days.filter { $0.day >= start }.map { (day: $0.day, kg: $0.kg) }
        let raw = fuel.weighings.filter { $0.day >= start }.map { (day: $0.day, kg: $0.kg) }
        let strength = stores.strength
        AtlasPage {
            VStack(alignment: .leading, spacing: 16) {
                if let last = points.last {
                    Figure(value: strength.displayMass(last.kg), note: points.count == 1 ? "on \(Words.day(last.day))" : "is your trend")
                    if points.count > 1 {
                        DotChart(bars: bars(points, raw), role: .goalStep, form: .level, name: "Weight trend", chosen: $chosen)
                        Text("The trend smooths out water and food, so one heavy day hardly moves it.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
                    }
                } else if case .loading = fuel.state { ProgressView("Loading weight") }
                else if case .failed = fuel.state { LoadRetry("Couldn’t load weight.") { await fuel.load() } }
                else if case .offline = fuel.state { LoadRetry("Offline. Couldn’t update weight.") { await fuel.load() } }
                else {
                    let none = Array(repeating: DotPicture.Column(nil, .goalStep), count: 28)
                    EmptyPicture(picture: .columns(none, rows: 9, palette: Look.shared.palette), sentence: "No weigh-ins in the last 28 days.")
                }
                if let change = fuel.expenditure.value?.weeklyChangeKg {
                    AtlasRow("Change in a week", value: abs(change) < 0.05 ? "None" : "\(change > 0 ? "+" : "")\(Words.tenth(strength.unit.from(kg: change))) \(strength.unit.rawValue)")
                }
                if stores.sharing.scope.canEdit { NavigationLink("Add weight") { IntakeForm(stores: stores, kind: nil) }.buttonStyle(ChipStyle()) }
                if !raw.isEmpty {
                    DisclosureGroup("Weigh-ins") {
                        VStack(spacing: 0) { ForEach(Array(raw.reversed().enumerated()), id: \.offset) { _, point in AtlasRow(Words.day(point.day), value: strength.displayMass(point.kg)) } }
                    }
                }
            }
            AtlasSection("Food and the next morning") {
                if fuel.goal == nil {
                    Text("With food targets, Atlas can compare your food with the following morning.")
                } else {
                    Text("This compares mornings after days below 80% of your calorie target with other mornings. Only days you marked complete count.")
                    ForEach([Vital.sleepHours, .hrvSDNN, .restingHeartRate], id: \.self) { vital in
                        if let readings = stores.recovery.vitals[vital] {
                            DisclosureGroup(vital.readingName) {
                                pattern(fuel.patterns(for: readings), vital: vital)
                            }
                        }
                    }
                    if stores.recovery.vitals.values.allSatisfy({ $0.days.isEmpty }) { ConnectReadings(recovery: stores.recovery) }
                }
            }
        }.navigationTitle("Weight and recovery").navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func pattern(_ state: ViewState<FuelPattern>, vital: Vital) -> some View {
        if case .insufficientData(let count, let needed) = state {
            Text("The smaller group has \(count) mornings. Each group needs \(needed).")
        } else {
            AthleteState(state: state, name: "food patterns", retry: { await fuel.load() }) { pattern in
                if pattern.isClear {
                    Text("Eating below 80% of your goal goes with \(vital.amount(abs(pattern.difference))) \(pattern.difference < 0 ? "less" : "more") the next morning.")
                } else { Text("The difference is within your usual variation.") }
                Text("\(pattern.shortDays) mornings after lower intake and \(pattern.otherDays) other mornings.").font(.footnote)
            } empty: { Text("No complete days with a reading the next morning.") }
        }
    }
}

/// Shows only measurements that were recorded, even when a meal has no estimate.
struct LoggedNutrients: View {
    let logs: [FoodLog]
    var brief = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            let calories = logs.compactMap(\.calories)
            if !calories.isEmpty { Figure(value: Words.whole(Double(calories.reduce(0, +))), note: "kcal", isSmall: true) }
            amount("Protein", \.protein_g)
            if !brief {
                amount("Carbs", \.carbs_g)
                amount("Fat", \.fat_g)
                amount("Fiber", \.fiber_g)
                amount("Sugar", \.sugar_g)
                amount("Saturated fat", \.saturated_fat_g)
                amount("Sodium", \.sodium_mg, unit: "mg")
            }
            if calories.count < logs.count { Text("Some meals have no calorie estimate.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary).padding(.top, 8) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func amount(_ name: String, _ key: KeyPath<FoodLog, Double?>, unit: String = "g") -> some View {
        let values = logs.compactMap { $0[keyPath: key] }
        if !values.isEmpty {
            AtlasRow(name, value: "\(values.reduce(0, +).formatted(.number.precision(.fractionLength(0...1)))) \(unit)")
        }
    }
}
