import SwiftUI

// MARK: - MonthlyNutritionView
// Standalone month view (opened from the calendar button on the dashboard).
// The month in dots, and the average of a logged day. Swipe to change months.

struct MonthlyNutritionView: View {

    let userId: UUID

    @Environment(\.dismiss) private var dismiss
    @Environment(\.atlasPreviewMode) private var previewMode
    private let service = NutritionService.shared
    private let cal = Calendar.current

    @State private var month: Date = Date()
    @State private var byDay: [Date: [FoodLog]] = [:]
    @State private var loadedMonth: Date?
    @State private var failedMonth: Date?
    @State private var request = UUID()
    private var available: Bool { previewMode || loadedMonth == month }
    private var hasMeals: Bool {
        guard available else { return false }
        if let day = selectedDay { return byDay[cal.startOfDay(for: day)]?.isEmpty == false }
        return loggedDayCount > 0
    }
    @State private var selectedDay: Date? = nil
    @State private var slideEdge: Edge = .trailing
    @State private var showShareSheet = false

    init(userId: UUID, previewByDay: [Date: [FoodLog]]? = nil) {
        self.userId = userId
        if let previewByDay {
            _byDay = State(initialValue: previewByDay)
        }
    }

    private var calTarget: Int? { service.goals?.daily_calorie_target }

