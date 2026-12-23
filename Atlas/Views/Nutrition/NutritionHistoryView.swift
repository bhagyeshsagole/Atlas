import SwiftUI

// MARK: - NutritionHistoryView
// Week strip (Mon–Sun calorie rings) + full calendar sheet.

struct NutritionHistoryView: View {

    let userId: UUID
    let goals: NutritionGoals?

    @State private var weekData: [Date: NutritionDayStatus] = [:]
    @State private var weekCalories: [Date: Int] = [:]
    @State private var showCalendar = false
    @State private var isLoading = true
    @Environment(\.atlasPreviewMode) private var previewMode

    init(
        userId: UUID,
        goals: NutritionGoals?,
        previewStatuses: [Date: NutritionDayStatus]? = nil,
        previewCalories: [Date: Int]? = nil
    ) {
        self.userId = userId
        self.goals = goals
        if let previewStatuses {
            _weekData = State(initialValue: previewStatuses)
            _weekCalories = State(initialValue: previewCalories ?? [:])
            _isLoading = State(initialValue: false)
        }
    }

    private var currentWeekDays: [Date] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        // Monday-anchored week
        let weekday = cal.component(.weekday, from: today)
        let daysFromMonday = (weekday + 5) % 7  // 0 = Monday
        guard let monday = cal.date(byAdding: .day, value: -daysFromMonday, to: today) else { return [] }
        return (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: monday) }
    }

    var body: some View {
        Button {
            showCalendar = true
        } label: {
            GlassEffectContainer {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    HStack {
                        HStack(spacing: 5) {
                            Image(systemName: "calendar")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Theme.textSecondary)
                            Text("THIS WEEK")
                                .font(Theme.Font.micro)
                                .foregroundStyle(Theme.textSecondary)
                        }
                        Spacer()
                        HStack(spacing: 3) {
                            Text("History")
                                .font(Theme.Font.micro)
                                .foregroundStyle(Theme.accent)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(Theme.accent)
                        }
                    }

                    HStack(spacing: 0) {
                        ForEach(currentWeekDays, id: \.self) { day in
                            dayRing(day)
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
                .padding(Theme.Spacing.md)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
            }
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showCalendar) {
            NutritionCalendarSheet(userId: userId, goals: goals)
                .presentationBackground(Theme.background)
        }
        .task {
            guard !previewMode else { return }
            await loadWeek()
        }
    }

    // MARK: - Day Ring

    private func dayRing(_ day: Date) -> some View {
        let cal = Calendar.current
        let isToday = cal.isDateInToday(day)
        let isFuture = day > cal.startOfDay(for: Date())
        let status = weekData[day] ?? .noData
        let calories = weekCalories[day] ?? 0
        let calTarget = Double(goals?.daily_calorie_target ?? 2200)
        let fill = isFuture ? 0.0 : min(Double(calories) / max(calTarget, 1), 1.0)

        let dayLetter: String = DateFormatter.cached("EEEEE").string(from: day)
        let dayNumber: String = DateFormatter.cached("d").string(from: day)

        let ringColor: Color = isFuture ? Theme.textSecondary.opacity(0.2)
            : (status == .noData ? Theme.textSecondary.opacity(0.25) : status.color)

        return VStack(spacing: 4) {
            Text(dayLetter)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(isToday ? Theme.accent : Theme.textSecondary)

            ZStack {
                Circle()
                    .stroke(ringColor.opacity(0.2), lineWidth: 3)
                    .frame(width: 32, height: 32)

                if fill > 0 {
                    Circle()
                        .trim(from: 0, to: CGFloat(fill))
                        .stroke(ringColor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: 32, height: 32)
                }

                if isToday {
                    Circle()
                        .stroke(Theme.accent, lineWidth: 1.5)
                        .frame(width: 26, height: 26)
                }

                Text(dayNumber)
                    .font(.system(size: 10, weight: isToday ? .bold : .medium))
                    .foregroundStyle(isToday ? Theme.accent : (isFuture ? Theme.textSecondary.opacity(0.3) : Theme.textPrimary))
            }
        }
    }

    // MARK: - Data Loading

    private func loadWeek() async {
        guard let first = currentWeekDays.first, let last = currentWeekDays.last else { return }
        isLoading = true
        let byDay = await NutritionService.shared.fetchLogsForRange(from: first, to: last, userId: userId)
        var statuses: [Date: NutritionDayStatus] = [:]
        var calories: [Date: Int] = [:]
        let today = Calendar.current.startOfDay(for: Date())
        for day in currentWeekDays {
            let logs = byDay[day] ?? []
            calories[day] = logs.compactMap(\.calories).reduce(0, +)
            statuses[day] = dayStatus(logs: logs, goals: goals, isToday: day == today)
        }
        weekData = statuses
        weekCalories = calories
        isLoading = false
    }
}

