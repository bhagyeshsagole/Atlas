import SwiftUI

// MARK: - NutritionDashboardView
// Full-screen nutrition dashboard inspired by a calm, gradient health UI:
//   • arced week strip that pulls down / taps open into a full month calendar
//   • Calories / Protein hero toggle with a huge headline number
//   • swipeable liquid-glass macro pages (percent → grams → micros)
//   • Daily Updates split between time-wise Meals and per-meal Advice

struct NutritionDashboardView: View {

    let userId: UUID
    var showsCloseButton: Bool = true

    @Environment(\.dismiss) private var dismiss
    @Environment(\.atlasPreviewMode) private var previewMode
    private let service = NutritionService.shared

    @State private var selectedDate: Date = Calendar.current.startOfDay(for: Date())

    @State private var metric: NutriMetric = .calories
    @State private var macroPage = 0
    @State private var updatesTab: UpdatesTab = .meals

    @State private var dayLogs: [FoodLog] = []
    @State private var isLoadingDay = false
    @State private var showMealLog = false
    @State private var showMonthly = false
    @State private var editingLog: FoodLog? = nil
    @State private var mealPopup: MealGroup? = nil
    @State private var macroPopup: MacroInfo? = nil
    @State private var showShareSheet = false

    @Namespace private var metricNS
    @Namespace private var updatesNS
    private let cal = Calendar.current

    init(
        userId: UUID,
        showsCloseButton: Bool = true,
        previewLogs: [FoodLog]? = nil
    ) {
        self.userId = userId
        self.showsCloseButton = showsCloseButton
        if let previewLogs {
            _dayLogs = State(initialValue: previewLogs)
        }
    }

    enum NutriMetric: String, CaseIterable, Identifiable {
        case calories = "Calories"
        case protein  = "Protein"
        var id: String { rawValue }
    }

    enum UpdatesTab: String, CaseIterable, Identifiable {
        case meals   = "Meals"
        case insight = "Insight"
        var id: String { rawValue }
    }

    // MARK: - Body

    var body: some View {
        ZStack {
            backdrop

            ScrollView {
                VStack(spacing: 24) {
                    dateHeader

                    metricToggle

                    heroNumber

                    macroPages
                        .padding(.horizontal, 20)

                    dailyUpdates
                        .padding(.horizontal, 20)
                        .padding(.bottom, 120)
                }
            }
            .scrollIndicators(.hidden)

            topBar

            if let group = mealPopup {
                mealPopupOverlay(group)
            }

            if let info = macroPopup {
                macroPopupOverlay(info)
            }
        }
        .task {
            guard !previewMode else { return }
            await initialLoad()
        }
        .onChange(of: selectedDate) { _, _ in
            guard !previewMode else { return }
            Task { await loadDay() }
        }
        .fullScreenCover(isPresented: $showMonthly) {
            MonthlyNutritionView(userId: userId)
                .presentationBackground(Theme.background)
        }
        .fullScreenCover(isPresented: $showShareSheet) {
            NutritionSnapshotPreviewSheet(
                dateLabel:    snapshotDateLabel,
                dateSubtitle: nil,
                calories:     totals.calories,
                calorieGoal:  service.goals?.daily_calorie_target,
                protein:      totals.protein,
                carbs:        totals.carbs,
                fat:          totals.fat,
                fiber:        totals.fiber,
                sugar:        totals.sugar,
                sodium:       totals.sodium,
                scoreValue:   dayLogs.isEmpty ? nil : blueprintScore.value,
                scoreLabel:   dayLogs.isEmpty ? nil : blueprintScore.label,
                scoreColor:   dayLogs.isEmpty ? nil : blueprintScore.color,
                statusPhrases: snapshotPhrases
            )
            .presentationBackground(Color.black)
        }
        .sheet(isPresented: $showMealLog) {
            MealLogSheet(userId: userId) {
                Task { await loadDay() }
            }
            .presentationBackground(Theme.background)
        }
        .sheet(item: $editingLog) { log in
            MealEditSheet(log: log, userId: userId) {
                Task { await loadDay() }
            }
            .presentationBackground(Theme.background)
        }
    }

    // MARK: - Backdrop (the blue gradient, fading into the dark app)