    var body: some View {
        NavigationStack {
            AtlasPage(spacing: AtlasDesign.Space.group) {
                monthHeader
                if failedMonth == month { LoadRetry("Couldn’t load meals for this month.") { await load() } }
                calendarGrid.opacity(available ? 1 : 0.5)
                if available {
                    if hasMeals {
                        AtlasSection(statLabel) {
                            VStack(spacing: 0) { ForEach(shown, id: \.0) { AtlasRow($0.0, value: $0.1) } }
                        } more: {
                            if selectedDay != nil { Button("Show the month") { selectedDay = nil }.buttonStyle(WordsStyle()) }
                        }
                    } else {
                        Text(selectedDay == nil ? "No meals logged this month." : "No meals logged on this day.")
                        Button(selectedDay == nil ? "View previous month" : "Show the month") { if selectedDay == nil { shiftMonth(-1) } else { selectedDay = nil } }.buttonStyle(ChipStyle())
                    }
                }
            }
            .simultaneousGesture(DragGesture(minimumDistance: 40).onEnded { drag in
                guard abs(drag.translation.width) > max(40, abs(drag.translation.height) * 1.5) else { return }
                shiftMonth(drag.translation.width < 0 ? 1 : -1)
            })
            .navigationTitle("Food by month").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) { Button("Share nutrition summary", systemImage: "square.and.arrow.up") { showShareSheet = true }.disabled(!hasMeals) }
            }
        }
        .tint(AtlasDesign.Ink.primary)
        .task(id: month) {
            if !previewMode { await load() }
        }
        .fullScreenCover(isPresented: $showShareSheet) {
            let totals = activeTotals
            NutritionSnapshotPreviewSheet(
                dateLabel:    snapshotDateLabel,
                dateSubtitle: snapshotDateSubtitle,
                calories:     Int(totals.calories.rounded()),
                calorieGoal:  selectedDay != nil ? calTarget : nil,
                protein:      totals.protein,
                carbs:        totals.carbs,
                fat:          totals.fat,
                fiber:        totals.fiber,
                sugar:        totals.sugar,
                sodium:       totals.sodium,
                scoreValue:   nil,
                scoreLabel:   nil,
                scoreColor:   nil,
                statusPhrases: []
            )
            .presentationBackground { AtlasRoom() }
        }
    }

    private var monthHeader: some View {
        HStack {
            Button("Previous month", systemImage: "chevron.backward") { shiftMonth(-1) }.labelStyle(TapIcon()).buttonStyle(PressStyle())
            Spacer()
            VStack(spacing: 2) {
                Text(monthTitle(month)).font(AtlasDesign.TypeStyle.heading).accessibilityAddTraits(.isHeader)
                Text(available ? loggedDayCount == 0 ? "Nothing logged" : loggedDayCount == 1 ? "1 day logged" : "\(loggedDayCount) days logged" : "Loading").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
            }
            Spacer()
            Button("Next month", systemImage: "chevron.forward") { shiftMonth(1) }.labelStyle(TapIcon()).buttonStyle(PressStyle()).disabled(!canGoForward)
        }
    }

    private var calendarGrid: some View {
        VStack(spacing: 8) {
            HStack(spacing: 0) { ForEach(Array(weekdaySymbols().enumerated()), id: \.offset) { Text($1).font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary).frame(maxWidth: .infinity) } }.accessibilityHidden(true)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
                ForEach(Array(daysInMonth(month).enumerated()), id: \.offset) { _, day in if let day { dayCell(day) } else { Color.clear.frame(height: 58) } }
            }
        }
        .id(monthKey)
        .transition(.push(from: slideEdge))
    }

    private var monthKey: String { "\(cal.component(.year, from: month))-\(cal.component(.month, from: month))" }

    /// The day over nine dots that fill toward the energy target. Without a target they fill when something was logged.
    private func dayCell(_ day: Date) -> some View {
        let logs = byDay[cal.startOfDay(for: day)] ?? [], kcal = logs.compactMap(\.calories).reduce(0, +)
        let isSelected = selectedDay.map { cal.isDate($0, inSameDayAs: day) } ?? false, isFuture = cal.startOfDay(for: day) > cal.startOfDay(for: .now)
        let share = logs.isEmpty ? 0 : calTarget.map { Double(kcal) / Double(max($0, 1)) } ?? 1
        return Button {
            withAnimation(.smooth(duration: 0.2)) { selectedDay = isSelected ? nil : cal.startOfDay(for: day) }
            Haptics.selection()
        } label: {
            VStack(spacing: 4) {
                Text(day, format: .dateTime.day()).font(.callout.weight(cal.isDateInToday(day) ? .bold : .regular)).monospacedDigit()
                    .foregroundStyle(isSelected ? AtlasDesign.Ink.onPrimary : AtlasDesign.Ink.primary).frame(width: 30, height: 26)
                    .background(isSelected ? AtlasDesign.Ink.primary : .clear, in: Capsule())
                DotPicture.Still(picture: .bar(min(share, 1), .energy, dots: 5, rows: 3, palette: Look.shared.palette), use: DisplayUse.now(false)).frame(width: 30, height: 18).opacity(isFuture ? 0 : 1)
            }
            .frame(maxWidth: .infinity, minHeight: 58)
            .opacity(isFuture ? 0.4 : 1)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
        .accessibilityValue(logs.isEmpty ? "Nothing logged" : "\(kcal) kcal")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .disabled(isFuture)
    }

    // MARK: - Nutrient totals

    private var shown: [(String, String)] {
        let t = activeTotals
        return [("Energy", "\(Words.whole(t.calories.rounded())) kcal"), ("Protein", "\(Int(t.protein.rounded())) g"), ("Carbs", "\(Int(t.carbs.rounded())) g"),
                ("Fat", "\(Int(t.fat.rounded())) g"), ("Fiber", "\(Int(t.fiber.rounded())) g"), ("Sugar", "\(Int(t.sugar.rounded())) g")]
    }

    private var statLabel: String {
        if let day = selectedDay {
            let f = DateFormatter.cached("EEE, d MMM")
            return f.string(from: day)
        }
        return "Average per logged day"
    }

    /// Totals for the tapped day, else month average per logged day.
    private var activeTotals: MonthMacroTotals {
        if let day = selectedDay {
            return MonthMacroTotals(byDay[cal.startOfDay(for: day)] ?? [])
        }
        return monthTotals.averaged(over: max(loggedDayCount, 1))
    }

    // MARK: - Snapshot helpers

    private var snapshotDateLabel: String {
        if let day = selectedDay {
            let f = DateFormatter.cached("EEE, d MMM yyyy")
            return f.string(from: day)
        }
        let f = DateFormatter.cached("MMMM yyyy")
        return f.string(from: month)
    }

    // nil = day view (no subtitle); "Avg/day" = monthly view
    private var snapshotDateSubtitle: String? {
        selectedDay == nil ? "Average of a day" : nil
    }

    // MARK: - Data

    private func load() async {
        let date = month
        guard let interval = cal.dateInterval(of: .month, for: date) else {
            failedMonth = date
            return
        }
        let key = UUID()
        request = key
        failedMonth = nil
        do {
            let logs = try await service.logsByDay(from: interval.start, to: interval.end.addingTimeInterval(-1), userId: userId)
            guard !Task.isCancelled, key == request, date == month else { return }
            byDay = logs
            loadedMonth = date
        } catch {
            guard !Task.isCancelled, key == request, date == month else { return }
            failedMonth = date
        }
    }

    private func shiftMonth(_ delta: Int) {
        if delta > 0 && !canGoForward { return }
        if let d = cal.date(byAdding: .month, value: delta, to: month) {
            slideEdge = delta > 0 ? .trailing : .leading
            withAnimation(.snappy) { month = d; selectedDay = nil }
        }
    }

    private var canGoForward: Bool {
        !cal.isDate(month, equalTo: Date(), toGranularity: .month)
            && month < Date()
    }

    private var allLogs: [FoodLog] { byDay.values.flatMap { $0 } }
    private var monthTotals: MonthMacroTotals { MonthMacroTotals(allLogs) }
    private var loggedDayCount: Int { byDay.values.filter { !$0.isEmpty }.count }

    // MARK: - Date helpers

    private func monthTitle(_ d: Date) -> String {
        let f = DateFormatter.cached("MMMM yyyy"); return f.string(from: d)
    }

    private func weekdaySymbols() -> [String] {
        let f = DateFormatter.cached(dateStyle: .none, timeStyle: .none)
        let syms = f.veryShortStandaloneWeekdaySymbols ?? ["S", "M", "T", "W", "T", "F", "S"]
        let first = cal.firstWeekday - 1
        return Array(syms[first...] + syms[..<first])
    }

    private func daysInMonth(_ month: Date) -> [Date?] {
        guard let range = cal.range(of: .day, in: .month, for: month),
              let first = cal.date(from: cal.dateComponents([.year, .month], from: month))
        else { return [] }
        let firstWeekday = cal.component(.weekday, from: first)
        let pad = ((firstWeekday - cal.firstWeekday) % 7 + 7) % 7
        var cells: [Date?] = Array(repeating: nil, count: pad)
        for day in range { cells.append(cal.date(byAdding: .day, value: day - 1, to: first)) }
        return cells
    }
}

private struct MonthMacroTotals {
    var calories: Double
    var protein: Double, carbs: Double, fat: Double
    var fiber: Double, sugar: Double, sodium: Double

    init(_ logs: [FoodLog]) {
        calories = Double(logs.compactMap(\.calories).reduce(0, +))
        protein = logs.compactMap(\.protein_g).reduce(0, +)
        carbs   = logs.compactMap(\.carbs_g).reduce(0, +)
        fat     = logs.compactMap(\.fat_g).reduce(0, +)
        fiber   = logs.compactMap(\.fiber_g).reduce(0, +)
        sugar   = logs.compactMap(\.sugar_g).reduce(0, +)
        sodium  = logs.compactMap(\.sodium_mg).reduce(0, +)
    }

    private init(cal: Double, p: Double, c: Double, f: Double, fi: Double, s: Double, so: Double) {
        calories = cal; protein = p; carbs = c; fat = f; fiber = fi; sugar = s; sodium = so
    }

    func averaged(over n: Int) -> MonthMacroTotals {
        let d = Double(max(n, 1))
        return MonthMacroTotals(cal: calories / d, p: protein / d, c: carbs / d, f: fat / d,
                                fi: fiber / d, s: sugar / d, so: sodium / d)
    }
}