// MARK: - NutritionCalendarSheet

struct NutritionCalendarSheet: View {

    let userId: UUID
    let goals: NutritionGoals?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.atlasPreviewMode) private var previewMode
    @State private var displayMonth: Date = Calendar.current.date(
        from: Calendar.current.dateComponents([.year, .month], from: Date())
    ) ?? Date()
    @State private var monthData: [Date: NutritionDayStatus] = [:]
    @State private var monthCalories: [Date: Int] = [:]
    @State private var isLoading = false
    @State private var selectedDay: Date? = nil

    init(
        userId: UUID,
        goals: NutritionGoals?,
        previewStatuses: [Date: NutritionDayStatus]? = nil,
        previewCalories: [Date: Int]? = nil
    ) {
        self.userId = userId
        self.goals = goals
        if let previewStatuses {
            _monthData = State(initialValue: previewStatuses)
            _monthCalories = State(initialValue: previewCalories ?? [:])
        }
    }

    private var calendarDays: [Date?] {
        let cal = Calendar.current
        guard let range = cal.range(of: .day, in: .month, for: displayMonth),
              let firstDay = cal.date(from: cal.dateComponents([.year, .month], from: displayMonth))
        else { return [] }

        // Day of week for first day (Monday = 0)
        let firstWeekday = (cal.component(.weekday, from: firstDay) + 5) % 7
        var days: [Date?] = Array(repeating: nil, count: firstWeekday)
        for offset in 0..<range.count {
            days.append(cal.date(byAdding: .day, value: offset, to: firstDay))
        }
        // Pad to complete last week row
        while days.count % 7 != 0 { days.append(nil) }
        return days
    }

    private var monthLabel: String {
        let f = DateFormatter.cached("MMMM yyyy")
        return f.string(from: displayMonth)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.Spacing.lg) {
                    Spacer().frame(height: Theme.Spacing.xs)

                    // Month navigation
                    monthNavigator

                    // Calendar grid
                    calendarGrid

                    // Legend
                    legendRow

                    Spacer().frame(height: 60)
                }
                .padding(.horizontal, Theme.Spacing.md)
            }
            .atlasBackground()
            .navigationTitle("Nutrition History")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Done") { dismiss() }
                        .tint(Theme.accent)
                }
            }
            .sheet(item: Binding(
                get: { selectedDay.map { CalDate($0) } },
                set: { selectedDay = $0?.date }
            )) { item in
                DayNutritionSheet(date: item.date, userId: userId, goals: goals)
                    .presentationBackground(Color.black)
                    .onDisappear {
                        guard !previewMode else { return }
                        Task { await loadMonth() }
                    }
            }
        }
        .task {
            guard !previewMode else { return }
            await loadMonth()
        }
    }

    // MARK: - Month Navigator

    private var monthNavigator: some View {
        GlassEffectContainer {
            HStack {
                Button {
                    shiftMonth(by: -1)
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)

                Spacer()

                if isLoading {
                    HStack(spacing: 6) {
                        ProgressView().scaleEffect(0.8).tint(Theme.accent)
                        Text(monthLabel)
                            .font(Theme.Font.rounded(16, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                    }
                } else {
                    Text(monthLabel)
                        .font(Theme.Font.rounded(16, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                }

                Spacer()

                Button {
                    shiftMonth(by: 1)
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(canGoForward ? Theme.accent : Theme.textSecondary.opacity(0.3))
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
                .disabled(!canGoForward)
            }
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.vertical, Theme.Spacing.sm)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
        }
    }

    private var canGoForward: Bool {
        let cal = Calendar.current
        let thisMonth = cal.date(from: cal.dateComponents([.year, .month], from: Date())) ?? Date()
        return displayMonth < thisMonth
    }

    // MARK: - Calendar Grid

    private var calendarGrid: some View {
        GlassEffectContainer {
            VStack(spacing: 0) {
                // Day headers
                HStack(spacing: 0) {
                    ForEach(["M", "T", "W", "T", "F", "S", "S"], id: \.self) { letter in
                        Text(letter)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.textSecondary)
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, Theme.Spacing.sm)
                .padding(.vertical, Theme.Spacing.sm)

                Divider().background(Theme.textSecondary.opacity(0.1))

                // Weeks
                let rows = calendarDays.chunked(into: 7)
                ForEach(rows.indices, id: \.self) { rowIdx in
                    HStack(spacing: 0) {
                        ForEach(0..<7, id: \.self) { col in
                            let day = rows[rowIdx][col]
                            calendarCell(day)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .padding(.horizontal, Theme.Spacing.xs)
                    .padding(.vertical, 4)
                }
                .padding(.bottom, Theme.Spacing.sm)
            }
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
        }
    }

    private func calendarCell(_ day: Date?) -> some View {
        guard let day else {
            return AnyView(Color.clear.frame(height: 48))
        }

        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let isToday = cal.isDateInToday(day)
        let isFuture = day > today
        let status = monthData[day] ?? .noData
        let calories = monthCalories[day] ?? 0

        let dayNumber: String = DateFormatter.cached("d").string(from: day)

        let bgColor: Color = {
            if isFuture { return Color.clear }
            if status == .noData { return Color.clear }
            return status.color.opacity(0.18)
        }()

        let textColor: Color = {
            if isFuture { return Theme.textSecondary.opacity(0.3) }
            if isToday { return Theme.accent }
            if status == .noData { return Theme.textSecondary.opacity(0.6) }
            return status.color
        }()

        return AnyView(
            Button {
                if !isFuture { selectedDay = day }
            } label: {
                VStack(spacing: 2) {
                    ZStack {
                        Circle()
                            .fill(bgColor)
                            .frame(width: 34, height: 34)

                        if isToday {
                            Circle()
                                .stroke(Theme.accent, lineWidth: 1.5)
                                .frame(width: 34, height: 34)
                        }

                        Text(dayNumber)
                            .font(.system(size: 13, weight: isToday ? .bold : .medium))
                            .foregroundStyle(textColor)
                    }

                    if !isFuture && calories > 0 {
                        Text("\(calories)")
                            .font(.system(size: 8, weight: .medium))
                            .foregroundStyle(textColor.opacity(0.8))
                            .monospacedDigit()
                    } else {
                        Spacer().frame(height: 10)
                    }
                }
                .frame(height: 48)
            }
            .buttonStyle(.plain)
            .disabled(isFuture)
        )
    }

    // MARK: - Legend

    private var legendRow: some View {
        HStack(spacing: Theme.Spacing.md) {
            legendChip(color: Theme.readinessGreen, label: "On track")
            legendChip(color: Theme.readinessYellow, label: "Partial")
            legendChip(color: Theme.readinessRed, label: "Off")
            legendChip(color: Theme.textSecondary.opacity(0.4), label: "No data")
            Spacer()
        }
        .padding(.horizontal, Theme.Spacing.xs)
    }

    private func legendChip(color: Color, label: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label).font(Theme.Font.micro).foregroundStyle(Theme.textSecondary)
        }
    }

    // MARK: - Data Loading

    private func loadMonth() async {
        isLoading = true
        let byDay = await NutritionService.shared.fetchLogsForMonth(displayMonth, userId: userId)
        let today = Calendar.current.startOfDay(for: Date())
        var statuses: [Date: NutritionDayStatus] = [:]
        var calories: [Date: Int] = [:]
        for (day, logs) in byDay {
            calories[day] = logs.compactMap(\.calories).reduce(0, +)
            statuses[day] = dayStatus(logs: logs, goals: goals, isToday: day == today)
        }
        monthData = statuses
        monthCalories = calories
        isLoading = false
    }

    private func shiftMonth(by value: Int) {
        guard let next = Calendar.current.date(byAdding: .month, value: value, to: displayMonth) else { return }
        displayMonth = next
        guard !previewMode else { return }
        Task { await loadMonth() }
    }
}

// MARK: - CalDate (Identifiable wrapper)

private struct CalDate: Identifiable {
    let id: Date
    var date: Date { id }
    init(_ date: Date) { id = date }
}

// MARK: - Array chunked helper

private extension Array {
    func chunked(into size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map {
            Array(self[$0..<Swift.min($0 + size, count)])
        }
    }
}

// MARK: - dayStatus helper (shared by both views)

private func dayStatus(logs: [FoodLog], goals: NutritionGoals?, isToday: Bool) -> NutritionDayStatus {
    guard !logs.isEmpty else { return .noData }
    if isToday { return .inProgress }
    let calories = logs.compactMap(\.calories).reduce(0, +)
    let protein  = logs.compactMap(\.protein_g).reduce(0.0, +)
    let calTarget  = goals?.daily_calorie_target ?? 2200
    let calFloor   = goals?.calorieFloor ?? max(0, calTarget - 200)
    let proTarget  = Double(goals?.daily_protein_target_g ?? 160)
    let calOk = calories >= calFloor && calories <= calTarget + 150
    let proOk = protein >= proTarget * 0.85
    if calOk && proOk { return .green }
    if calOk || proOk { return .yellow }
    return .red
}
