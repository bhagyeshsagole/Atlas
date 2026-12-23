import SwiftUI

// MARK: - MonthlyNutritionView
// Standalone month view (opened from the calendar button on the dashboard).
// Heatmap calendar + monthly-average macros and micros. Swipe to change months.

struct MonthlyNutritionView: View {

    let userId: UUID

    @Environment(\.dismiss) private var dismiss
    @Environment(\.atlasPreviewMode) private var previewMode
    private let service = NutritionService.shared
    private let cal = Calendar.current

    @State private var month: Date = Date()
    @State private var byDay: [Date: [FoodLog]] = [:]
    @State private var isLoading = false
    @State private var selectedDay: Date? = nil
    @State private var slideEdge: Edge = .trailing
    @State private var showShareSheet = false

    init(userId: UUID, previewByDay: [Date: [FoodLog]]? = nil) {
        self.userId = userId
        if let previewByDay {
            _byDay = State(initialValue: previewByDay)
        }
    }

    private var calTarget: Int { service.goals?.daily_calorie_target ?? 2200 }

    var body: some View {
        ZStack {
            backdrop

            ScrollView {
                VStack(spacing: 22) {
                    monthHeader
                    calendarHeatmap     // ~3/4 of the screen

                    // Compact stats block (~1/4). Label sits right above the pills.
                    VStack(alignment: .leading, spacing: 8) {
                        Text(statLabel)
                            .font(.system(size: 13, weight: .semibold, design: .serif))
                            .foregroundStyle(.white.opacity(0.6))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .animation(.snappy, value: selectedDay)

                        cardsRow(displayMacros)
                        cardsRow(displayMicros)
                    }
                    Spacer().frame(height: 40)
                }
                .padding(.horizontal, 20)
                .padding(.top, 70)
            }
            .scrollIndicators(.hidden)
            .highPriorityGesture(
                DragGesture(minimumDistance: 40)
                    .onEnded { v in
                        if abs(v.translation.width) > abs(v.translation.height) {
                            if v.translation.width < -40 { shiftMonth(1) }
                            else if v.translation.width > 40 { shiftMonth(-1) }
                        }
                    }
            )

            closeButton
        }
        .task {
            guard !previewMode else { return }
            await load()
        }
        .onChange(of: month) { _, _ in
            guard !previewMode else { return }
            Task { await load() }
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
            .presentationBackground(Color.black)
        }
    }

    // MARK: - Backdrop