    private var backdrop: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            LinearGradient(
                colors: [
                    Color(hex: "2E7DFF"),
                    Color(hex: "1E5FE0").opacity(0.65),
                    Color(hex: "0B1E45").opacity(0.4),
                    Color.black
                ],
                startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea()
            // soft top glow
            RadialGradient(
                colors: [Color(hex: "8FC0FF").opacity(0.45), .clear],
                center: .init(x: 0.5, y: 0.0), startRadius: 4, endRadius: 320
            )
            .ignoresSafeArea()
        }
    }

    // MARK: - Top buttons

    private var topBar: some View {
        VStack {
            HStack {
                if showsCloseButton {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                            .contentShape(Circle())
                            .glassEffect(.regular.interactive(), in: Circle())
                    }
                    .buttonStyle(.plain)
                } else {
                    // Snapshot / share button (main Nutrition tab only)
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

                Spacer()

                // Calendar → opens the standalone Monthly view
                Button { showMonthly = true } label: {
                    Image(systemName: "calendar")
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

    // MARK: - Date Header (arced week strip)

    private var dateHeader: some View {
        HStack(alignment: .center, spacing: 0) {
            ForEach(-2...2, id: \.self) { offset in
                let date = cal.date(byAdding: .day, value: offset, to: selectedDate) ?? selectedDate
                dateCell(date, offset: offset)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 50)
        .contentShape(Rectangle())
        // Swipe horizontally to move day-to-day; pull down to open the month view.
        .highPriorityGesture(
            DragGesture(minimumDistance: 20)
                .onEnded { v in
                    let dx = v.translation.width, dy = v.translation.height
                    if abs(dy) > abs(dx) {
                        if dy > 28 { showMonthly = true }
                    } else if dx < -30 { shiftDay(1) }
                    else if dx > 30 { shiftDay(-1) }
                }
        )
    }

    private func dateCell(_ date: Date, offset: Int) -> some View {
        let isSelected = offset == 0
        let dist = abs(offset)
        let isFuture = cal.startOfDay(for: date) > cal.startOfDay(for: Date())
        let opacity = isFuture ? 0.3 : (isSelected ? 1.0 : (dist == 1 ? 0.7 : 0.45))
        return Button {
            withAnimation(.spring(duration: 0.35)) { selectedDate = cal.startOfDay(for: date) }
            Haptics.selection()
        } label: {
            VStack(spacing: 4) {
                Text(weekdayShort(date))
                    .font(Theme.Font.rounded(13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                Text(dayNum(date))
                    .font(.system(size: isSelected ? 30 : 20,
                                  weight: isSelected ? .bold : .semibold, design: .rounded))
                    .foregroundStyle(.white)
                Circle()
                    .fill(.white)
                    .frame(width: 5, height: 5)
                    .opacity(isSelected ? 1 : 0)
            }
            .opacity(opacity)
        }
        .buttonStyle(.plain)
        .disabled(isFuture)
    }

    private func shiftDay(_ delta: Int) {
        guard let d = cal.date(byAdding: .day, value: delta, to: selectedDate) else { return }
        if cal.startOfDay(for: d) > cal.startOfDay(for: Date()) { return }   // no future
        withAnimation(.spring(duration: 0.35)) { selectedDate = cal.startOfDay(for: d) }
        Haptics.selection()
    }

    // MARK: - Metric Toggle (sliding pill via matchedGeometryEffect)

    private var metricToggle: some View {
        HStack(spacing: 4) {
            ForEach(NutriMetric.allCases) { m in
                let on = metric == m
                Button {
                    withAnimation(.snappy(duration: 0.25)) { metric = m }
                    Haptics.selection()
                } label: {
                    Text(m.rawValue)
                        .font(Theme.Font.rounded(15, weight: .semibold))
                        .foregroundStyle(on ? Color(hex: "1E5FE0") : .white.opacity(0.85))
                        .padding(.horizontal, 20)
                        .padding(.vertical, 9)
                        .background {
                            if on {
                                Capsule().fill(.white)
                                    .matchedGeometryEffect(id: "metricPill", in: metricNS)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .glassEffect(.regular, in: Capsule())
    }

    // MARK: - Hero Number

    private var totals: MacroTotals { MacroTotals(dayLogs) }

    private var heroNumber: some View {
        let goalsCal = service.goals?.daily_calorie_target ?? 2200
        let goalsPro = service.goals?.daily_protein_target_g ?? 160
        let value = metric == .calories ? totals.calories : Int(totals.protein.rounded())
        let goal  = metric == .calories ? goalsCal : goalsPro
        let unit  = metric == .calories ? "Calories" : "Protein (g)"
        return VStack(spacing: 2) {
            Text("\(value)")
                .font(.system(size: 92, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .contentTransition(.numericText())
                .animation(.snappy, value: value)
                .shadow(color: Color(hex: "8FC0FF").opacity(0.5), radius: 24)
                .background(
                    Circle().fill(Color(hex: "8FC0FF").opacity(0.18)).blur(radius: 60)
                        .frame(width: 240, height: 240)
                )
            Text(unit)
                .font(Theme.Font.rounded(15, weight: .medium))
                .foregroundStyle(.white.opacity(0.75))
            Text("of \(goal) \(metric == .calories ? "kcal" : "g") goal")
                .font(Theme.Font.micro)
                .foregroundStyle(.white.opacity(0.5))

            // reserved status slot — keeps layout steady while a day loads
            ZStack {
                if isLoadingDay {
                    ProgressView()
                        .tint(.white)
                        .scaleEffect(0.7)
                }
            }
            .frame(height: 18)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Macro Pages (swipeable glass cards)

    private var macroPages: some View {
        VStack(spacing: 10) {
            TabView(selection: $macroPage) {
                macroRow(macroGramCards).tag(0)
                macroRow(microCards).tag(1)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: 108)

            HStack(spacing: 6) {
                ForEach(0..<2, id: \.self) { i in
                    Capsule()
                        .fill(.white.opacity(i == macroPage ? 0.95 : 0.3))
                        .frame(width: i == macroPage ? 16 : 6, height: 6)
                }
            }
            .animation(.snappy, value: macroPage)
        }
    }

    private func macroRow(_ cards: [MacroCardData]) -> some View {
        HStack(spacing: 10) {
            ForEach(cards) { card in
                Button {
                    if let info = card.info {
                        withAnimation(.spring(duration: 0.3)) { macroPopup = info }
                        Haptics.selection()
                    }
                } label: {
                    VStack(spacing: 8) {
                        Text(card.label)
                            .font(Theme.Font.rounded(13, weight: .medium))
                            .foregroundStyle(.white.opacity(0.7))
                        Text(card.value)
                            .font(Theme.Font.rounded(24, weight: .bold))
                            .foregroundStyle(.white)
                            .minimumScaleFactor(0.6)
                            .lineLimit(1)
                        // proper progress bar: full track + fill, inset from the edges
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(.white.opacity(0.14))
                                    .frame(height: 5)
                                Capsule().fill(card.color)
                                    .frame(width: geo.size.width * min(1, max(0.04, card.fraction)), height: 5)
                                    .animation(.snappy, value: card.fraction)
                            }
                        }
                        .frame(height: 5)
                        .padding(.horizontal, 16)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 18)
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    // status dot — top-right, like the recording indicator
                    .overlay(alignment: .topTrailing) {
                        Circle()
                            .fill(card.dot)
                            .frame(width: 9, height: 9)
                            .shadow(color: card.dot.opacity(0.7), radius: 3)
                            .padding(10)
                            .opacity(card.dot == .clear ? 0 : 1)
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 2)
    }

    private var macroGramCards: [MacroCardData] {
        let proTarget = Double(service.goals?.daily_protein_target_g ?? 160)
        let carbTarget = Double(goalCalTarget) * 0.45 / 4
        let fatCap = Double(goalCalTarget) * 0.30 / 9
        return [
            reachCard(label: "Protein", value: totals.protein, target: proTarget, unit: "g",
                      color: Theme.metricProtein),
            reachCard(label: "Carbs", value: totals.carbs, target: carbTarget, unit: "g",
                      color: Theme.metricCarbs),
            capCard(label: "Fat", value: totals.fat, cap: fatCap, unit: "g",
                    color: Theme.metricFat)
        ]
    }

    private var microCards: [MacroCardData] {
        let fiberTarget = Double(service.goals?.daily_fiber_target_g ?? 30)
        return [
            reachCard(label: "Fiber", value: totals.fiber, target: fiberTarget, unit: "g",
                      color: Theme.metricSleep),
            capCard(label: "Sugar", value: totals.sugar, cap: 50, unit: "g",
                    color: Theme.readinessRed),
            capCard(label: "Sodium", value: totals.sodium, cap: 2300, unit: "mg",
                    color: Theme.readinessYellow)
        ]
    }

    // "Reach" macros (Protein, Carbs, Fiber): hitting the target is the goal.
    private func reachCard(label: String, value: Double, target: Double, unit: String, color: Color) -> MacroCardData {
        let frac = target > 0 ? value / target : 0
        let v = Int(value.rounded()), t = Int(target.rounded())
        let dot: Color
        let msg: String
        if value <= 0 {
            dot = Theme.readinessRed
            msg = "Aim for about **\(t)\(unit)** of **\(label)** today. You haven't logged any yet."
        } else if frac < 0.85 {
            dot = Theme.readinessYellow
            msg = "You're at **\(v)\(unit)** of your **\(t)\(unit)** **\(label)** goal. About **\(max(0, t - v))\(unit)** to go."
        } else {
            dot = Theme.readinessGreen
            msg = "Nice, **\(v)\(unit)** of **\(label)** hits your **\(t)\(unit)** goal. You're set here."
        }
        return MacroCardData(label: label, value: "\(v)\(unit)", color: color, fraction: frac,
                             dot: dot, info: MacroInfo(title: label, message: msg, dot: dot))
    }

    // "Cap" macros (Fat, Sugar, Sodium): staying under the limit is the goal.
    private func capCard(label: String, value: Double, cap: Double, unit: String, color: Color) -> MacroCardData {
        let frac = cap > 0 ? value / cap : 0
        let v = Int(value.rounded()), c = Int(cap.rounded())
        let dot: Color
        let msg: String
        if frac <= 1.0 {
            dot = Theme.readinessGreen
            msg = "**\(v)\(unit)** of **\(label)**, comfortably under your **\(c)\(unit)** limit. Keep it up."
        } else if frac <= 1.3 {
            dot = Theme.readinessYellow
            msg = "**\(v)\(unit)** of **\(label)**, a little over the **\(c)\(unit)** mark. Ease off on the next meal."
        } else {
            dot = Theme.readinessRed
            msg = "**\(v)\(unit)** of **\(label)** is well past the **\(c)\(unit)** limit. Keep the rest of the day light on it."
        }
        return MacroCardData(label: label, value: "\(v)\(unit)", color: color, fraction: frac,
                             dot: dot, info: MacroInfo(title: label, message: msg, dot: dot))
    }

    // MARK: - Daily Updates

    private var dailyUpdates: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                Text("Daily Updates")
                    .font(Theme.Font.rounded(22, weight: .bold))
                    .foregroundStyle(.white)

                Spacer()

                // Prominent log button — bigger, labelled, blue-tinted
                Button { showMealLog = true } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 17, weight: .semibold))
                        Text("Log Meal")
                            .font(Theme.Font.rounded(15, weight: .bold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .frame(height: 46)
                    .background(Color(hex: "2E7DFF").opacity(0.30), in: Capsule())
                    .glassEffect(.regular.interactive(), in: Capsule())
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 4) {
                ForEach(UpdatesTab.allCases) { tab in
                    let on = updatesTab == tab
                    Button {
                        withAnimation(.snappy(duration: 0.25)) { updatesTab = tab }
                        Haptics.selection()
                    } label: {
                        Text(tab.rawValue)
                            .font(Theme.Font.rounded(15, weight: .semibold))
                            .foregroundStyle(on ? Color(hex: "1E5FE0") : .white.opacity(0.8))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background {
                                if on {
                                    Capsule().fill(.white)
                                        .matchedGeometryEffect(id: "updatesPill", in: updatesNS)
                                }
                            }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(4)
            .glassEffect(.regular, in: Capsule())

            if updatesTab == .meals { mealsList } else { insightView }
        }
    }

    private var sortedLogs: [FoodLog] {
        dayLogs.sorted { ($0.loggedAtDate ?? .distantPast) < ($1.loggedAtDate ?? .distantPast) }
    }

    // MARK: Meals — grouped by meal, macros shown, long-press for detail

    /// Group the day's logs into one row per meal type (Breakfast, Lunch …).
    private var mealGroups: [MealGroup] {
        let grouped = Dictionary(grouping: dayLogs, by: { $0.meal_type })
        return grouped.map { type, logs in
            let sorted = logs.sorted { ($0.loggedAtDate ?? .distantPast) < ($1.loggedAtDate ?? .distantPast) }
            return MealGroup(id: type, label: sorted.first?.mealTypeLabel ?? type.capitalized,
                             date: sorted.first?.loggedAtDate, logs: sorted)
        }
        .sorted { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
    }

    private var mealsList: some View {
        VStack(spacing: 0) {
            if mealGroups.isEmpty {
                mealsEmptyCTA
            } else {
                ForEach(Array(mealGroups.enumerated()), id: \.element.id) { idx, group in
                    timelineRow(group, isLast: idx == mealGroups.count - 1)
                }
            }
        }
    }

    // Large, inviting log-a-meal CTA shown when no meals are logged
    private var mealsEmptyCTA: some View {
        Button { showMealLog = true } label: {
            VStack(spacing: 16) {
                ZStack {
                    Circle()
                        .fill(Color(hex: "2E7DFF").opacity(0.18))
                        .frame(width: 72, height: 72)
                    Image(systemName: "fork.knife")
                        .font(.system(size: 28, weight: .light))
                        .foregroundStyle(.white.opacity(0.85))
                }
                VStack(spacing: 6) {
                    Text("Log a Meal")
                        .font(Theme.Font.rounded(20, weight: .bold))
                        .foregroundStyle(.white)
                    Text("Track what you eat — breakfast,\nlunch, dinner or snacks")
                        .font(Theme.Font.callout)
                        .foregroundStyle(.white.opacity(0.55))
                        .multilineTextAlignment(.center)
                }
                HStack(spacing: 6) {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 13))
                    Text("Tap to add")
                        .font(Theme.Font.rounded(13, weight: .semibold))
                }
                .foregroundStyle(Color(hex: "8FC0FF"))
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
            .padding(.horizontal, 16)
            .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func timelineRow(_ group: MealGroup, isLast: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(hourLabel(group.date))
                .font(Theme.Font.rounded(14, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .frame(width: 46, alignment: .trailing)
                .padding(.top, 16)

            VStack(spacing: 0) {
                Circle()
                    .fill(Color(hex: "8FC0FF"))
                    .frame(width: 9, height: 9)
                    .padding(.top, 17)
                if !isLast {
                    Rectangle()
                        .fill(.white.opacity(0.18))
                        .frame(width: 2)
                        .frame(maxHeight: .infinity)
                }
            }
            .frame(width: 12)

            // Meal card — tap or long-press opens the detail popup
            Button { withAnimation(.spring(duration: 0.3)) { mealPopup = group } } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(group.label)
                            .font(Theme.Font.rounded(15, weight: .bold))
                            .foregroundStyle(.white)
                        Spacer()
                        Text("\(group.calories)")
                            .font(Theme.Font.rounded(16, weight: .bold))
                            .foregroundStyle(.white)
                        Text("kcal")
                            .font(Theme.Font.micro)
                            .foregroundStyle(.white.opacity(0.5))
                    }
                    // macros line
                    HStack(spacing: 10) {
                        macroTag("P", group.protein, Theme.metricProtein)
                        macroTag("C", group.carbs, Theme.metricCarbs)
                        macroTag("F", group.fat, Theme.metricFat)
                        Spacer()
                        Text("\(group.logs.count) item\(group.logs.count == 1 ? "" : "s")")
                            .font(Theme.Font.micro)
                            .foregroundStyle(.white.opacity(0.45))
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(.plain)
            .onLongPressGesture(minimumDuration: 0.3) {
                Haptics.medium()
                withAnimation(.spring(duration: 0.3)) { mealPopup = group }
            }
            .padding(.bottom, isLast ? 0 : 10)
        }
    }

    private func macroTag(_ letter: String, _ grams: Double, _ color: Color) -> some View {
        HStack(spacing: 3) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text("\(Int(grams.rounded()))\(letter)")
                .font(Theme.Font.rounded(12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
        }
    }

    private func hourLabel(_ date: Date?) -> String {
        guard let d = date else { return "--" }
        let f = DateFormatter.cached("ha")
        return f.string(from: d).lowercased()
    }

    // MARK: Meal detail popup (liquid glass)

    private func mealPopupOverlay(_ group: MealGroup) -> some View {
        ZStack {
            Color.black.opacity(0.55)
                .ignoresSafeArea()
                .onTapGesture { withAnimation(.spring(duration: 0.3)) { mealPopup = nil } }

            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(group.label)
                            .font(Theme.Font.rounded(20, weight: .bold))
                            .foregroundStyle(.white)
                        if let d = group.date {
                            Text(d, format: .dateTime.hour().minute())
                                .font(Theme.Font.micro)
                                .foregroundStyle(.white.opacity(0.55))
                        }
                    }
                    Spacer()
                    Button { withAnimation(.spring(duration: 0.3)) { mealPopup = nil } } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 32, height: 32)
                            .glassEffect(.regular.interactive(), in: Circle())
                    }
                    .buttonStyle(.plain)
                }

                // Natural-language summary
                Text(mealNarrative(group))
                    .font(Theme.Font.rounded(16, weight: .regular))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)

                // Macro chips
                HStack(spacing: 8) {
                    popupMacro("\(group.calories)", "kcal", .white)
                    popupMacro("\(Int(group.protein.rounded()))g", "protein", Theme.metricProtein)
                    popupMacro("\(Int(group.carbs.rounded()))g", "carbs", Theme.metricCarbs)
                    popupMacro("\(Int(group.fat.rounded()))g", "fat", Theme.metricFat)
                }

                Divider().overlay(.white.opacity(0.12))

                // Items (tap to edit)
                VStack(spacing: 8) {
                    ForEach(group.logs) { log in
                        Button {
                            withAnimation(.spring(duration: 0.3)) { mealPopup = nil }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { editingLog = log }
                        } label: {
                            HStack {
                                Text(log.description)
                                    .font(Theme.Font.rounded(14, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                Spacer()
                                if let c = log.calories {
                                    Text("\(c) kcal")
                                        .font(Theme.Font.micro)
                                        .foregroundStyle(.white.opacity(0.55))
                                }
                                Image(systemName: "pencil")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.4))
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: 360)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .padding(.horizontal, 24)
            .transition(.scale(scale: 0.92).combined(with: .opacity))
        }
    }

    // MARK: Macro info popup (tap a macro pill)

    private func macroPopupOverlay(_ info: MacroInfo) -> some View {
        ZStack {
            Color.black.opacity(0.55)
                .ignoresSafeArea()
                .onTapGesture { withAnimation(.spring(duration: 0.3)) { macroPopup = nil } }

            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Circle().fill(info.dot).frame(width: 11, height: 11)
                        .shadow(color: info.dot.opacity(0.7), radius: 3)
                    Text(info.title)
                        .font(Theme.Font.rounded(20, weight: .bold))
                        .foregroundStyle(.white)
                    Spacer()
                    Button { withAnimation(.spring(duration: 0.3)) { macroPopup = nil } } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 32, height: 32)
                            .glassEffect(.regular.interactive(), in: Circle())
                    }
                    .buttonStyle(.plain)
                }

                Text((try? AttributedString(markdown: info.message)) ?? AttributedString(info.message))
                    .font(Theme.Font.rounded(16, weight: .regular))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)

                let contributions = macroContributions(for: info.title)
                if !contributions.rows.isEmpty {
                    Divider().overlay(.white.opacity(0.16))
                    VStack(spacing: 7) {
                        ForEach(contributions.rows, id: \.id) { row in
                            HStack(spacing: 10) {
                                Text(row.description)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.9))
                                    .lineLimit(1)
                                Spacer()
                                Text(formatContribution(row.value, macro: info.title))
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(info.dot)
                            }
                        }
                        if contributions.more > 0 {
                            Text("+\(contributions.more) more")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.white.opacity(0.55))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: 340)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .padding(.horizontal, 24)
            .transition(.scale(scale: 0.92).combined(with: .opacity))
        }
    }

    private func macroContributions(for macro: String) -> (rows: [(id: UUID, description: String, value: Double)], more: Int) {
        let valued = dayLogs.compactMap { log -> (UUID, String, Double)? in
            let value: Double?
            switch macro {
            case "Protein": value = log.protein_g
            case "Carbs": value = log.carbs_g
            case "Fat": value = log.fat_g
            case "Fiber": value = log.fiber_g
            case "Sugar": value = log.sugar_g
            case "Sodium": value = log.sodium_mg
            default: value = nil
            }
            guard let value, value > 0 else { return nil }
            return (log.id, log.description, value)
        }.sorted { $0.2 > $1.2 }
        return (valued.prefix(4).map { (id: $0.0, description: $0.1, value: $0.2) }, max(0, valued.count - 4))
    }

    private func formatContribution(_ value: Double, macro: String) -> String {
        if macro == "Sodium" { return "\(Int(value.rounded()).formatted()) mg" }
        return value >= 10 ? "\(Int(value.rounded())) g" : String(format: "%.1f g", value)
    }

    private func popupMacro(_ value: String, _ label: String, _ color: Color) -> some View {
        VStack(spacing: 1) {
            Text(value).font(Theme.Font.rounded(15, weight: .bold)).foregroundStyle(color)
            Text(label).font(.system(size: 9, weight: .medium)).foregroundStyle(.white.opacity(0.5))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    /// "You had **Rice**, **Whole milk**, and **Idli with sambar**."
    private func mealNarrative(_ group: MealGroup) -> AttributedString {
        let names = group.logs.map { "**\($0.description)**" }
        let joined: String
        switch names.count {
        case 0:  joined = ""
        case 1:  joined = names[0]
        case 2:  joined = "\(names[0]) and \(names[1])"
        default: joined = names.dropLast().joined(separator: ", ") + ", and " + names.last!
        }
        let md = joined.isEmpty ? "Nothing recorded." : "You had \(joined)."
        return (try? AttributedString(markdown: md)) ?? AttributedString(md)
    }

    // MARK: Insight — score, status phrases, and rotating guidance

    private var daySummaryModel: DailyNutritionSummary {
        let t = totals
        return DailyNutritionSummary(
            totalCalories: t.calories, totalProteinG: t.protein, totalCarbsG: t.carbs,
            totalFatG: t.fat, totalFiberG: t.fiber, totalSugarG: t.sugar,
            totalSodiumMg: t.sodium, totalSaturatedFatG: t.saturatedFat, logs: dayLogs)
    }

    private var blueprintScore: NutritionScoring.MealScore {
        NutritionScoring.mealScore(summary: daySummaryModel, goals: service.goals)
    }

    // Goal helpers
    private var goalCalTarget: Int { service.goals?.daily_calorie_target ?? 2200 }
    private var goalCalFloor: Int  { service.goals?.calorieFloor ?? max(0, goalCalTarget - 200) }
    private var goalProtein: Int   { service.goals?.daily_protein_target_g ?? 160 }
    private var goalFiber: Int     { service.goals?.daily_fiber_target_g ?? 30 }

    /// Day-stable seed so copy varies day-to-day and as meals are logged.
    private var insightSeed: Int {
        (cal.ordinality(of: .day, in: .year, for: selectedDate) ?? 1) + dayLogs.count
    }
    private var okWord: String {
        ["Dialed", "Solid", "On point", "Nailed", "Locked in"][insightSeed % 5]
    }

    // MARK: Status phrases (why the rating is what it is)

    private struct StatusPhrase: Identifiable {
        let id = UUID(); let text: String; let color: Color
    }

    private var statusPhrases: [StatusPhrase] {
        let t = totals
        var out: [StatusPhrase] = []

        // Calories
        if t.calories < goalCalFloor {
            out.append(.init(text: "Low on Calories",
                             color: t.calories < goalCalFloor - 300 ? Theme.readinessRed : Theme.readinessYellow))
        } else if t.calories > goalCalTarget + 200 {
            out.append(.init(text: "High on Calories", color: Theme.readinessRed))
        } else {
            out.append(.init(text: "\(okWord) on Calories", color: Theme.readinessGreen))
        }

        // Protein
        if Double(t.protein) < Double(goalProtein) * 0.85 {
            out.append(.init(text: "Low on Protein",
                             color: Double(t.protein) < Double(goalProtein) * 0.6 ? Theme.readinessRed : Theme.readinessYellow))
        } else {
            out.append(.init(text: "\(okWord) on Protein", color: Theme.readinessGreen))
        }

        // Fiber
        if t.fiber < Double(goalFiber) * 0.6 {
            out.append(.init(text: "Low on Fiber", color: Theme.readinessYellow))
        } else {
            out.append(.init(text: "\(okWord) on Fiber", color: Theme.readinessGreen))
        }
        return out
    }

    @ViewBuilder
    private var insightView: some View {
        if dayLogs.isEmpty {
            emptyCard(icon: "sparkles", text: "Log meals to unlock your insight")
        } else {
            VStack(spacing: 12) {
                insightScoreCard
                insightGuidancePill
            }
        }
    }

    // Rich, rotating guidance shown as a clean text pill below the rating.
    private var insightGuidancePill: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "sparkles")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color(hex: "8FC0FF"))
                .padding(.top, 2)
            Text(insightGuidance)
                .font(Theme.Font.rounded(16, weight: .regular))
                .foregroundStyle(.white.opacity(0.92))
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var insightGuidance: AttributedString {
        let md = guidanceMarkdown()
        return (try? AttributedString(markdown: md)) ?? AttributedString(md)
    }

    /// Natural, day-varying guidance. Bolds macros + numbers. No colons or dashes.
    private func guidanceMarkdown() -> String {
        let t = totals
        let proGap   = goalProtein - Int(t.protein.rounded())
        let calGap   = goalCalTarget - t.calories
        let fiberGap = goalFiber - Int(t.fiber.rounded())
        let pick = { (xs: [String]) -> String in xs[self.insightSeed % max(xs.count, 1)] }

        var opener = ""
        if let last = sortedLogs.last {
            let meal = last.mealTypeLabel.lowercased()
            let c = last.carbs_g ?? 0, p = last.protein_g ?? 0, f = last.fat_g ?? 0
            if c >= 20 && c >= p {
                opener = pick(["Good amount of **Carbs** in your \(meal).",
                               "Nice **Carbs** to power your \(meal).",
                               "Your \(meal) brought in solid **Carbs**."])
            } else if p >= 18 {
                opener = pick(["Strong **Protein** in your \(meal).",
                               "Great **Protein** start with your \(meal).",
                               "Your \(meal) leaned into **Protein**, love it."])
            } else if f >= 15 {
                opener = pick(["Healthy **Fats** in your \(meal).",
                               "Your \(meal) carried good **Fats**."])
            } else {
                opener = pick(["Nice to see your \(meal) logged.",
                               "Good habit logging your \(meal)."])
            }
        }

        // Foods the user already logged today take priority in suggestions.
        let proteinFoods = sources(proteinPool)
        let fiberFoods = sources(fiberPool)
        let alreadyHave = loggedFoodNudge()

        var focus = ""
        if proGap >= 20 {
            focus = pick([
                "\(alreadyHave)Now's a great time for more **Protein**. Aim for around **\(proGap)g** from \(proteinFoods).",
                "\(alreadyHave)Your body's ready for **Protein**. Target another **\(proGap)g** with \(proteinFoods).",
                "\(alreadyHave)Build the next plate around **Protein**, roughly **\(proGap)g** from \(proteinFoods)."
            ])
        } else if t.calories < goalCalFloor - 150 {
            focus = pick([
                "You're running light. A balanced plate with **Protein**, a smart carb, and veg moves you toward **\(goalCalTarget) kcal**.",
                "Time to refuel. Bring in roughly **\(max(0, calGap)) kcal** more across whole foods before the day winds down.",
                "Add a proper meal next with **Protein** from \(proteinFoods), a starchy **Carb**, and color from produce to close the **\(max(0, calGap)) kcal** gap."
            ])
        } else if fiberGap >= 8 {
            focus = pick([
                "Lean into **Fiber** next, around **\(fiberGap)g** more from \(fiberFoods).",
                "Your meals are coming together. Add **\(fiberGap)g** of **Fiber** with \(fiberFoods).",
                "Round it out with **Fiber**, about **\(fiberGap)g** from \(fiberFoods)."
            ])
        } else if t.sugar > 50 {
            focus = pick([
                "Sugar's climbed today. Keep the next choices whole and let **fruit** handle any sweet cravings.",
                "Ease off added **Sugar** from here. Lean on protein and produce to stay steady."
            ])
        } else if t.calories > goalCalTarget + 200 {
            focus = pick([
                "You're well fuelled. Make anything else light, **Protein** and vegetables, and plenty of water.",
                "Plenty in the tank today. Keep further bites small and mostly **Protein**."
            ])
        } else {
            focus = pick([
                "You're dialed in. **Protein**, **Carbs**, and **Calories** are right where they should be. Keep the momentum with whole foods.",
                "Beautifully balanced so far. Stay the course with whole foods and steady hydration.",
                "Everything's tracking well. Keep meals anchored with **Protein** and colorful, and you'll finish strong."
            ])
        }

        return opener.isEmpty ? focus : "\(opener) \(focus)"
    }

    // Broad, varied vocab (omnivore + veg + vegan) so advice never feels canned.
    private let proteinPool = [
        "chicken", "eggs", "Greek yogurt", "tofu", "tempeh", "lentils", "paneer",
        "cottage cheese", "fish", "edamame", "chickpeas", "a whey scoop", "seitan",
        "turkey", "shrimp", "black beans", "kidney beans", "peanut butter", "dal", "soy milk"
    ]
    private let fiberPool = [
        "beans", "oats", "berries", "apples", "lentils", "broccoli", "spinach",
        "chia seeds", "whole grain bread", "quinoa", "avocado", "carrots", "pears",
        "almonds", "chickpeas", "brown rice", "sweet potato", "flax seeds"
    ]

    /// Picks 3 varied items from a pool, rotating by day so it never repeats.
    private func sources(_ pool: [String]) -> String {
        guard !pool.isEmpty else { return "" }
        var picks: [String] = []
        var seen = Set<Int>()
        var i = insightSeed
        while picks.count < 3 && seen.count < pool.count {
            let idx = i % pool.count
            if seen.insert(idx).inserted { picks.append(pool[idx]) }
            i += 1
        }
        switch picks.count {
        case 1:  return picks[0]
        case 2:  return "\(picks[0]) or \(picks[1])"
        default: return "\(picks[0]), \(picks[1]), or \(picks[2])"
        }
    }

    /// If the user already logged a usable protein source, lead with it.
    private func loggedFoodNudge() -> String {
        let proteinFoods = ["milk", "eggs", "chicken", "paneer", "yogurt", "tofu", "fish",
                            "cheese", "whey", "dal", "lentils", "beans", "peanut butter", "tempeh"]
        let text = dayLogs.map { $0.description.lowercased() }.joined(separator: " ")
        guard let found = proteinFoods.first(where: { text.contains($0) }) else { return "" }
        return "You've already got **\(found)** in today. "
    }

    private var insightScoreCard: some View {
        let score = blueprintScore
        return HStack(alignment: .center, spacing: 16) {
            ZStack {
                Circle().stroke(.white.opacity(0.12), lineWidth: 6).frame(width: 62, height: 62)
                Circle()
                    .trim(from: 0, to: CGFloat(score.value) / 100)
                    .stroke(LinearGradient(colors: [score.color, score.color.opacity(0.7)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                            style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 62, height: 62)
                Text("\(score.value)")
                    .font(Theme.Font.rounded(20, weight: .bold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 7) {
                Text(score.label)
                    .font(Theme.Font.rounded(11, weight: .bold))
                    .foregroundStyle(score.color)
                    .padding(.horizontal, 9).padding(.vertical, 3)
                    .background(score.color.opacity(0.16), in: Capsule())

                VStack(alignment: .leading, spacing: 4) {
                    ForEach(statusPhrases) { p in
                        HStack(spacing: 7) {
                            Circle().fill(p.color).frame(width: 6, height: 6)
                            Text(p.text)
                                .font(Theme.Font.rounded(14, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func emptyCard(icon: String, text: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.white.opacity(0.6))
            Text(text)
                .font(Theme.Font.callout)
                .foregroundStyle(.white.opacity(0.6))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    // MARK: - Snapshot helpers

    private var snapshotDateLabel: String {
        let f = DateFormatter.cached("EEE, d MMM yyyy")
        return f.string(from: selectedDate)
    }

    private var snapshotPhrases: [(String, Color)] {
        dayLogs.isEmpty ? [] : statusPhrases.map { ($0.text, $0.color) }
    }

    // MARK: - Data

    private func initialLoad() async {
        if service.goals == nil {
            await service.loadToday(userId: userId)
        }
        await loadDay()
    }

    private func loadDay() async {
        isLoadingDay = true
        dayLogs = await service.fetchLogs(for: selectedDate, userId: userId)
        isLoadingDay = false
    }

    // MARK: - Date helpers

    private func dayNum(_ d: Date) -> String { String(cal.component(.day, from: d)) }

    private func weekdayShort(_ d: Date) -> String {
        DateFormatter.cached("EEE").string(from: d)
    }
}

// MARK: - Supporting types

private struct MacroCardData: Identifiable {
    let id = UUID()
    let label: String
    let value: String
    let color: Color
    let fraction: Double
    var dot: Color = .clear        // status dot: green / yellow / red
    var info: MacroInfo? = nil     // popup content
}

private struct MacroInfo: Identifiable {
    let id = UUID()
    let title: String
    let message: String            // markdown (bold numbers + macro words)
    let dot: Color
}

private struct MealGroup: Identifiable {
    let id: String          // meal_type
    let label: String
    let date: Date?
    let logs: [FoodLog]
    var calories: Int { logs.compactMap(\.calories).reduce(0, +) }
    var protein: Double { logs.compactMap(\.protein_g).reduce(0, +) }
    var carbs: Double { logs.compactMap(\.carbs_g).reduce(0, +) }
    var fat: Double { logs.compactMap(\.fat_g).reduce(0, +) }
}

private struct MacroTotals {
    let calories: Int
    let protein: Double
    let carbs: Double
    let fat: Double
    let fiber: Double
    let sugar: Double
    let sodium: Double
    let saturatedFat: Double

    init(_ logs: [FoodLog]) {
        calories     = logs.compactMap(\.calories).reduce(0, +)
        protein      = logs.compactMap(\.protein_g).reduce(0, +)
        carbs        = logs.compactMap(\.carbs_g).reduce(0, +)
        fat          = logs.compactMap(\.fat_g).reduce(0, +)
        fiber        = logs.compactMap(\.fiber_g).reduce(0, +)
        sugar        = logs.compactMap(\.sugar_g).reduce(0, +)
        sodium       = logs.compactMap(\.sodium_mg).reduce(0, +)
        saturatedFat = logs.compactMap(\.saturated_fat_g).reduce(0, +)
    }
}