    private var backdrop: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            LinearGradient(
                colors: [Color(hex: "2E7DFF"), Color(hex: "1E5FE0").opacity(0.6),
                         Color(hex: "0B1E45").opacity(0.4), Color.black],
                startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea()
        }
    }

    private var closeButton: some View {
        VStack {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .contentShape(Circle())
                        .glassEffect(.regular.interactive(), in: Circle())
                }
                .buttonStyle(.plain)
                Spacer()
                // Share / snapshot button — shares the selected day or the full month
                Button {
                    showShareSheet = true
                } label: {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .contentShape(Circle())
                        .glassEffect(.regular.interactive(), in: Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            .padding(.top, 6)
            Spacer()
        }
    }

    // MARK: - Header

    private var monthHeader: some View {
        HStack {
            Button { shiftMonth(-1) } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .contentShape(Circle())
                    .glassEffect(.regular.interactive(), in: Circle())
            }
            .buttonStyle(.plain)
            Spacer()
            VStack(spacing: 3) {
                Text(monthTitle(month))
                    .font(.system(size: 23, weight: .bold, design: .serif))
                    .foregroundStyle(.white)
                Text("\(loggedDayCount) days logged")
                    .font(.system(size: 12, weight: .semibold, design: .serif))
                    .foregroundStyle(.white.opacity(0.6))
            }
            Spacer()
            Button { shiftMonth(1) } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(canGoForward ? .white : .white.opacity(0.25))
                    .frame(width: 40, height: 40)
                    .contentShape(Circle())
                    .glassEffect(.regular.interactive(), in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(!canGoForward)
        }
    }

    // MARK: - Calendar heatmap

    private var calendarHeatmap: some View {
        VStack(spacing: 14) {
            HStack(spacing: 0) {
                ForEach(weekdaySymbols(), id: \.self) { s in
                    Text(s).font(Theme.Font.rounded(12, weight: .bold))
                        .foregroundStyle(.white.opacity(0.5))
                        .frame(maxWidth: .infinity)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 12) {
                ForEach(Array(daysInMonth(month).enumerated()), id: \.offset) { _, day in
                    if let day {
                        heatCell(day)
                    } else {
                        Color.clear.aspectRatio(1, contentMode: .fit)
                    }
                }
            }
        }
        .padding(20)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .id(monthKey)
        .transition(.push(from: slideEdge))
    }

    private var monthKey: String {
        "\(cal.component(.year, from: month))-\(cal.component(.month, from: month))"
    }

    @ViewBuilder
    private func heatCell(_ day: Date) -> some View {
        let logged = dayCalories(day) > 0
        let isToday = cal.isDateInToday(day)
        let isSelected = selectedDay.map { cal.isDate($0, inSameDayAs: day) } ?? false
        let isFuture = cal.startOfDay(for: day) > cal.startOfDay(for: Date())
        Button {
            withAnimation(.snappy) {
                selectedDay = isSelected ? nil : cal.startOfDay(for: day)
            }
            Haptics.selection()
        } label: {
            // A circle drives the cell. Logged days get a more opaque glass circle.
            ZStack {
                if logged {
                    Circle()
                        .fill(Color.white.opacity(0.16))
                        .glassEffect(.regular, in: Circle())
                } else {
                    Circle().fill(Color.white.opacity(0.05))
                }
                Text(dayNum(day))
                    .font(.system(size: 17, weight: .medium, design: .rounded))
                    .foregroundStyle(isFuture ? .white.opacity(0.28) : .white)
            }
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .padding(2)
            .overlay(
                Circle()
                    .stroke(isSelected ? .white : (isToday ? .white.opacity(0.55) : .clear),
                            lineWidth: isSelected ? 2.5 : 1.5)
                    .padding(2)
            )
        }
        .buttonStyle(.plain)
        .disabled(isFuture)
    }

    // MARK: - Stat cards (monthly average, or a tapped day)

    private func cardsRow(_ cards: [(String, String, Color)]) -> some View {
        HStack(spacing: 8) {
            ForEach(Array(cards.enumerated()), id: \.offset) { _, card in
                HStack(spacing: 8) {
                    Capsule().fill(card.2).frame(width: 3, height: 22)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(card.0)
                            .font(Theme.Font.rounded(11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.65))
                        Text(card.1)
                            .font(Theme.Font.rounded(17, weight: .bold))
                            .foregroundStyle(.white)
                            .minimumScaleFactor(0.6)
                            .lineLimit(1)
                            .contentTransition(.numericText())
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 10)
                .padding(.vertical, 10)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
    }

    private var statLabel: String {
        if let day = selectedDay {
            let f = DateFormatter.cached("EEE, d MMM")
            return f.string(from: day)
        }
        return "Monthly Average"
    }

    /// Totals for the tapped day, else month average per logged day.
    private var activeTotals: MonthMacroTotals {
        if let day = selectedDay {
            return MonthMacroTotals(byDay[cal.startOfDay(for: day)] ?? [])
        }
        return monthTotals.averaged(over: max(loggedDayCount, 1))
    }

    private var displayMacros: [(String, String, Color)] {
        let t = activeTotals
        return [
            ("Calories", "\(Int(t.calories.rounded()))kcal", Theme.metricCalories),
            ("Protein",  "\(Int(t.protein.rounded()))g",     Theme.metricProtein),
            ("Carbs",    "\(Int(t.carbs.rounded()))g",       Theme.metricCarbs)
        ]
    }

    private var displayMicros: [(String, String, Color)] {
        let t = activeTotals
        return [
            ("Fat",   "\(Int(t.fat.rounded()))g",   Theme.metricFat),
            ("Fiber", "\(Int(t.fiber.rounded()))g", Theme.metricSleep),
            ("Sugar", "\(Int(t.sugar.rounded()))g", Theme.readinessRed)
        ]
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
        selectedDay == nil ? "Avg/day" : nil
    }

    // MARK: - Data

    private func load() async {
        isLoading = true
        byDay = await service.fetchLogsForMonth(month, userId: userId)
        isLoading = false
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

    private func dayCalories(_ day: Date) -> Int {
        (byDay[cal.startOfDay(for: day)] ?? []).compactMap(\.calories).reduce(0, +)
    }

    // MARK: - Date helpers

    private func dayNum(_ d: Date) -> String { String(cal.component(.day, from: d)) }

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
