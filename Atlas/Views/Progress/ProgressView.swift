import SwiftUI
import Charts
import UIKit
import Combine
import Auth

// MARK: - Design tokens

private let statsCream     = Color(hex: "F5F0E8")   // primary text
private let statsWarmGray  = Color(hex: "A39888")   // secondary text
private let statsGreen     = Color(hex: "30D158")   // lifting
private let statsBlue      = Color(hex: "0A84FF")   // running
private let statsRed       = Color(hex: "E0687A")   // stalling trend badge
private let statsDeepRed   = Color(hex: "C94A3F")   // recovery accent
private let statsAmberWarn = Color(hex: "FFD60A")   // moderate readiness
private let statsHRVPurple = Color(hex: "BF5AF2")   // HRV line
private let statsRHRPink   = Color(hex: "FF375F")   // RHR line
private let statsSleepCyan = Color(hex: "64D2FF")   // sleep bars

// MARK: - Shared Enums

private enum AnalyzeScope: String, CaseIterable {
    case week  = "This Week"
    case month = "This Month"
    case all   = "Overall"
}

private enum AnalyzeCategory {
    case lifting, running, nutrition, recovery

    var title: String {
        switch self {
        case .lifting:   return "Lifting"
        case .running:   return "Running"
        case .nutrition: return "Nutrition"
        case .recovery:  return "Recovery"
        }
    }
    var color: Color {
        switch self {
        case .lifting:   return statsGreen
        case .running:   return statsBlue
        case .nutrition: return Color.white
        case .recovery:  return statsDeepRed
        }
    }
    var focuses: [String] {
        switch self {
        case .lifting:
            return ["What's stalling and why?",
                    "Volume analysis by muscle group",
                    "PR projections for my top lifts",
                    "Programming suggestions"]
        case .running:
            return ["Pace improvement analysis",
                    "Mileage progression",
                    "Am I running too hard on easy days?",
                    "Race readiness estimate"]
        case .nutrition:
            return ["Am I hitting my protein targets?",
                    "Meal timing vs workout timing",
                    "Calorie consistency analysis",
                    "What should I eat more/less of?"]
        case .recovery:
            return ["Am I overtraining?",
                    "Sleep quality impact on performance",
                    "HRV trends and what they mean",
                    "Recovery vs training load balance"]
        }
    }
}

// MARK: - StatsView

struct StatsView: View {

    @Environment(AuthViewModel.self) private var auth
    @Environment(UserPreferences.self) private var prefs
    let vm: ProgressViewModel

    @State private var visibleMonth: Date = {
        let c = Calendar.current
        return c.date(from: c.dateComponents([.year, .month], from: Date())) ?? Date()
    }()

    @State private var showShareSheet       = false
    @State private var shareImage: UIImage?
    @State private var showStreakDetail     = false
    @State private var showLiftingDetail    = false
    @State private var showRunningDetail    = false
    @State private var showRecoveryDetail   = false
    @State private var showNutritionDetail  = false
    @State private var selectedWorkoutDetail: WorkoutFeedItem? = nil
    @State private var workoutDetailDetent: PresentationDetent = .large
    @State private var selectedCalendarDay: Date? = nil
    @State private var todayMetrics: HealthMetrics? = nil
    @State private var monthlyFoodLogs: [Date: [FoodLog]] = [:]
    @State private var foodLogsAllMonths: [Date: [FoodLog]] = [:]
    @State private var showInsights = false
    @State private var showMonthScroller = false
    @State private var calSlideEdge: Edge = .trailing
    @State private var celebratingMilestone: Milestone?

    private let calendar = Calendar.current

    private var userId: UUID? {
        guard case .authenticated(let user) = auth.authState else { return nil }
        return user.id
    }
    private var monthLabel: String {
        let f = DateFormatter.cached("LLLL yyyy")
        return f.string(from: visibleMonth)
    }
    private var canGoForward: Bool {
        let now = calendar.date(from: calendar.dateComponents([.year, .month], from: Date())) ?? Date()
        return visibleMonth < now
    }

    /// Seeds the workout-count baseline once, then celebrates a new week-streak
    /// milestone if the current streak just crossed a threshold.
    private func checkStreakMilestone() {
        MilestoneTracker.shared.seedWorkoutBaseline(totalWorkouts: vm.workouts.count)
        if let unlocked = MilestoneTracker.shared.updateStreak(weeks: vm.consecutiveWorkoutWeekStreak()) {
            celebratingMilestone = unlocked
        }
    }

    // MARK: - New calendar-centric surface

    private var monthKey: String {
        "\(calendar.component(.year, from: visibleMonth))-\(calendar.component(.month, from: visibleMonth))"
    }

    /// The day whose activities + date label are shown. Falls back to today
    /// (or the first of the browsed month) when nothing is tapped.
    private var activeDay: Date {
        if let s = selectedCalendarDay { return s }
        if calendar.isDate(visibleMonth, equalTo: Date(), toGranularity: .month) {
            return calendar.startOfDay(for: Date())
        }
        return visibleMonth
    }

    private var greenBackdrop: some View {
        ZStack {
            Color.black
            LinearGradient(
                colors: [Color(hex: "1F8A4C"), Color(hex: "0E4527").opacity(0.6),
                         Color(hex: "06180F").opacity(0.4), Color.black],
                startPoint: .top, endPoint: .bottom
            )
            RadialGradient(
                colors: [statsGreen.opacity(0.4), .clear],
                center: .init(x: 0.5, y: 0.0), startRadius: 6, endRadius: 360
            )
        }
        .ignoresSafeArea()
    }

    private var statsTopBar: some View {
        HStack {
            Button { showInsights = true } label: {
                Image(systemName: "chart.bar.xaxis")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(statsCream)
                    .frame(width: 40, height: 40)
                    .contentShape(Circle())
                    .glassEffect(.regular.interactive(), in: Circle())
            }
            .buttonStyle(.plain)

            Spacer()
            Text("Calendar")
                .font(Theme.Font.rounded(18, weight: .semibold))
                .foregroundStyle(statsCream)
            Spacer()

            Button { showMonthScroller = true } label: {
                Image(systemName: "calendar")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(statsCream)
                    .frame(width: 40, height: 40)
                    .contentShape(Circle())
                    .glassEffect(.regular.interactive(), in: Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 18)
        .padding(.top, 6)
    }

    private var dateLabel: some View {
        Text(longDate(activeDay))
            .font(.system(size: 27, weight: .bold, design: .serif))
            .foregroundStyle(statsCream)
            .id(longDate(activeDay))
            .transition(.opacity)
            .animation(.easeInOut(duration: 0.2), value: longDate(activeDay))
    }

    private var greenCalendarCard: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            ActivityGrid(
                month: visibleMonth,
                workoutsByDay: vm.workoutsByDay(inMonth: visibleMonth),
                selectedDay: $selectedCalendarDay,
                calendar: calendar
            )
            .id(monthKey)
            .transition(.opacity)
            .animation(.easeInOut(duration: 0.22), value: monthKey)
            Spacer(minLength: 0)
        }
        .padding(18)
        .frame(maxWidth: .infinity)
        .aspectRatio(1, contentMode: .fit)     // perfect square card
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .highPriorityGesture(
            DragGesture(minimumDistance: 28)
                .onEnded { v in
                    guard abs(v.translation.width) > abs(v.translation.height) else { return }
                    if v.translation.width < -30 { stepMonth(1) }
                    else if v.translation.width > 30 { stepMonth(-1) }
                }
        )
    }

    private func stepMonth(_ delta: Int) {
        if delta > 0 && !canGoForward { return }
        calSlideEdge = delta > 0 ? .trailing : .leading
        withAnimation(.snappy) {
            visibleMonth = calendar.date(byAdding: .month, value: delta, to: visibleMonth) ?? visibleMonth
            selectedCalendarDay = nil
        }
    }

    private var activitiesSection: some View {
        let workouts = vm.workoutsByDay(inMonth: visibleMonth)[calendar.startOfDay(for: activeDay)] ?? []
        let summary = dayActivityNarrative(workouts)
        return Group {
            HStack(alignment: .top, spacing: 12) {
                Group {
                    if summary.markdown.isEmpty {
                        Text("Nothing logged on this day. A short walk still counts.")
                            .foregroundStyle(statsWarmGray)
                    } else {
                        Text(attributed(summary.markdown))
                            .foregroundStyle(statsCream)
                    }
                }
                .font(.system(size: 15.5, weight: .regular, design: .serif))
                .lineSpacing(3)
                .lineLimit(3)
                .minimumScaleFactor(0.8)
                .contentTransition(.opacity)

                Spacer(minLength: 0)

                if summary.minutes > 0 {
                    Text("\(summary.minutes) min")
                        .font(.system(size: 14, weight: .bold, design: .serif))
                        .foregroundStyle(statsGreen)
                        .contentTransition(.numericText())
                        .padding(.horizontal, 11).padding(.vertical, 6)
                        .background(statsGreen.opacity(0.16), in: Capsule())
                        .overlay(Capsule().stroke(statsGreen.opacity(0.4), lineWidth: 1))
                }
            }
            // Fixed-size pill — only the text animates, never the card.
            .frame(height: 64, alignment: .top)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .animation(.easeInOut(duration: 0.3), value: activeDay)
        }
    }

    // MARK: - Session pills (one per workout that day, tap to open its history)

    private var daySessions: [ProgressWorkout] {
        (vm.workoutsByDay(inMonth: visibleMonth)[calendar.startOfDay(for: activeDay)] ?? [])
            .sorted { $0.startedAt < $1.startedAt }   // leftmost = earliest
    }

    @ViewBuilder
    private var sessionPillsSection: some View {
        if !daySessions.isEmpty {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(daySessions) { workout in
                    let meta = shortcutMeta(workout.workoutType)
                    Button {
                        openWorkout(workout)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: meta.1)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(meta.2)
                            Text(meta.0)
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                                .foregroundStyle(statsCream)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity)
                        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func openWorkout(_ workout: ProgressWorkout) {
        selectedWorkoutDetail = WorkoutFeedItem(
            id: workout.id,
            workoutType: workout.workoutType,
            workoutSubtype: workout.workoutSubtype,
            title: workout.displayTitle,
            startedAt: workout.startedAt,
            endedAt: workout.endedAt,
            durationSeconds: workout.durationSeconds,
            caloriesBurned: nil,
            source: vm.sourceForWorkout(workout.id),
            runStats: vm.runStats(for: workout.id),
            liftStats: vm.liftStats(for: workout.id),
            notes: nil,
            appleHealthId: workout.appleHealthId
        )
        Haptics.selection()
    }

    private func shortcutMeta(_ type: String) -> (String, String, Color) {
        switch type {
        case "run":     return ("Run", "figure.run", statsBlue)
        case "lift":    return ("Weights", "dumbbell.fill", statsGreen)
        case "climb":   return ("Climbing", "figure.climbing", Color(hex: "C8A97E"))
        case "swim":    return ("Swim", "figure.pool.swim", statsSleepCyan)
        case "cycle":   return ("Cycling", "figure.outdoor.cycle", statsAmberWarn)
        case "stretch": return ("Stretching", "figure.flexibility", statsHRVPurple)
        case "walk":    return ("Walk", "figure.walk", statsWarmGray)
        default:        return ("Workout", "figure.mixed.cardio", statsWarmGray)
        }
    }

    // Insights screen (opened from the top-left button): the lifetime pill +
    // the existing Lifting / Running / Nutrition / Recovery category grid.
    @ViewBuilder
    private var insightsScreen: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
                lifetimeSnapshotRow
                categoryGrid
                Spacer().frame(height: 100)
            }
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.top, Theme.Spacing.md)
        }
        .background(greenBackdrop)
        .navigationTitle("Insights")
        .navigationBarTitleDisplayMode(.large)
    }

    // MARK: - Activity summary helpers

    private func longDate(_ d: Date) -> String {
        let f = DateFormatter.cached("MMMM d, yyyy")
        return f.string(from: d)
    }

    private func attributed(_ md: String) -> AttributedString {
        (try? AttributedString(markdown: md)) ?? AttributedString(md)
    }

    private func workoutMinutes(_ w: ProgressWorkout) -> Int {
        if let d = w.durationSeconds, d > 0 { return max(1, d / 60) }
        if let e = w.endedAt { return max(0, Int(e.timeIntervalSince(w.startedAt) / 60)) }
        return 0
    }

    private func naturalJoin(_ parts: [String]) -> String {
        switch parts.count {
        case 0:  return ""
        case 1:  return parts[0]
        case 2:  return "\(parts[0]) and \(parts[1])"
        default: return parts.dropLast().joined(separator: ", ") + ", and " + parts.last!
        }
    }

    private func durString(_ minutes: Int) -> String {
        if minutes >= 60 {
            let h = minutes / 60, m = minutes % 60
            return m == 0 ? "\(h)h" : "\(h)h \(m)m"
        }
        return "\(max(1, minutes))m"
    }

    private func narrativeLabel(_ type: String) -> String {
        switch type {
        case "lift":    return "strength training"
        case "run":     return "running"
        case "swim":    return "swimming"
        case "cycle":   return "cycling"
        case "climb":   return "climbing"
        case "stretch": return "stretching"
        case "walk":    return "walking"
        default:        return "training"
        }
    }

    /// Dynamic, data-driven summary. Shows real workout metrics (km, sets,
    /// exercises) instead of duration — duration is already visible in the pill.
    private func dayActivityNarrative(_ workouts: [ProgressWorkout]) -> (markdown: String, minutes: Int) {
        guard !workouts.isEmpty else { return ("", 0) }

        var countByType: [String: Int] = [:]
        var total = 0
        for w in workouts {
            let m = workoutMinutes(w)
            countByType[w.workoutType, default: 0] += 1
            total += m
        }
        let order = ["run", "lift", "climb", "swim", "cycle", "stretch", "walk"]
        let keys = countByType.keys.sorted {
            (order.firstIndex(of: $0) ?? 99) < (order.firstIndex(of: $1) ?? 99)
        }
        let seed = (calendar.ordinality(of: .day, in: .year, for: activeDay) ?? 1)
        let pick = { (xs: [String]) -> String in xs[seed % max(xs.count, 1)] }

        // Helpers: pull real metrics from vm
        func runKm(_ type: String) -> Double {
            workouts.filter { $0.workoutType == type }
                .compactMap { vm.runStats(for: $0.id)?.distanceKm }
                .reduce(0, +)
        }
        func runPace(_ type: String) -> Int? {
            workouts.filter { $0.workoutType == type }
                .compactMap { vm.runStats(for: $0.id)?.avgPaceSecPerKm }
                .first
        }
        func totalSets(_ type: String) -> Int {
            workouts.filter { $0.workoutType == type }
                .compactMap { vm.liftStats(for: $0.id)?.totalSets }
                .reduce(0, +)
        }
        // Single-activity day
        if keys.count == 1, let type = keys.first {
            switch type {

            case "run":
                let km = runKm("run")
                let pace = runPace("run")
                let prefs = UserPreferences.shared
                if km > 0.1, let p = pace {
                    let distStr = prefs.displayDistance(km)
                    let paceStr = prefs.displayPace(p)
                    return (pick([
                        "You ran **\(distStr)** today at **\(paceStr)**.",
                        "**\(distStr)** out there, averaging **\(paceStr)**.",
                        "Covered **\(distStr)** at **\(paceStr)** today."
                    ]), total)
                } else if km > 0.1 {
                    let distStr = prefs.displayDistance(km)
                    return (pick([
                        "You ran **\(distStr)** today.",
                        "**\(distStr)** in the legs today.",
                        "Covered **\(distStr)** out there today."
                    ]), total)
                }
                return (pick([
                    "Run session logged for today.",
                    "You got out for a **run** today.",
                    "Steady **run** done today."
                ]), total)

            case "lift":
                // Aggregate across all lift workouts this day
                var liftSets = 0, liftEx = 0
                var liftVolLb = 0.0, liftHeavyLb = 0.0
                var liftPRs: [String] = []
                for w in workouts.filter({ $0.workoutType == "lift" }) {
                    let s = vm.liftNarrativeStats(for: w.id)
                    liftSets += s.totalSets
                    liftEx   += s.exerciseCount
                    liftVolLb  += s.totalVolumeLb
                    liftHeavyLb = max(liftHeavyLb, s.heaviestLiftLb)
                    liftPRs    += s.prExercises
                }
                let liftPrefs = UserPreferences.shared
                // Build a pool of every available narrative dimension
                var liftPool: [String] = []
                if liftSets > 0 && liftEx > 0 {
                    liftPool += [
                        "**\(liftSets)** sets across **\(liftEx)** exercises today.",
                        "You hit **\(liftEx)** exercises for **\(liftSets)** sets.",
                        "**\(liftEx)** movements, **\(liftSets)** sets done."
                    ]
                } else if liftSets > 0 {
                    liftPool.append("**\(liftSets)** hard sets done today.")
                }
                if liftVolLb > 0 {
                    let v = liftPrefs.displayWeight(liftVolLb)
                    liftPool += [
                        "You moved **\(v)** total today.",
                        "**\(v)** of iron lifted across all sets.",
                        "Total weight moved — **\(v)**."
                    ]
                }
                if !liftPRs.isEmpty {
                    for ex in liftPRs.prefix(2) {
                        liftPool += [
                            "You hit a **\(ex) PR** today. Huge.",
                            "New **\(ex) personal record** today.",
                            "**PR on \(ex)** today. Keep going."
                        ]
                    }
                } else if liftHeavyLb > 0 {
                    let h = liftPrefs.displayWeight(liftHeavyLb)
                    liftPool += [
                        "Heaviest set today — **\(h)**.",
                        "You pushed **\(h)** at your peak today."
                    ]
                }
                if liftPool.isEmpty {
                    return (pick(["Solid **strength** session today.", "You moved weight today.",
                                  "**Strength training** done."]), total)
                }
                return (pick(liftPool), total)

            case "climb":
                let sets = totalSets("climb")
                if sets > 0 {
                    return (pick([
                        "**\(sets)** problems on the wall today.",
                        "You sent **\(sets)** boulder sets today.",
                        "**\(sets)** climb sets logged on the wall."
                    ]), total)
                }
                return (pick([
                    "Good session on the wall today.",
                    "You got on the wall today.",
                    "Wall session done for the day."
                ]), total)

            case "swim":
                let km = runKm("swim")
                if km > 0.05 {
                    let mStr = String(format: "%.0f", km * 1000)
                    return (pick([
                        "You swam **\(mStr)m** today.",
                        "**\(mStr)m** in the pool today."
                    ]), total)
                }
                return (pick([
                    "Pool session done today.",
                    "You put in laps today."
                ]), total)

            case "cycle":
                let km = runKm("cycle")
                if km > 0.5 {
                    let distStr = UserPreferences.shared.displayDistance(km)
                    return (pick([
                        "You rode **\(distStr)** today.",
                        "**\(distStr)** on the bike today."
                    ]), total)
                }
                return (pick([
                    "Cycling session done today.",
                    "You got the wheels turning today."
                ]), total)

            case "stretch":
                let sets = totalSets("stretch")
                if sets > 0 {
                    return (pick([
                        "You worked through **\(sets)** movements today.",
                        "**\(sets)** mobility movements done."
                    ]), total)
                }
                return (pick([
                    "Mobility work done for today.",
                    "Good stretching session today."
                ]), total)

            default:
                let sets = totalSets(type)
                if sets > 0 {
                    return (pick([
                        "**\(sets)** sets of **\(narrativeLabel(type))** done.",
                        "You logged **\(sets)** **\(narrativeLabel(type))** sets today."
                    ]), total)
                }
                return (pick([
                    "Good **\(narrativeLabel(type))** session today.",
                    "You put in **\(narrativeLabel(type))** work today."
                ]), total)
            }
        }

        // Multi-activity day — build a rich list using real data per type
        var richParts: [String] = []
        for key in keys {
            switch key {
            case "run":
                let km = runKm("run")
                richParts.append(km > 0.1
                    ? "**\(UserPreferences.shared.displayDistance(km))** of running"
                    : "a **run**")
            case "lift":
                var mVolLb = 0.0; var mSets = 0
                for w in workouts.filter({ $0.workoutType == "lift" }) {
                    let s = vm.liftNarrativeStats(for: w.id)
                    mVolLb += s.totalVolumeLb; mSets += s.totalSets
                }
                if mVolLb > 0 {
                    richParts.append("**\(UserPreferences.shared.displayWeight(mVolLb))** of lifting")
                } else if mSets > 0 {
                    richParts.append("**\(mSets)** lift sets")
                } else {
                    richParts.append("**strength training**")
                }
            case "climb":
                let s = totalSets("climb")
                richParts.append(s > 0 ? "**\(s)** boulder sets" : "**climbing**")
            default:
                richParts.append("**\(narrativeLabel(key))**")
            }
        }
        let list = naturalJoin(richParts)
        return (pick([
            "You covered \(list) today.",
            "Big day with \(list) done.",
            "Solid mix today — \(list).",
            "Full effort with \(list) today."
        ]), total)
    }

    var body: some View {
        ZStack(alignment: .top) {
            greenBackdrop

            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
                    Spacer().frame(height: 52)
                    dateLabel
                    greenCalendarCard
                    activitiesSection
                    sessionPillsSection
                    Spacer().frame(height: 100)
                }
                .padding(.horizontal, Theme.Spacing.md)
            }
            .scrollIndicators(.hidden)

            statsTopBar
        }
        .toolbar(.hidden, for: .navigationBar)
        .milestoneCelebration($celebratingMilestone)
        .task(id: userId) {
            guard let uid = userId else { return }
            await vm.loadIfNeeded(userId: uid)
            await vm.loadHKRunStats()
            checkStreakMilestone()
            todayMetrics = await HealthKitService.shared.fetchTodayMetrics()
            let foodData = await NutritionService.shared.fetchLogsForMonth(visibleMonth, userId: uid)
            monthlyFoodLogs = foodData
            foodLogsAllMonths.merge(foodData) { _, new in new }
            // Also load prev month for streak accuracy
            if let prevMonth = Calendar.current.date(byAdding: .month, value: -1, to: visibleMonth) {
                let prev = await NutritionService.shared.fetchLogsForMonth(prevMonth, userId: uid)
                foodLogsAllMonths.merge(prev) { _, new in new }
            }
        }
        .onChange(of: visibleMonth) { _, newMonth in
            guard let uid = userId else { return }
            Task {
                await vm.loadMonthIfNeeded(newMonth, userId: uid)
                let foodData = await NutritionService.shared.fetchLogsForMonth(newMonth, userId: uid)
                monthlyFoodLogs = foodData
                foodLogsAllMonths.merge(foodData) { _, new in new }
            }
        }
        .refreshable {
            guard let uid = userId else { return }
            await vm.load(userId: uid); await vm.loadHKRunStats()
            todayMetrics = await HealthKitService.shared.fetchTodayMetrics()
        }
        .onReceive(NotificationCenter.default.publisher(for: .atlasWorkoutsDidSync)) { note in
            guard let uid = userId else { return }
            if let syncedId = note.object as? UUID, syncedId != uid { return }
            Task { await vm.load(userId: uid) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .runGoalsDidUpdate)) { note in
            guard let uid = userId else { return }
            if let changedId = note.object as? UUID, changedId != uid { return }
            Task { await vm.refreshRunGoals(userId: uid) }
        }
        .navigationDestination(isPresented: $showStreakDetail) {
            StreakDetailScreen(vm: vm)
        }
        .navigationDestination(isPresented: $showLiftingDetail) {
            LiftingDetailScreen(vm: vm, userId: userId)
        }
        .navigationDestination(isPresented: $showRunningDetail) {
            RunningDetailScreen(vm: vm, userId: userId)
        }
        .navigationDestination(isPresented: $showRecoveryDetail) {
            RecoveryDetailScreen(vm: vm)
        }
        .navigationDestination(isPresented: $showNutritionDetail) {
            NutritionDetailScreen(userId: userId, vm: vm)
        }
        .navigationDestination(isPresented: $showInsights) {
            insightsScreen
        }
        .fullScreenCover(isPresented: $showMonthScroller) {
            ActivityMonthScroller(
                vm: vm,
                calendar: calendar,
                initialMonth: visibleMonth,
                userId: userId,
                selectedDay: $selectedCalendarDay,
                visibleMonth: $visibleMonth
            )
            .presentationBackground(Color.black)
        }
        .sheet(isPresented: $showShareSheet) {
            if let img = shareImage {
                ActivityShareSheet(items: [img]).presentationBackground(Theme.background)
            }
        }
        .sheet(item: $selectedWorkoutDetail) { item in
            if let uid = userId {
                NavigationStack {
                    WorkoutDetailView(item: item, userId: uid) {
                        Task { await vm.load(userId: uid); await vm.loadHKRunStats() }
                    }
                }
                .presentationBackground(Theme.background)
                .presentationDetents([.fraction(0.72), .large], selection: $workoutDetailDetent)
                .presentationDragIndicator(.visible)
                .presentationContentInteraction(.resizes)
            }
        }
    }

    // MARK: - Lifetime Snapshot Row

    @ViewBuilder
    private var lifetimeSnapshotRow: some View {
        let snap = vm.lifetimeSnapshot()
        if snap.totalWorkouts > 0 {
            let distMi = snap.totalDistanceKm * 0.621371
            let hrs = snap.totalActiveMinutes / 60

            HStack(spacing: 0) {
                snapshotCell(value: "\(snap.totalWorkouts)", label: "workouts")
                Rectangle().fill(Color.white.opacity(0.07)).frame(width: 0.5, height: 32)
                snapshotCell(value: distMi > 0 ? String(format: "%.0f mi", distMi) : "--", label: "running")
                Rectangle().fill(Color.white.opacity(0.07)).frame(width: 0.5, height: 32)
                snapshotCell(value: hrs > 0 ? "\(hrs)h" : "--", label: "active")
                if snap.exercisesTracked > 0 {
                    Rectangle().fill(Color.white.opacity(0.07)).frame(width: 0.5, height: 32)
                    snapshotCell(value: "\(snap.exercisesTracked)", label: "exercises")
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Theme.Spacing.sm)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                    .fill(Color.white.opacity(0.04))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                            .stroke(Color.white.opacity(0.08), lineWidth: 0.5)
                    )
            )
        }
    }

    private func snapshotCell(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(Theme.Font.rounded(17, weight: .bold))
                .foregroundStyle(statsCream)
            Text(label)
                .font(Theme.Font.micro)
                .foregroundStyle(statsWarmGray)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Theme.Spacing.xs)
    }

    // MARK: - Calendar Card

    @ViewBuilder
    private var calendarCard: some View {
        let workoutsByDay = vm.workoutsByDay(inMonth: visibleMonth)
        let summary       = vm.monthSummary(for: visibleMonth)
        let activityStreak = vm.consecutiveWorkoutWeekStreak()
        let foodStreak     = consecutiveFoodDayStreak()

        VStack(spacing: 0) {
            // Header row
            HStack(spacing: 8) {
                Button {
                    withAnimation(.bouncy) {
                        visibleMonth = calendar.date(byAdding: .month, value: -1, to: visibleMonth) ?? visibleMonth
                        selectedCalendarDay = nil
                    }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(statsWarmGray)
                        .frame(width: 28, height: 28)
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay(Circle().stroke(.white.opacity(0.1), lineWidth: 0.5))
                }
                .buttonStyle(.plain)

                Text(monthLabel)
                    .font(Theme.Font.rounded(19, weight: .bold))
                    .foregroundStyle(statsCream)
                    .frame(maxWidth: .infinity)

                Button {
                    guard canGoForward else { return }
                    withAnimation(.bouncy) {
                        visibleMonth = calendar.date(byAdding: .month, value: 1, to: visibleMonth) ?? visibleMonth
                        selectedCalendarDay = nil
                    }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(canGoForward ? statsWarmGray : statsWarmGray.opacity(0.2))
                        .frame(width: 28, height: 28)
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay(Circle().stroke(.white.opacity(canGoForward ? 0.1 : 0.03), lineWidth: 0.5))
                }
                .buttonStyle(.plain)
                .disabled(!canGoForward)

                Button {
                    let renderer = ImageRenderer(
                        content: CalendarSnapshotView(
                            monthLabel: monthLabel,
                            workoutsByDay: workoutsByDay,
                            visibleMonth: visibleMonth
                        )
                    )
                    renderer.scale = 3
                    shareImage = renderer.uiImage
                    showShareSheet = shareImage != nil
                } label: {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(statsWarmGray)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.top, Theme.Spacing.md)
            .padding(.bottom, 6)

            // Streak pills row
            HStack(spacing: 8) {
                Button { showStreakDetail = true } label: {
                    streakPill(count: activityStreak, label: "wk", icon: "bolt.fill",
                               activeColor: statsGreen)
                }
                .buttonStyle(.plain)

                streakPill(count: foodStreak, label: "wk", icon: "fork.knife",
                           activeColor: Color(hex: "FF9F0A"))

                Spacer()
            }
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.bottom, Theme.Spacing.sm)

            // Weekday labels
            HStack(spacing: 0) {
                ForEach(Array(["M","T","W","T","F","S","S"].enumerated()), id: \.offset) { _, d in
                    Text(d)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(statsWarmGray.opacity(0.55))
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.bottom, 6)

            // Grid
            calendarGrid(workoutsByDay: workoutsByDay, foodByDay: monthlyFoodLogs)
                .padding(.horizontal, Theme.Spacing.sm)

            // Day detail panel
            if let day = selectedCalendarDay {
                let dayKey      = calendar.startOfDay(for: day)
                let dayWorkouts = workoutsByDay[dayKey] ?? []
                let dayFood     = monthlyFoodLogs[dayKey] ?? []
                dayDetailPanel(date: day, workouts: dayWorkouts, foodLogs: dayFood)
                    .padding(.horizontal, Theme.Spacing.md)
                    .padding(.top, Theme.Spacing.sm)
                    .transition(.asymmetric(
                        insertion: .move(edge: .top).combined(with: .opacity),
                        removal: .opacity
                    ))
            }

            // Summary line
            HStack(spacing: 4) {
                statDot(summary.lifts, color: statsGreen, label: "lifts")
                Text("·").foregroundStyle(statsWarmGray.opacity(0.4))
                statDot(summary.runs, color: statsBlue, label: "runs")
                if summary.other > 0 {
                    Text("·").foregroundStyle(statsWarmGray.opacity(0.4))
                    Text("\(summary.other) other").font(Theme.Font.micro).foregroundStyle(statsWarmGray)
                }
                let foodDays = monthlyFoodLogs.filter { !$0.value.isEmpty }.count
                if foodDays > 0 {
                    Text("·").foregroundStyle(statsWarmGray.opacity(0.4))
                    statDot(foodDays, color: Color(hex: "FF9F0A"), label: "food days")
                }
                Spacer()
                Text("\(summary.total) total").font(Theme.Font.micro).foregroundStyle(statsWarmGray.opacity(0.6))
            }
            .font(Theme.Font.micro)
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.vertical, Theme.Spacing.sm)
        }
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                .fill(Color.black)
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                        .fill(LinearGradient(colors: [.white.opacity(0.06), .white.opacity(0.03)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                )
        )
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
            .stroke(Color.white.opacity(0.09), lineWidth: 0.5))
    }

    @ViewBuilder
    private func streakPill(count: Int, label: String, icon: String, activeColor: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(count > 0 ? activeColor : statsWarmGray.opacity(0.5))
            Text(count > 0 ? "\(count) \(label)" : "0 \(label)")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(count > 0 ? activeColor : statsWarmGray)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background {
            Capsule()
                .fill(count > 0 ?
                      LinearGradient(colors: [activeColor.opacity(0.18), activeColor.opacity(0.08)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing) :
                      LinearGradient(colors: [Color.white.opacity(0.06), Color.white.opacity(0.04)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            Capsule().stroke(count > 0 ? activeColor.opacity(0.3) : .white.opacity(0.08), lineWidth: 0.5)
        }
    }

    private func statDot(_ count: Int, color: Color, label: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color.opacity(0.8)).frame(width: 6, height: 6)
            Text("\(count) \(label)").font(Theme.Font.micro).foregroundStyle(statsWarmGray)
        }
    }

    // MARK: - Calendar Grid

    @ViewBuilder
    private func calendarGrid(workoutsByDay: [Date: [ProgressWorkout]], foodByDay: [Date: [FoodLog]]) -> some View {
        let cells = monthGridDays()
        let rows  = stride(from: 0, to: cells.count, by: 7).map { Array(cells[$0..<min($0+7, cells.count)]) }
        VStack(spacing: 5) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, rowCells in
                HStack(spacing: 5) {
                    ForEach(rowCells) { cell in
                        switch cell {
                        case .empty:
                            Color.clear.frame(maxWidth: .infinity).frame(height: 44)
                        case .day(let date):
                            calendarDayCell(
                                date: date,
                                workouts: workoutsByDay[calendar.startOfDay(for: date)] ?? [],
                                foodLogs: foodByDay[calendar.startOfDay(for: date)] ?? []
                            )
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func calendarDayCell(date: Date, workouts: [ProgressWorkout], foodLogs: [FoodLog]) -> some View {
        let isToday    = calendar.isDateInToday(date)
        let isFuture   = date > Date()
        let hasLift    = workouts.contains { $0.workoutType == "lift" }
        let hasRun     = workouts.contains { $0.workoutType == "run" }
        let hasSwim    = workouts.contains { $0.workoutType == "swim" }
        let hasOther   = workouts.contains { !["lift","run","swim"].contains($0.workoutType) }
        let hasWorkout = !workouts.isEmpty
        let hasFood    = !foodLogs.isEmpty
        let dayNum     = calendar.component(.day, from: date)
        let isSelected = selectedCalendarDay.map { calendar.isDate($0, inSameDayAs: date) } == true

        // Dominant activity color for the cell gradient
        let dominantColor: Color? = {
            if hasLift && hasRun { return nil }   // mixed → neutral
            if hasLift  { return statsGreen }
            if hasRun   { return statsBlue }
            if hasSwim  { return Color(hex: "5AC8FA") }
            if hasOther { return statsWarmGray }
            return nil
        }()

        Button {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.75)) {
                let dayStart = calendar.startOfDay(for: date)
                if selectedCalendarDay.map({ calendar.isDate($0, inSameDayAs: dayStart) }) == true {
                    selectedCalendarDay = nil
                } else {
                    selectedCalendarDay = dayStart
                }
            }
        } label: {
            ZStack(alignment: .bottom) {
                // Background — gradient tinted by dominant activity
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(cellBackground(dominant: dominantColor, isToday: isToday, hasWorkout: hasWorkout, isFuture: isFuture))

                // Subtle top-edge inner highlight
                if hasWorkout || isToday {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [.white.opacity(0.12), .clear],
                                startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.45)
                            )
                        )
                }

                // Selection / today ring
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(
                        isSelected ? statsCream.opacity(0.9)
                            : isToday ? (dominantColor ?? statsCream).opacity(0.5)
                            : .white.opacity(0),
                        lineWidth: isSelected ? 1.5 : 1
                    )

                // Content
                VStack(spacing: 0) {
                    Spacer(minLength: 0)

                    // Day number
                    Text("\(dayNum)")
                        .font(.system(size: 13, weight: isToday || hasWorkout ? .semibold : .regular))
                        .foregroundStyle(
                            isFuture ? statsWarmGray.opacity(0.2)
                                : hasWorkout ? .white.opacity(0.95)
                                : isToday ? statsCream
                                : statsWarmGray.opacity(0.55)
                        )

                    Spacer(minLength: 4)

                    // Activity indicator pills
                    if hasWorkout {
                        HStack(spacing: 3) {
                            if hasLift  { activityPip(color: statsGreen) }
                            if hasRun   { activityPip(color: statsBlue) }
                            if hasSwim  { activityPip(color: Color(hex: "5AC8FA")) }
                            if hasOther { activityPip(color: statsWarmGray.opacity(0.7)) }
                        }
                    } else {
                        Color.clear.frame(height: 5)
                    }

                    // Food dot
                    if hasFood {
                        Circle()
                            .fill(Color(hex: "FF9F0A"))
                            .frame(width: 4, height: 4)
                            .shadow(color: Color(hex: "FF9F0A").opacity(0.7), radius: 2)
                            .padding(.top, 3)
                    } else {
                        Color.clear.frame(width: 4, height: 4).padding(.top, 3)
                    }

                    Spacer(minLength: 5)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 54)
        }
        .buttonStyle(.plain)
        .scaleEffect(isSelected ? 0.96 : 1.0)
    }

    private func cellBackground(dominant: Color?, isToday: Bool, hasWorkout: Bool, isFuture: Bool) -> LinearGradient {
        if let c = dominant {
            return LinearGradient(
                colors: [c.opacity(0.55), c.opacity(0.28)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
        }
        if hasWorkout {
            // Mixed activities (lift + run)
            return LinearGradient(
                colors: [statsGreen.opacity(0.38), statsBlue.opacity(0.32)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
        }
        if isToday {
            return LinearGradient(
                colors: [Color.white.opacity(0.12), Color.white.opacity(0.06)],
                startPoint: .top, endPoint: .bottom
            )
        }
        return LinearGradient(
            colors: [Color.white.opacity(isFuture ? 0.02 : 0.04),
                     Color.white.opacity(isFuture ? 0.01 : 0.025)],
            startPoint: .top, endPoint: .bottom
        )
    }

    @ViewBuilder
    private func activityPip(color: Color) -> some View {
        RoundedRectangle(cornerRadius: 2, style: .continuous)
            .fill(color)
            .frame(width: 12, height: 4)
            .shadow(color: color.opacity(0.8), radius: 2)
    }

    // MARK: - Day Detail Panel

    @ViewBuilder
    private func dayDetailPanel(date: Date, workouts: [ProgressWorkout], foodLogs: [FoodLog]) -> some View {
        let dateLabel: String = {
            let f = DateFormatter.cached("MMMM d, yyyy")
            return f.string(from: date)
        }()
        let totalCals    = foodLogs.compactMap(\.calories).reduce(0, +)
        let totalProtein = foodLogs.compactMap(\.protein_g).reduce(0, +)
        let totalCarbs   = foodLogs.compactMap(\.carbs_g).reduce(0, +)
        let totalFat     = foodLogs.compactMap(\.fat_g).reduce(0, +)

        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            HStack {
                Text(dateLabel)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(statsCream)
                Spacer()
                Button {
                    withAnimation(.easeInOut(duration: 0.25)) { selectedCalendarDay = nil }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(statsWarmGray)
                        .frame(width: 22, height: 22)
                        .background(Color.white.opacity(0.09), in: Circle())
                }
                .buttonStyle(.plain)
            }

            // Workouts section
            if workouts.isEmpty && foodLogs.isEmpty {
                Text("Rest day · No food logged")
                    .font(Theme.Font.caption)
                    .foregroundStyle(statsWarmGray)
                    .padding(.vertical, 2)
            } else {
                if !workouts.isEmpty {
                    Text("ACTIVITY")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(statsWarmGray.opacity(0.6))
                        .padding(.bottom, 1)

                    ForEach(workouts) { workout in
                        Button {
                            let item = WorkoutFeedItem(
                                id: workout.id,
                                workoutType: workout.workoutType,
                                workoutSubtype: workout.workoutSubtype,
                                title: workout.displayTitle,
                                startedAt: workout.startedAt,
                                endedAt: workout.endedAt,
                                durationSeconds: workout.durationSeconds,
                                caloriesBurned: nil,
                                source: vm.sourceForWorkout(workout.id),
                                runStats: vm.runStats(for: workout.id),
                                liftStats: vm.liftStats(for: workout.id),
                                notes: nil,
                                appleHealthId: workout.appleHealthId
                            )
                            selectedWorkoutDetail = item
                        } label: {
                            dayWorkoutRow(workout: workout)
                        }
                        .buttonStyle(.plain)
                    }
                } else {
                    Text("Rest day")
                        .font(Theme.Font.caption)
                        .foregroundStyle(statsWarmGray.opacity(0.5))
                }

                // Food section
                if !foodLogs.isEmpty {
                    Divider().background(Color.white.opacity(0.08)).padding(.vertical, 2)

                    Text("NUTRITION")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(statsWarmGray.opacity(0.6))
                        .padding(.bottom, 1)

                    // Daily macro summary row
                    HStack(spacing: 0) {
                        dayMacroCell(label: "kcal", value: "\(totalCals)", color: Color(hex: "FF9F0A"))
                        dayMacroCell(label: "protein", value: "\(Int(totalProtein))g", color: statsGreen)
                        dayMacroCell(label: "carbs",   value: "\(Int(totalCarbs))g",   color: statsBlue)
                        dayMacroCell(label: "fat",     value: "\(Int(totalFat))g",      color: Color(hex: "FF6B6B"))
                    }
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous))

                    // Individual meal rows
                    ForEach(foodLogs) { log in
                        dayFoodRow(log: log)
                    }
                } else {
                    Divider().background(Color.white.opacity(0.08)).padding(.vertical, 2)
                    Text("No food logged")
                        .font(Theme.Font.caption)
                        .foregroundStyle(statsWarmGray.opacity(0.5))
                }
            }
        }
        .padding(Theme.Spacing.sm)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
    }

    private func dayMacroCell(label: String, value: String, color: Color) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(color)
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(statsWarmGray.opacity(0.7))
        }
        .frame(maxWidth: .infinity)
    }

    private func dayFoodRow(log: FoodLog) -> some View {
        let timeStr: String = {
            guard let d = log.loggedAtDate else { return "" }
            let f = DateFormatter.cached("h:mm a")
            return f.string(from: d)
        }()
        let calStr = log.calories.map { "\($0) kcal" } ?? ""
        let protStr = log.protein_g.map { " · \(Int($0))g P" } ?? ""

        return HStack(spacing: Theme.Spacing.xs) {
            Image(systemName: "fork.knife")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color(hex: "FF9F0A").opacity(0.85))
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(log.description)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(statsCream)
                    .lineLimit(1)
                if !timeStr.isEmpty {
                    Text(timeStr)
                        .font(Theme.Font.micro)
                        .foregroundStyle(statsWarmGray)
                }
            }
            Spacer()
            if !calStr.isEmpty {
                Text("\(calStr)\(protStr)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(statsWarmGray)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 4).padding(.horizontal, Theme.Spacing.xs)
        .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous))
    }

    private func dayWorkoutRow(workout: ProgressWorkout) -> some View {
        let icon: String      = workout.workoutType == "run" ? "figure.run" : "dumbbell.fill"
        let iconColor: Color  = workout.workoutType == "run" ? statsBlue : statsGreen
        let durationStr: String = {
            guard let s = workout.durationSeconds, s > 0 else { return "" }
            let h = s / 3600; let m = (s % 3600) / 60
            return h > 0 ? "\(h)h \(m)m" : "\(m)m"
        }()
        let timeStr: String = {
            let f = DateFormatter.cached("h:mm a")
            return f.string(from: workout.startedAt)
        }()
        return HStack(spacing: Theme.Spacing.xs) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(iconColor)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(workout.displayTitle).font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(statsCream).lineLimit(1)
                Text(timeStr).font(Theme.Font.micro).foregroundStyle(statsWarmGray)
            }
            Spacer()
            if !durationStr.isEmpty {
                Text(durationStr).font(.system(size: 11, weight: .medium)).foregroundStyle(statsWarmGray)
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .medium)).foregroundStyle(statsWarmGray.opacity(0.4))
        }
        .padding(.vertical, 5).padding(.horizontal, Theme.Spacing.xs)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous))
    }

    // MARK: - Category Grid

    private var categoryGrid: some View {
        let cols = [GridItem(.flexible(), spacing: Theme.Spacing.sm),
                    GridItem(.flexible(), spacing: Theme.Spacing.sm)]
        return LazyVGrid(columns: cols, spacing: Theme.Spacing.sm) {
            categoryCard(icon: "dumbbell.fill", label: "Lifting",
                         tint: statsGreen, stat: "\(vm.liftSessionsThisMonth) sessions",
                         sub: "Push · Pull · Legs") { showLiftingDetail = true }

            categoryCard(icon: "figure.run", label: "Running",
                         tint: statsBlue,
                         stat: vm.runSessionsThisMonth > 0 ? "\(vm.runSessionsThisMonth) runs" : "No runs yet",
                         sub: vm.avgRunPaceDisplay ?? "—") { showRunningDetail = true }

            nutritionCategoryCard
            recoveryCategoryCard
        }
    }

    @ViewBuilder
    private func categoryCard(icon: String, label: String, tint: Color,
                               stat: String, sub: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(tint)
                Spacer(minLength: 8)
                Text(label).font(Theme.Font.rounded(15, weight: .bold)).foregroundStyle(statsCream)
                Text(stat).font(.system(size: 13, weight: .semibold)).foregroundStyle(statsCream.opacity(0.9))
                Text(sub).font(Theme.Font.micro).foregroundStyle(statsWarmGray).lineLimit(1)
            }
            .padding(Theme.Spacing.md)
            .frame(maxWidth: .infinity, minHeight: 130, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                    .fill(Color.black)
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                            .fill(LinearGradient(colors: [tint.opacity(0.14), tint.opacity(0.05)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                    )
            }
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                .stroke(tint.opacity(0.22), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
    }

    private var nutritionCategoryCard: some View {
        Button { showNutritionDetail = true } label: {
            let svc  = NutritionService.shared
            let kcal = svc.todaySummary.totalCalories
            let prot = svc.todaySummary.totalProteinG
            let goalP = svc.goals?.daily_protein_target_g
            let tint = Color.white
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                Image(systemName: "fork.knife")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(tint.opacity(0.85))
                Spacer(minLength: 8)
                Text("Nutrition").font(Theme.Font.rounded(15, weight: .bold)).foregroundStyle(statsCream)
                Text(kcal > 0 ? "\(kcal) kcal" : "No logs today")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(statsCream.opacity(0.9))
                if let gp = goalP {
                    Text(String(format: "%.0f / %d g protein", prot, gp))
                        .font(Theme.Font.micro).foregroundStyle(statsWarmGray).lineLimit(1)
                } else {
                    Text("Calories · Protein").font(Theme.Font.micro).foregroundStyle(statsWarmGray)
                }
            }
            .padding(Theme.Spacing.md)
            .frame(maxWidth: .infinity, minHeight: 130, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                    .fill(Color.black)
                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                        .fill(LinearGradient(colors: [.white.opacity(0.07), .white.opacity(0.03)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing)))
            }
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                .stroke(Color.white.opacity(0.14), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
    }

    private var recoveryCategoryCard: some View {
        Button { showRecoveryDetail = true } label: {
            let (label, dotColor) = readinessInfo(from: todayMetrics)
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                Image(systemName: "heart.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(statsDeepRed)
                Spacer(minLength: 8)
                Text("Recovery").font(Theme.Font.rounded(15, weight: .bold)).foregroundStyle(statsCream)
                HStack(spacing: 5) {
                    Circle().fill(dotColor).frame(width: 7, height: 7)
                    Text(label).font(.system(size: 13, weight: .semibold)).foregroundStyle(statsCream.opacity(0.9))
                }
                Text("HRV · RHR · Sleep").font(Theme.Font.micro).foregroundStyle(statsWarmGray).lineLimit(1)
            }
            .padding(Theme.Spacing.md)
            .frame(maxWidth: .infinity, minHeight: 130, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                    .fill(Color.black)
                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                        .fill(LinearGradient(colors: [statsDeepRed.opacity(0.14), statsDeepRed.opacity(0.05)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing)))
            }
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                .stroke(statsDeepRed.opacity(0.22), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
    }

    private func readinessInfo(from m: HealthMetrics?) -> (String, Color) {
        guard let m else { return ("View trends", statsWarmGray) }
        var score = 0
        if let hrv = m.hrvMS,           hrv > 50  { score += 1 }
        if let rhr = m.restingHeartRate, rhr < 68 { score += 1 }
        if let sl  = m.sleepHours,      sl  >= 7  { score += 1 }
        switch score {
        case 3: return ("Ready",    statsGreen)
        case 2: return ("Moderate", statsAmberWarn)
        default: return ("Recovery", statsDeepRed)
        }
    }

    // MARK: - Calendar Helpers

    private enum CalendarCell: Identifiable {
        case empty, day(Date)
        var id: String {
            switch self {
            case .empty:       return UUID().uuidString
            case .day(let d):  return d.ISO8601Format()
            }
        }
    }

    private func consecutiveFoodDayStreak() -> Int {
        // Count consecutive weeks (Mon–Sun) that had at least one food log.
        var cal = calendar; cal.firstWeekday = 2
        let today = cal.startOfDay(for: Date())
        // Find the Monday of the current week
        let wd = cal.component(.weekday, from: today)
        let daysBack = (wd - 2 + 7) % 7
        guard let thisMonday = cal.date(byAdding: .day, value: -daysBack, to: today) else { return 0 }

        var streak = 0
        for wk in 0..<52 {
            guard let monday = cal.date(byAdding: .weekOfYear, value: -wk, to: thisMonday),
                  let sunday = cal.date(byAdding: .day, value: 6, to: monday) else { break }
            // Check every day in this week for any food log
            var hasFood = false
            var day = monday
            while day <= sunday {
                if let logs = foodLogsAllMonths[day], !logs.isEmpty {
                    hasFood = true; break
                }
                guard let next = cal.date(byAdding: .day, value: 1, to: day) else { break }
                day = next
            }
            if hasFood { streak += 1 } else { break }
        }
        return streak
    }

    private func monthGridDays() -> [CalendarCell] {
        var cal = calendar; cal.firstWeekday = 2
        let startComps = cal.dateComponents([.year, .month], from: visibleMonth)
        let start  = cal.date(from: startComps) ?? visibleMonth
        let range  = cal.range(of: .day, in: .month, for: start)!
        let first  = cal.component(.weekday, from: start)
        let lead   = ((first - 2 + 7) % 7)
        var cells: [CalendarCell] = Array(repeating: .empty, count: lead)
        for day in range {
            if let date = cal.date(byAdding: .day, value: day - 1, to: start) {
                cells.append(.day(date))
            }
        }
        return cells
    }
}

// MARK: - ActivityGrid (Monday-first, square translucent cells, green highlights)

private struct ActivityGrid: View {
    let month: Date
    let workoutsByDay: [Date: [ProgressWorkout]]
    @Binding var selectedDay: Date?
    let calendar: Calendar
    var onPick: ((Date) -> Void)? = nil

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 7), count: 7)

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 7) {
                ForEach(Array(["M", "T", "W", "T", "F", "S", "S"].enumerated()), id: \.offset) { _, d in
                    Text(d)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(statsWarmGray.opacity(0.65))
                        .frame(maxWidth: .infinity)
                }
            }
            LazyVGrid(columns: columns, spacing: 7) {
                ForEach(Array(monthCells().enumerated()), id: \.offset) { _, day in
                    if let day {
                        cell(day)
                    } else {
                        Color.clear.aspectRatio(1, contentMode: .fit)
                    }
                }
            }
        }
    }

    private func cell(_ day: Date) -> some View {
        let key = calendar.startOfDay(for: day)
        let workouts = workoutsByDay[key] ?? []
        let hasActivity = !workouts.isEmpty
        let isSelected = selectedDay.map { calendar.isDate($0, inSameDayAs: day) } ?? false
        let isToday = calendar.isDateInToday(day)
        let isFuture = calendar.startOfDay(for: day) > calendar.startOfDay(for: Date())
        let dayNum = calendar.component(.day, from: day)
        return Button {
            if let onPick {
                onPick(key)
            } else {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                    selectedDay = isSelected ? nil : key
                }
            }
        } label: {
            // A circle drives the cell. Logged days get a more opaque glass circle.
            ZStack {
                if hasActivity {
                    Circle()
                        .fill(Color.white.opacity(0.16))
                        .glassEffect(.regular, in: Circle())
                } else {
                    Circle().fill(Color.white.opacity(0.05))
                }
                Text("\(dayNum)")
                    .font(.system(size: 17, weight: .medium, design: .rounded))
                    .foregroundStyle(isFuture ? statsCream.opacity(0.28) : statsCream)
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

    private func monthCells() -> [Date?] {
        var cal = calendar; cal.firstWeekday = 2   // Monday
        guard let start = cal.date(from: cal.dateComponents([.year, .month], from: month)),
              let range = cal.range(of: .day, in: .month, for: start) else { return [] }
        let first = cal.component(.weekday, from: start)
        let lead = ((first - 2 + 7) % 7)
        var cells: [Date?] = Array(repeating: nil, count: lead)
        for d in range { cells.append(cal.date(byAdding: .day, value: d - 1, to: start)) }
        return cells
    }
}

// MARK: - ActivityMonthScroller (focused month browser opened from the calendar button)

private struct ActivityMonthScroller: View {
    let vm: ProgressViewModel
    let calendar: Calendar
    let userId: UUID?
    @Binding var selectedDay: Date?
    @Binding var visibleMonth: Date

    @Environment(\.dismiss) private var dismiss
    @State private var month: Date
    @State private var slideEdge: Edge = .trailing

    init(vm: ProgressViewModel, calendar: Calendar, initialMonth: Date, userId: UUID?,
         selectedDay: Binding<Date?>, visibleMonth: Binding<Date>) {
        self.vm = vm
        self.calendar = calendar
        self.userId = userId
        self._selectedDay = selectedDay
        self._visibleMonth = visibleMonth
        self._month = State(initialValue: initialMonth)
    }

    private var monthKey: String { "\(calendar.component(.year, from: month))-\(calendar.component(.month, from: month))" }
    private var monthTitle: String { let f = DateFormatter.cached("MMMM yyyy"); return f.string(from: month) }
    private var canGoForward: Bool {
        !calendar.isDate(month, equalTo: Date(), toGranularity: .month) && month < Date()
    }
    private var activeDays: Int {
        vm.workoutsByDay(inMonth: month).values.filter { !$0.isEmpty }.count
    }

    var body: some View {
        ZStack {
            backdrop
            ScrollView {
                VStack(spacing: 22) {
                    header
                    ActivityGrid(
                        month: month,
                        workoutsByDay: vm.workoutsByDay(inMonth: month),
                        selectedDay: $selectedDay,
                        calendar: calendar,
                        onPick: { day in
                            visibleMonth = month
                            selectedDay = day
                            dismiss()
                        }
                    )
                    .id(monthKey)
                    .transition(.push(from: slideEdge))
                    .padding(18)
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 28, style: .continuous))

                    activityTotalsSection

                    Spacer().frame(height: 40)
                }
                .padding(.horizontal, 20)
                .padding(.top, 72)
            }
            .scrollIndicators(.hidden)
            .highPriorityGesture(
                DragGesture(minimumDistance: 30).onEnded { v in
                    guard abs(v.translation.width) > abs(v.translation.height) else { return }
                    if v.translation.width < -30 { shift(1) }
                    else if v.translation.width > 30 { shift(-1) }
                }
            )
            closeButton
        }
        .task(id: monthKey) {
            if let uid = userId { await vm.loadMonthIfNeeded(month, userId: uid) }
        }
    }

    // MARK: - Monthly activity totals (like the nutrition macro pills, but per sport)

    private var activityTotalsSection: some View {
        let totals = activityTotals
        return VStack(alignment: .leading, spacing: 8) {
            Text("This Month")
                .font(.system(size: 13, weight: .semibold, design: .serif))
                .foregroundStyle(statsWarmGray)
                .frame(maxWidth: .infinity, alignment: .leading)

            if totals.isEmpty {
                Text("No activities logged this month.")
                    .font(.system(size: 14, weight: .regular, design: .serif))
                    .foregroundStyle(statsWarmGray)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    ForEach(Array(totals.enumerated()), id: \.offset) { _, t in
                        HStack(spacing: 8) {
                            Capsule().fill(t.2).frame(width: 3, height: 22)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(t.0)
                                    .font(.system(size: 11, weight: .medium, design: .rounded))
                                    .foregroundStyle(statsCream.opacity(0.65))
                                Text(t.1)
                                    .font(.system(size: 18, weight: .bold, design: .rounded))
                                    .foregroundStyle(statsCream)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 10)
                        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
            }
        }
    }

    private var activityTotals: [(String, String, Color)] {
        let all = vm.workoutsByDay(inMonth: month).values.flatMap { $0 }
        var counts: [String: Int] = [:]
        for w in all { counts[w.workoutType, default: 0] += 1 }
        let order = ["run", "lift", "climb", "swim", "cycle", "stretch", "walk"]
        let keys = counts.keys.sorted {
            (order.firstIndex(of: $0) ?? 99) < (order.firstIndex(of: $1) ?? 99)
        }
        return keys.map { (totalLabel($0), "\(counts[$0] ?? 0)", totalColor($0)) }
    }

    private func totalLabel(_ type: String) -> String {
        switch type {
        case "run":     return "Runs"
        case "lift":    return "Strength"
        case "climb":   return "Climbs"
        case "swim":    return "Swims"
        case "cycle":   return "Rides"
        case "stretch": return "Stretches"
        case "walk":    return "Walks"
        default:        return "Workouts"
        }
    }

    private func totalColor(_ type: String) -> Color {
        switch type {
        case "run":     return statsBlue
        case "lift":    return statsGreen
        case "climb":   return Color(hex: "C8A97E")
        case "swim":    return statsSleepCyan
        case "cycle":   return statsAmberWarn
        case "stretch": return statsHRVPurple
        case "walk":    return statsWarmGray
        default:        return statsCream
        }
    }

    private var backdrop: some View {
        ZStack {
            Color.black
            LinearGradient(colors: [Color(hex: "1F8A4C"), Color(hex: "0E4527").opacity(0.6),
                                    Color(hex: "06180F").opacity(0.4), Color.black],
                           startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
    }

    private var closeButton: some View {
        VStack {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(statsCream)
                        .frame(width: 40, height: 40)
                        .contentShape(Circle())
                        .glassEffect(.regular.interactive(), in: Circle())
                }
                .buttonStyle(.plain)
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 6)
            Spacer()
        }
    }

    private var header: some View {
        HStack {
            Button { shift(-1) } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(statsCream)
                    .frame(width: 40, height: 40)
                    .contentShape(Circle())
                    .glassEffect(.regular.interactive(), in: Circle())
            }
            .buttonStyle(.plain)
            Spacer()
            VStack(spacing: 2) {
                Text(monthTitle)
                    .font(.system(size: 20, weight: .bold, design: .serif))
                    .foregroundStyle(statsCream)
                Text("\(activeDays) active days")
                    .font(Theme.Font.micro)
                    .foregroundStyle(statsWarmGray)
            }
            Spacer()
            Button { shift(1) } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(canGoForward ? statsCream : statsCream.opacity(0.25))
                    .frame(width: 40, height: 40)
                    .contentShape(Circle())
                    .glassEffect(.regular.interactive(), in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(!canGoForward)
        }
    }

    private func shift(_ delta: Int) {
        if delta > 0 && !canGoForward { return }
        slideEdge = delta > 0 ? .trailing : .leading
        withAnimation(.snappy) {
            month = calendar.date(byAdding: .month, value: delta, to: month) ?? month
        }
    }
}

// MARK: - StreakDetailScreen

struct StreakDetailScreen: View {
    let vm: ProgressViewModel
    private let calendar = Calendar.current

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.Spacing.lg) {
                streakHero
                monthlyBreakdown
                Spacer().frame(height: 60)
            }
            .padding(Theme.Spacing.md)
        }
        .background(Color.black.ignoresSafeArea())
        .navigationTitle("Streak")
        .navigationBarTitleDisplayMode(.large)
    }

    private var streakHero: some View {
        let count = vm.consecutiveWorkoutWeekStreak()
        return VStack(spacing: Theme.Spacing.sm) {
            ZStack {
                // Tinted background circle
                Circle()
                    .fill(LinearGradient(colors: [statsGreen.opacity(0.20), statsGreen.opacity(0.08)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 140, height: 140)
                Circle()
                    .stroke(statsGreen.opacity(count > 0 ? 0.35 : 0.1), lineWidth: 1.5)
                    .frame(width: 140, height: 140)
                VStack(spacing: 0) {
                    Text("\(count)")
                        .font(Theme.Font.rounded(56, weight: .bold))
                        .foregroundStyle(count > 0 ? statsGreen : statsWarmGray)
                    Text("WK")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(count > 0 ? statsGreen.opacity(0.7) : statsWarmGray.opacity(0.5))
                }
            }
            Text(count == 1 ? "consecutive week" : "consecutive weeks")
                .font(Theme.Font.callout)
                .foregroundStyle(statsWarmGray)
        }
        .frame(maxWidth: .infinity)
        .padding(Theme.Spacing.xl)
        .background {
            RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                .fill(Color.black)
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                    .fill(LinearGradient(colors: [statsGreen.opacity(0.10), .clear],
                                         startPoint: .topLeading, endPoint: .bottomTrailing)))
        }
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
            .stroke(statsGreen.opacity(0.18), lineWidth: 0.5))
    }

    private var monthlyBreakdown: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Text("MONTHLY ACTIVITY")
                .font(Theme.Font.micro).foregroundStyle(statsWarmGray)

            ForEach(last13Months(), id: \.date) { m in
                monthRow(m)
            }
        }
    }

    private struct MonthStat: Identifiable {
        let id = UUID()
        let date: Date
        let label: String
        let total: Int
        let lifts: Int
        let runs: Int
    }

    private func last13Months() -> [MonthStat] {
        let now = Date()
        let fmt = DateFormatter.cached("MMMM yyyy")
        return (0..<13).compactMap { offset -> MonthStat? in
            guard let monthDate = calendar.date(byAdding: .month, value: -offset, to: now),
                  let start = calendar.date(from: calendar.dateComponents([.year, .month], from: monthDate)),
                  let end   = calendar.date(byAdding: .month, value: 1, to: start)
            else { return nil }
            let ws = vm.workouts.filter { $0.startedAt >= start && $0.startedAt < end }
            return MonthStat(date: start, label: fmt.string(from: start),
                             total: ws.count,
                             lifts: ws.filter { $0.workoutType == "lift" }.count,
                             runs:  ws.filter { $0.workoutType == "run"  }.count)
        }
    }

    private func monthRow(_ m: MonthStat) -> some View {
        let dot: Color = m.total >= 4 ? statsGreen
            : m.total >= 2 ? statsAmberWarn
            : m.total > 0  ? statsWarmGray
            : Color.white.opacity(0.10)
        let tint = m.total >= 4 ? statsGreen : (m.total >= 2 ? statsAmberWarn : statsWarmGray)
        return HStack(spacing: Theme.Spacing.sm) {
            Circle().fill(dot)
                .frame(width: 8, height: 8)
                .shadow(color: m.total > 0 ? dot.opacity(0.5) : .clear, radius: 3)
            Text(m.label).font(Theme.Font.callout).foregroundStyle(statsCream)
            Spacer()
            if m.total > 0 {
                HStack(spacing: 6) {
                    if m.lifts > 0 {
                        Text("\(m.lifts)L").font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(statsGreen)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(statsGreen.opacity(0.12), in: Capsule())
                    }
                    if m.runs > 0 {
                        Text("\(m.runs)R").font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(statsBlue)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(statsBlue.opacity(0.12), in: Capsule())
                    }
                    Text("\(m.total)").font(.system(size: 13, weight: .medium))
                        .foregroundStyle(statsWarmGray)
                }
            } else {
                Text("Rest").font(.system(size: 13)).foregroundStyle(statsWarmGray.opacity(0.35))
            }
        }
        .padding(.vertical, 8).padding(.horizontal, Theme.Spacing.md)
        .background {
            RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                .fill(m.total > 0 ? tint.opacity(0.06) : Color.white.opacity(0.03))
        }
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
            .stroke(m.total > 0 ? tint.opacity(0.12) : .white.opacity(0.05), lineWidth: 0.5))
    }
}

// MARK: - DetailAnalyzeSheet

private struct DetailAnalyzeSheet: View {
    let vm: ProgressViewModel
    let userId: UUID?
    let category: AnalyzeCategory

    @Environment(\.dismiss) private var dismiss
    @State private var scope: AnalyzeScope? = nil
    @State private var isGenerating = false
    @State private var result: String? = nil
    @State private var chartData: [(label: String, value: Double)] = []

    var body: some View {
        NavigationStack {
            Group {
                if isGenerating       { generatingView }
                else if result != nil { resultView(text: result!) }
                else if scope == nil  { scopePicker }
                else                  { focusPicker }
            }
            .navigationTitle(result != nil ? "Analysis" : scope == nil ? "Analyze \(category.title)" : scope!.rawValue)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(result != nil || scope != nil ? "Back" : "Cancel") {
                        if result != nil { result = nil; scope = nil }
                        else if scope != nil { scope = nil }
                        else { dismiss() }
                    }
                    .tint(category.color)
                }
            }
        }
    }

    private var scopePicker: some View {
        VStack(spacing: Theme.Spacing.md) {
            Text("Choose a time period").font(Theme.Font.callout).foregroundStyle(statsWarmGray)
                .padding(.top, Theme.Spacing.lg)
            ForEach(AnalyzeScope.allCases, id: \.rawValue) { s in
                Button { withAnimation { scope = s } } label: {
                    HStack {
                        Text(s.rawValue).font(Theme.Font.headline).foregroundStyle(statsCream)
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 13)).foregroundStyle(statsWarmGray)
                    }
                    .padding(Theme.Spacing.md)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(.horizontal, Theme.Spacing.md)
    }

    private var focusPicker: some View {
        VStack(spacing: Theme.Spacing.md) {
            Text("Pick a focus").font(Theme.Font.callout).foregroundStyle(statsWarmGray)
                .padding(.top, Theme.Spacing.lg)
            ForEach(category.focuses, id: \.self) { focus in
                Button { Task { await analyze(scope: scope!, focus: focus) } } label: {
                    HStack(spacing: Theme.Spacing.md) {
                        Image(systemName: "sparkles").font(.system(size: 14)).foregroundStyle(category.color).frame(width: 22)
                        Text(focus).font(Theme.Font.headline).foregroundStyle(statsCream).multilineTextAlignment(.leading)
                        Spacer()
                        Image(systemName: "arrow.right").font(.system(size: 12)).foregroundStyle(statsWarmGray)
                    }
                    .padding(Theme.Spacing.md)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(.horizontal, Theme.Spacing.md)
    }

    private var generatingView: some View {
        VStack(spacing: Theme.Spacing.lg) {
            Spacer()
            ProgressView().tint(category.color).scaleEffect(1.4)
            Text("Analyzing your data…").font(Theme.Font.callout).foregroundStyle(statsWarmGray)
            Spacer()
        }
    }

    private func resultView(text: String) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
                if !chartData.isEmpty { miniChart }
                Text(text).font(Theme.Font.callout).foregroundStyle(statsCream).lineSpacing(4)
                Spacer().frame(height: 40)
            }
            .padding(Theme.Spacing.md)
        }
    }

    private var miniChart: some View {
        let maxVal = max(chartData.map(\.value).max() ?? 1, 1)
        return VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Text("TREND").font(Theme.Font.micro).foregroundStyle(statsWarmGray)
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(Array(chartData.enumerated()), id: \.offset) { idx, pair in
                    let h = CGFloat(pair.value / maxVal)
                    let last = idx == chartData.count - 1
                    VStack(spacing: 2) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(last ? category.color : category.color.opacity(0.4))
                            .frame(maxWidth: .infinity).frame(height: max(4, 60 * h))
                        if chartData.count <= 8 {
                            Text(pair.label).font(.system(size: 8)).foregroundStyle(statsWarmGray.opacity(0.7)).lineLimit(1)
                        }
                    }
                }
            }
            .frame(height: 72)
        }
        .padding(Theme.Spacing.md)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
    }

    private func analyze(scope: AnalyzeScope, focus: String) async {
        isGenerating = true
        defer { isGenerating = false }
        buildChartData(scope: scope)
        let ctx = buildContext(scope: scope)
        let prompt = """
        You are an expert fitness coach analyzing real workout data for an athlete.
        Category: \(category.title)
        Period: \(scope.rawValue)
        Focus: \(focus)
        \(ctx)
        Answer specifically for "\(focus)". Include:
        1. Direct answer with actual numbers from the data
        2. Key observations (specific, data-driven)
        3. 2–3 concrete, actionable next steps
        Be concise (under 200 words), direct, and encouraging.
        """
        let raw = await AIService.shared.freeFormAnalysis(prompt: prompt)
        result = raw.map { AIService.stripMarkdown($0) } ?? "Analysis unavailable. Please try again."
    }

    private func buildChartData(scope: AnalyzeScope) {
        let now = Date(); let cal = Calendar.current
        let fmt = DateFormatter.cached("M/d")
        switch category {
        case .lifting:
            chartData = (0..<8).reversed().map { wk in
                let ws = cal.date(byAdding: .weekOfYear, value: -wk, to: now) ?? now
                let we = cal.date(byAdding: .day, value: 7, to: ws) ?? ws
                let n  = Double(vm.workouts.filter { $0.workoutType == "lift" && $0.startedAt >= ws && $0.startedAt < we }.count)
                return (label: fmt.string(from: ws), value: n)
            }
        case .running:
            let mileage = vm.runningSummary().weeklyMileageKm
            chartData = mileage.suffix(8).enumerated().map { (i, km) in (label: "W\(i+1)", value: km * 0.621371) }
        case .nutrition:
            chartData = [(label: "Today", value: Double(NutritionService.shared.todaySummary.totalCalories))]
        case .recovery:
            chartData = []
        }
    }

    private func buildContext(scope: AnalyzeScope) -> String {
        let now = Date(); let cal = Calendar.current
        let cutoff: Date = {
            switch scope {
            case .week:  return cal.date(byAdding: .day, value: -7, to: now) ?? now
            case .month: return cal.date(byAdding: .day, value: -30, to: now) ?? now
            case .all:   return cal.date(byAdding: .year, value: -2, to: now) ?? now
            }
        }()
        var lines: [String] = []
        switch category {
        case .lifting:
            let lifts = vm.workouts.filter { $0.workoutType == "lift" && $0.startedAt >= cutoff }
            if lifts.isEmpty { lines.append("No lifting sessions in this period."); break }
            lines.append("LIFTING: \(lifts.count) sessions")
            for ex in vm.exerciseProgress(for: .weightTraining).prefix(8) {
                let hist = vm.exerciseHistory(exerciseId: ex.id).filter { $0.date >= cutoff }
                guard !hist.isEmpty else { continue }
                let best = hist.map(\.maxWeightLb).max() ?? 0
                let unit = UserPreferences.shared.weightUnit
                let wStr = unit == "kg" ? String(format: "%.1f kg", best * WeightConversion.kgPerLb) : String(format: "%.0f lb", best)
                lines.append("  \(ex.name): best \(wStr), \(hist.count)×, trend: \(ex.trend.shortLabel)")
            }
        case .running:
            let runs = vm.workouts.filter { $0.workoutType == "run" && $0.startedAt >= cutoff }
            if runs.isEmpty { lines.append("No runs in this period."); break }
            let summary = vm.runningSummary()
            let totalKm = runs.compactMap { vm.runStats(for: $0.id)?.distanceKm }.reduce(0, +)
            lines.append("RUNNING: \(runs.count) runs, \(String(format: "%.1f", totalKm * 0.621371)) mi total")
            if let pace = summary.currentEasyPaceSecPerKm {
                lines.append("  Avg easy pace: \(pace / 60):\(String(format: "%02d", pace % 60)) /mi")
            }
            lines.append("  Weekly mileage (mi): \(summary.weeklyMileageKm.suffix(8).map { String(format: "%.1f", $0 * 0.621371) }.joined(separator: ", "))")
        case .nutrition:
            let svc = NutritionService.shared
            lines.append("NUTRITION:")
            lines.append("  Today: \(svc.todaySummary.totalCalories) kcal, \(Int(svc.todaySummary.totalProteinG))g protein")
            if let g = svc.goals {
                lines.append("  Goals: \(g.daily_calorie_target) kcal, \(g.daily_protein_target_g)g protein")
            }
        case .recovery:
            lines.append("RECOVERY:")
            lines.append("  Workout streak: \(vm.consecutiveWorkoutWeekStreak()) weeks")
            lines.append("  Sessions in period: \(vm.workouts.filter { $0.startedAt >= cutoff }.count)")
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - NutritionDetailScreen

struct NutritionDetailScreen: View {
    let userId: UUID?
    let vm: ProgressViewModel
    @State private var service = NutritionService.shared
    @State private var logsCache: [Date: [FoodLog]] = [:]   // keyed by startOfDay
    @State private var isLoading = true
    @State private var showAnalyze = false

    @State private var period: StatsPeriod = .week
    @State private var anchor: Date = Date()
    @State private var selectedBarKey: Date? = nil   // which bar is expanded

    private let cal = Calendar.current

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.Spacing.lg) {
                if isLoading {
                    ProgressView().tint(Color.white).padding(.top, 60)
                } else {
                    StatsPeriodSelector(period: $period, anchor: $anchor, tint: .white)
                    periodSummaryCard
                    calorieChartCard
                    proteinChartCard
                    if let goals = service.goals { goalsCard(goals: goals) }
                    recentMealsCard
                    analyzeButton
                    Spacer().frame(height: 60)
                }
            }
            .padding(Theme.Spacing.md)
        }
        .background(Color.black.ignoresSafeArea())
        .navigationTitle("Nutrition")
        .navigationBarTitleDisplayMode(.large)
        .task {
            if let uid = userId { await service.loadToday(userId: uid) }
            await loadPeriodData()
            isLoading = false
        }
        .onChange(of: period) { _, _ in
            selectedBarKey = nil
            Task { await loadPeriodData() }
        }
        .onChange(of: anchor) { _, _ in
            selectedBarKey = nil
            Task { await loadPeriodData() }
        }
        .sheet(isPresented: $showAnalyze) {
            DetailAnalyzeSheet(vm: vm, userId: userId, category: .nutrition)
                .presentationDetents([.medium, .large])
                .presentationBackground(Color(hex: "111111"))
        }
    }

    // MARK: - Data Loading

    private func loadPeriodData() async {
        guard let uid = userId else { return }
        let (start, end) = period.dateRange(anchor: anchor)

        // For "overall" show last 12 months
        let effectiveStart = period == .overall
            ? (cal.date(byAdding: .month, value: -11, to: cal.date(from: cal.dateComponents([.year,.month], from: Date())) ?? Date()) ?? Date())
            : start
        let effectiveEnd = period == .overall ? Date() : end

        var cursor = cal.startOfDay(for: effectiveStart)
        while cursor < effectiveEnd {
            let key = cursor
            if logsCache[key] == nil {
                let logs = await NutritionService.shared.fetchLogs(for: cursor, userId: uid)
                logsCache[key] = logs
            }
            cursor = cal.date(byAdding: .day, value: 1, to: cursor) ?? cursor
        }
    }

    // MARK: - Period Summary

    private struct DaySummary {
        let key: Date
        let cals: Int
        let protein: Double
        let carbs: Double
        let fat: Double
        let fiber: Double
        let logs: [FoodLog]
    }

    private func daySummary(for key: Date) -> DaySummary {
        let logs = logsCache[key] ?? []
        return DaySummary(
            key: key,
            cals: logs.compactMap(\.calories).reduce(0, +),
            protein: logs.compactMap(\.protein_g).reduce(0, +),
            carbs: logs.compactMap(\.carbs_g).reduce(0, +),
            fat: logs.compactMap(\.fat_g).reduce(0, +),
            fiber: logs.compactMap(\.fiber_g).reduce(0, +),
            logs: logs
        )
    }

    /// All days in the period with at least one log
    private var periodDays: [DaySummary] {
        let (start, end) = period.dateRange(anchor: anchor)
        let effectiveStart = period == .overall
            ? (cal.date(byAdding: .month, value: -11, to: cal.date(from: cal.dateComponents([.year,.month], from: Date())) ?? Date()) ?? Date())
            : start
        let effectiveEnd = period == .overall ? Date() : end

        var days: [DaySummary] = []
        var cursor = cal.startOfDay(for: effectiveStart)
        while cursor < effectiveEnd {
            days.append(daySummary(for: cursor))
            cursor = cal.date(byAdding: .day, value: 1, to: cursor) ?? cursor
        }
        return days
    }

    private var activePeriodDays: [DaySummary] { periodDays.filter { $0.cals > 0 } }

    private var periodSummaryCard: some View {
        let days  = activePeriodDays
        let count = days.count
        let avgCal  = count > 0 ? days.map(\.cals).reduce(0, +) / count : 0
        let avgProt = count > 0 ? days.map(\.protein).reduce(0, +) / Double(count) : 0
        let avgCarb = count > 0 ? days.map(\.carbs).reduce(0, +) / Double(count) : 0
        let avgFat  = count > 0 ? days.map(\.fat).reduce(0, +) / Double(count) : 0
        let goals   = service.goals

        let periodLabel: String = {
            switch period {
            case .week:    return "WEEKLY AVG"
            case .month:   return "MONTHLY AVG"
            case .year:    return "YEARLY AVG"
            case .overall: return "ALL-TIME AVG"
            }
        }()

        return VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            HStack {
                Text(periodLabel).font(Theme.Font.micro).foregroundStyle(statsWarmGray)
                Spacer()
                if count > 0 {
                    Text("\(count) day\(count == 1 ? "" : "s") logged")
                        .font(Theme.Font.micro).foregroundStyle(statsWarmGray.opacity(0.6))
                }
            }
            HStack(spacing: 0) {
                macroCell(label: "Calories", value: avgCal > 0 ? "\(avgCal)" : "--", unit: "kcal",
                          goal: goals.map { Double($0.daily_calorie_target) }, color: Color.white)
                Divider().background(statsWarmGray.opacity(0.2)).padding(.vertical, Theme.Spacing.sm)
                macroCell(label: "Protein", value: avgProt > 0 ? String(format: "%.0f", avgProt) : "--", unit: "g",
                          goal: goals.map { Double($0.daily_protein_target_g) }, color: statsGreen)
                Divider().background(statsWarmGray.opacity(0.2)).padding(.vertical, Theme.Spacing.sm)
                macroCell(label: "Carbs", value: avgCarb > 0 ? String(format: "%.0f", avgCarb) : "--", unit: "g", goal: nil, color: statsBlue)
                Divider().background(statsWarmGray.opacity(0.2)).padding(.vertical, Theme.Spacing.sm)
                macroCell(label: "Fat", value: avgFat > 0 ? String(format: "%.0f", avgFat) : "--", unit: "g", goal: nil, color: statsDeepRed)
            }
        }
        .padding(Theme.Spacing.md)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
    }

    private func macroCell(label: String, value: String, unit: String, goal: Double?, color: Color) -> some View {
        VStack(spacing: 3) {
            Text(value).font(Theme.Font.rounded(18, weight: .bold)).foregroundStyle(statsCream)
            Text(unit).font(Theme.Font.micro).foregroundStyle(statsWarmGray)
            if let g = goal { Text("/ \(Int(g))").font(.system(size: 10)).foregroundStyle(statsWarmGray.opacity(0.7)) }
            Text(label).font(Theme.Font.micro).foregroundStyle(color)
        }
        .frame(maxWidth: .infinity).padding(.vertical, Theme.Spacing.sm)
    }

    // MARK: - Bar Charts (period-aware, tappable)

    private var calorieChartCard: some View {
        nutritionChart(
            title: "CALORIES",
            extractor: { Double($0.cals) },
            barColor: Color.white,
            goalLine: service.goals.map { Double($0.daily_calorie_target) }
        )
    }

    private var proteinChartCard: some View {
        nutritionChart(
            title: "PROTEIN (g)",
            extractor: { $0.protein },
            barColor: statsGreen,
            goalLine: service.goals.map { Double($0.daily_protein_target_g) }
        )
    }

    private func nutritionChart(
        title: String,
        extractor: @escaping (DaySummary) -> Double,
        barColor: Color,
        goalLine: Double?
    ) -> some View {
        let bars = buildNutritionBars(extractor: extractor)
        let maxVal = max(bars.map(\.value).max() ?? 1, goalLine ?? 0, 1)

        return TintedMetricCard(tint: barColor == Color.white ? Color.white.opacity(0.6) : barColor) {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                Text(title).font(Theme.Font.micro).foregroundStyle(statsWarmGray)

                if bars.isEmpty || bars.allSatisfy({ $0.value < 0.1 }) {
                    Text("No data for this period.")
                        .font(Theme.Font.caption).foregroundStyle(statsWarmGray).padding(.vertical, 16)
                } else {
                    ZStack(alignment: .top) {
                        HStack(alignment: .bottom, spacing: bars.count > 20 ? 2 : 4) {
                            ForEach(bars.indices, id: \.self) { i in
                                let h     = CGFloat(bars[i].value / maxVal)
                                let isSel = selectedBarKey == bars[i].key
                                Button {
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        selectedBarKey = isSel ? nil : bars[i].key
                                    }
                                } label: {
                                    VStack(spacing: 2) {
                                        RoundedRectangle(cornerRadius: 3)
                                            .fill(isSel ? barColor : barColor.opacity(bars[i].value > 0.1 ? 0.45 : 0.10))
                                            .frame(maxWidth: .infinity)
                                            .frame(height: max(3, 80 * h))
                                            .overlay(isSel ? RoundedRectangle(cornerRadius: 3).stroke(barColor, lineWidth: 1.5) : nil)
                                        if bars.count <= 16 {
                                            Text(bars[i].label)
                                                .font(.system(size: 7))
                                                .foregroundStyle(isSel ? barColor : statsWarmGray.opacity(0.55))
                                                .lineLimit(1)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .frame(height: 95)
                        .overlay(alignment: .top) {
                            if let g = goalLine, maxVal > 0 {
                                Rectangle().fill(barColor.opacity(0.45)).frame(height: 1)
                                    .offset(y: 95 * (1 - CGFloat(g / maxVal)))
                            }
                        }
                    }

                    // Expanded detail for selected bar
                    if let key = selectedBarKey {
                        nutriBarDetailCard(key: key, extractor: extractor, barColor: barColor)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
            }
        }
    }

    private struct NutritionBar {
        let label: String
        let value: Double
        let key: Date        // start of the represented period (day / week start / month start)
    }

    private func buildNutritionBars(extractor: (DaySummary) -> Double) -> [NutritionBar] {
        let dayFmt = DateFormatter.cached("d")
        let weekFmt = DateFormatter.cached("M/d")
        let monFmt = DateFormatter.cached("MMM")
        let (start, end) = period.dateRange(anchor: anchor)

        switch period {
        case .week:
            return (0..<7).map { offset in
                let day = cal.date(byAdding: .day, value: offset, to: start) ?? start
                let key = cal.startOfDay(for: day)
                return NutritionBar(label: dayFmt.string(from: day), value: extractor(daySummary(for: key)), key: key)
            }

        case .month:
            // Group by week
            var bars: [NutritionBar] = []
            var cursor = start
            while cursor < end {
                let wEnd = min(cal.date(byAdding: .weekOfYear, value: 1, to: cursor) ?? end, end)
                var d = cal.startOfDay(for: cursor)
                var total = 0.0
                while d < wEnd {
                    total += extractor(daySummary(for: d))
                    d = cal.date(byAdding: .day, value: 1, to: d) ?? d
                }
                bars.append(NutritionBar(label: weekFmt.string(from: cursor), value: total, key: cal.startOfDay(for: cursor)))
                cursor = wEnd
            }
            return bars

        case .year:
            // 12 monthly totals
            return (0..<12).map { mOffset in
                let mStart = cal.date(byAdding: .month, value: mOffset, to: start) ?? start
                let mEnd   = cal.date(byAdding: .month, value: 1, to: mStart) ?? mStart
                var d = cal.startOfDay(for: mStart); var total = 0.0
                while d < mEnd {
                    total += extractor(daySummary(for: d))
                    d = cal.date(byAdding: .day, value: 1, to: d) ?? d
                }
                return NutritionBar(label: monFmt.string(from: mStart), value: total, key: cal.startOfDay(for: mStart))
            }

        case .overall:
            // Last 12 months, monthly totals
            let now = Date()
            let overallStart = cal.date(byAdding: .month, value: -11, to: cal.date(from: cal.dateComponents([.year,.month], from: now)) ?? now) ?? now
            return (0..<12).map { mOffset in
                let mStart = cal.date(byAdding: .month, value: mOffset, to: overallStart) ?? overallStart
                let mEnd   = cal.date(byAdding: .month, value: 1, to: mStart) ?? mStart
                var d = cal.startOfDay(for: mStart); var total = 0.0
                while d < mEnd {
                    total += extractor(daySummary(for: d))
                    d = cal.date(byAdding: .day, value: 1, to: d) ?? d
                }
                return NutritionBar(label: monFmt.string(from: mStart), value: total, key: cal.startOfDay(for: mStart))
            }
        }
    }

    /// Card shown when a bar is tapped
    private func nutriBarDetailCard(key: Date, extractor: (DaySummary) -> Double, barColor: Color) -> some View {
        // Determine range for the selected bar
        let (rangeStart, rangeEnd, rangeLabel): (Date, Date, String) = {
            let dateFmt = DateFormatter.cached(dateStyle: .medium)
            switch period {
            case .week:
                let next = cal.date(byAdding: .day, value: 1, to: key) ?? key
                return (key, next, dateFmt.string(from: key))
            case .month:
                let wEnd = cal.date(byAdding: .weekOfYear, value: 1, to: key) ?? key
                return (key, wEnd, "Week of \(DateFormatter.cached(dateStyle: .none, timeStyle: .none).string(from: key))")
            case .year, .overall:
                let mEnd = cal.date(byAdding: .month, value: 1, to: key) ?? key
                let mFmt = DateFormatter.cached("MMMM yyyy")
                return (key, mEnd, mFmt.string(from: key))
            }
        }()

        // Collect all day summaries in range
        var days: [DaySummary] = []
        var d = rangeStart
        while d < rangeEnd {
            let s = daySummary(for: d)
            if s.cals > 0 { days.append(s) }
            d = cal.date(byAdding: .day, value: 1, to: d) ?? d
        }

        let dayFmt = DateFormatter.cached("E, M/d")

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(rangeLabel)
                    .font(Theme.Font.micro).foregroundStyle(barColor.opacity(0.9))
                Spacer()
                Button {
                    withAnimation { selectedBarKey = nil }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(statsWarmGray)
                        .frame(width: 18, height: 18)
                        .background(Color.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
            }

            if days.isEmpty {
                Text("No meals logged.")
                    .font(Theme.Font.caption).foregroundStyle(statsWarmGray).padding(.vertical, 4)
            } else {
                ForEach(Array(days.enumerated()), id: \.offset) { _, s in
                    HStack(spacing: 0) {
                        Text(dayFmt.string(from: s.key))
                            .font(.system(size: 11, weight: .medium)).foregroundStyle(statsCream)
                            .frame(width: 80, alignment: .leading)
                        macroMini(label: "kcal", value: "\(s.cals)", color: Color.white)
                        macroMini(label: "P", value: "\(Int(s.protein))g", color: statsGreen)
                        macroMini(label: "C", value: "\(Int(s.carbs))g", color: statsBlue)
                        macroMini(label: "F", value: "\(Int(s.fat))g", color: statsDeepRed)
                        if s.fiber > 0 {
                            macroMini(label: "Fib", value: "\(Int(s.fiber))g", color: statsAmberWarn)
                        }
                    }
                    .padding(.vertical, 4).padding(.horizontal, 6)
                    .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
            }
        }
        .padding(Theme.Spacing.sm)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous))
        .padding(.top, 4)
    }

    private func macroMini(label: String, value: String, color: Color) -> some View {
        VStack(spacing: 1) {
            Text(value).font(.system(size: 11, weight: .semibold)).foregroundStyle(color)
            Text(label).font(.system(size: 8)).foregroundStyle(statsWarmGray.opacity(0.7))
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Other cards

    private var recentMealsCard: some View {
        let all = periodDays.flatMap(\.logs).sorted { ($0.loggedAtDate ?? .distantPast) > ($1.loggedAtDate ?? .distantPast) }
        return VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Text("RECENT MEALS").font(Theme.Font.micro).foregroundStyle(statsWarmGray)
            if all.isEmpty {
                Text("No meals logged in this period.").font(Theme.Font.caption).foregroundStyle(statsWarmGray).padding(.vertical, 4)
            } else {
                ForEach(all.prefix(10)) { log in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(log.description).font(Theme.Font.callout).foregroundStyle(statsCream).lineLimit(1)
                            if let at = log.loggedAtDate {
                                Text(at, style: .date).font(Theme.Font.micro).foregroundStyle(statsWarmGray)
                            }
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            if let c = log.calories { Text("\(c) kcal").font(.system(size: 13, weight: .semibold)).foregroundStyle(statsCream) }
                            if let p = log.protein_g { Text(String(format: "%.0fg prot", p)).font(Theme.Font.micro).foregroundStyle(statsGreen) }
                        }
                    }
                    .padding(.vertical, 6).padding(.horizontal, Theme.Spacing.sm)
                    .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous))
                }
            }
        }
        .padding(Theme.Spacing.md)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
    }

    private func goalsCard(goals: NutritionGoals) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Text("DAILY GOALS").font(Theme.Font.micro).foregroundStyle(statsWarmGray)
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Calories").font(Theme.Font.caption).foregroundStyle(statsWarmGray)
                    Text("\(goals.daily_calorie_target) kcal").font(Theme.Font.rounded(15, weight: .semibold)).foregroundStyle(statsCream)
                }
                Spacer()
                VStack(alignment: .leading, spacing: 2) {
                    Text("Protein").font(Theme.Font.caption).foregroundStyle(statsWarmGray)
                    Text("\(goals.daily_protein_target_g) g").font(Theme.Font.rounded(15, weight: .semibold)).foregroundStyle(statsCream)
                }
                if let f = goals.daily_fiber_target_g {
                    Spacer()
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Fiber").font(Theme.Font.caption).foregroundStyle(statsWarmGray)
                        Text("\(f) g").font(Theme.Font.rounded(15, weight: .semibold)).foregroundStyle(statsCream)
                    }
                }
            }
        }
        .padding(Theme.Spacing.md)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
    }

    private var analyzeButton: some View {
        Button { showAnalyze = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "sparkles").font(.system(size: 15))
                Text("Analyze Nutrition").font(Theme.Font.headline)
            }
            .foregroundStyle(.black)
            .frame(maxWidth: .infinity)
            .padding(.vertical, Theme.Spacing.sm)
            .background(Color.white, in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - LiftingDetailScreen

struct LiftingDetailScreen: View {
    let vm: ProgressViewModel
    let userId: UUID?

    @State private var period: StatsPeriod = .month
    @State private var anchor: Date = Date()
    @State private var showProgressTracking = false
    @State private var showAnalyze = false
    @State private var selectedVolumeBarIdx: Int? = nil
    @State private var showSessionsSheet = false
    @State private var showExercisesSheet = false
    @State private var showPRsSheet = false

    init(vm: ProgressViewModel, userId: UUID?) {
        self.vm = vm
        self.userId = userId
    }

    private var cal: Calendar = {
        var c = Calendar.current; c.firstWeekday = 2; return c
    }()

    private var dateRange: (start: Date, end: Date) { period.dateRange(anchor: anchor) }

    private var periodSessions: [ProgressWorkout] {
        let (start, end) = dateRange
        return vm.workouts.filter { $0.workoutType == "lift" && $0.startedAt >= start && $0.startedAt < end }
            .sorted { $0.startedAt > $1.startedAt }
    }

    private var periodExerciseItems: [ExerciseProgressItem] {
        let (start, end) = dateRange
        return vm.exerciseProgress(for: .weightTraining).filter { item in
            guard let d = item.lastHitDate else { return false }
            return d >= start && d < end
        }
    }

    private var periodPRItems: [ExerciseProgressItem] {
        periodExerciseItems.filter { $0.trend == .improving }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.Spacing.lg) {
                StatsPeriodSelector(period: $period, anchor: $anchor, tint: statsGreen)
                summaryStatsRow
                progressTrackingPill
                volumeChartCard
                analyzeButtonView
                Spacer().frame(height: 60)
            }
            .padding(Theme.Spacing.md)
        }
        .background(Color.black.ignoresSafeArea())
        .navigationTitle("Lifting")
        .navigationBarTitleDisplayMode(.large)
        .onChange(of: period) { _, _ in selectedVolumeBarIdx = nil }
        .onChange(of: anchor) { _, _ in selectedVolumeBarIdx = nil }
        .sheet(isPresented: $showProgressTracking) {
            WeightTrainingDetailView(vm: vm)
                .presentationBackground(Theme.background)
        }
        .sheet(isPresented: $showAnalyze) {
            DetailAnalyzeSheet(vm: vm, userId: userId, category: .lifting)
                .presentationDetents([.medium, .large])
                .presentationBackground(Color(hex: "111111"))
        }
        .sheet(isPresented: $showSessionsSheet) {
            liftSessionsSheet
        }
        .sheet(isPresented: $showExercisesSheet) {
            liftExercisesSheet
        }
        .sheet(isPresented: $showPRsSheet) {
            liftPRsSheet
        }
    }

    // MARK: Summary stats (period-filtered, tappable)

    private var summaryStatsRow: some View {
        let sessions  = periodSessions.count
        let exercises = periodExerciseItems.count
        let prs       = periodPRItems.count

        return TintedMetricCard(tint: statsGreen) {
            HStack(spacing: 0) {
                Button { showSessionsSheet  = true } label: {
                    liftStat(label: "Sessions",  value: "\(sessions)",  color: statsGreen, tappable: true)
                }
                .buttonStyle(.plain)
                Rectangle().fill(statsGreen.opacity(0.15)).frame(width: 0.5)
                Button { showExercisesSheet = true } label: {
                    liftStat(label: "Exercises", value: "\(exercises)", color: statsGreen, tappable: true)
                }
                .buttonStyle(.plain)
                Rectangle().fill(statsGreen.opacity(0.15)).frame(width: 0.5)
                Button { if prs > 0 { showPRsSheet = true } } label: {
                    liftStat(label: "PRs Hit", value: "\(prs)", color: prs > 0 ? statsGreen : statsWarmGray, tappable: prs > 0)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func liftStat(label: String, value: String, color: Color, tappable: Bool) -> some View {
        VStack(spacing: 4) {
            Text(value).font(Theme.Font.rounded(22, weight: .bold)).foregroundStyle(color)
            HStack(spacing: 3) {
                Text(label).font(Theme.Font.micro).foregroundStyle(statsWarmGray)
                if tappable {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(statsWarmGray.opacity(0.5))
                }
            }
        }
        .frame(maxWidth: .infinity).padding(Theme.Spacing.sm)
    }

    // MARK: Sheets for stats drill-down

    private var liftSessionsSheet: some View {
        let sessions = periodSessions
        return NavigationStack {
            List(sessions) { w in
                NavigationLink {
                    let feedItem = WorkoutFeedItem(
                        id: w.id,
                        workoutType: w.workoutType,
                        workoutSubtype: w.workoutSubtype,
                        title: w.displayTitle,
                        startedAt: w.startedAt,
                        endedAt: w.endedAt,
                        durationSeconds: w.durationSeconds,
                        caloriesBurned: nil,
                        source: vm.sourceForWorkout(w.id),
                        runStats: vm.runStats(for: w.id),
                        liftStats: vm.liftStats(for: w.id),
                        notes: nil,
                        appleHealthId: w.appleHealthId
                    )
                    if let uid = userId {
                        WorkoutDetailView(item: feedItem, userId: uid, onContextSaved: {})
                    }
                } label: {
                    liftSessionRow(w)
                }
                .listRowBackground(Color.white.opacity(0.04))
                .listRowSeparatorTint(Color.white.opacity(0.08))
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Color(hex: "111111").ignoresSafeArea())
            .navigationTitle("Sessions (\(sessions.count))")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationBackground(Color(hex: "111111"))
        .presentationDetents([.medium, .large])
    }

    private var liftExercisesSheet: some View {
        let items = periodExerciseItems
        return NavigationStack {
            List(items) { item in
                liftExerciseRow(item)
                    .listRowBackground(Color.white.opacity(0.04))
                    .listRowSeparatorTint(Color.white.opacity(0.08))
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Color(hex: "111111").ignoresSafeArea())
            .navigationTitle("Exercises (\(items.count))")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationBackground(Color(hex: "111111"))
        .presentationDetents([.medium, .large])
    }

    private var liftPRsSheet: some View {
        let items = periodPRItems
        return NavigationStack {
            List(items) { item in
                liftPRRow(item)
                    .listRowBackground(Color.white.opacity(0.04))
                    .listRowSeparatorTint(Color.white.opacity(0.08))
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Color(hex: "111111").ignoresSafeArea())
            .navigationTitle("PRs Hit (\(items.count))")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationBackground(Color(hex: "111111"))
        .presentationDetents([.medium, .large])
    }

    private func liftSessionRow(_ w: ProgressWorkout) -> some View {
        let dur: String = {
            guard let s = w.durationSeconds, s > 0 else { return "" }
            let h = s / 3600; let m = (s % 3600) / 60
            return h > 0 ? "\(h)h \(m)m" : "\(m)m"
        }()
        let dateFmt = DateFormatter.cached(dateStyle: .medium, timeStyle: .short)
        return HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(w.displayTitle)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(statsCream)
                Text(dateFmt.string(from: w.startedAt))
                    .font(Theme.Font.micro)
                    .foregroundStyle(statsWarmGray)
            }
            Spacer()
            if !dur.isEmpty {
                Text(dur)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(statsWarmGray)
            }
        }
        .padding(.vertical, 4)
    }

    private func liftExerciseRow(_ item: ExerciseProgressItem) -> some View {
        let unit = UserPreferences.shared.weightUnit
        let wStr = unit == "kg"
            ? String(format: "%.1f kg", item.currentWeightLb * WeightConversion.kgPerLb)
            : String(format: "%.0f lb", item.currentWeightLb)
        let dateFmt = DateFormatter.cached(dateStyle: .medium)
        return HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(statsCream)
                if let d = item.lastHitDate {
                    Text(dateFmt.string(from: d))
                        .font(Theme.Font.micro).foregroundStyle(statsWarmGray)
                }
            }
            Spacer()
            Text(wStr)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(statsGreen)
        }
        .padding(.vertical, 4)
    }

    private func liftPRRow(_ item: ExerciseProgressItem) -> some View {
        let unit = UserPreferences.shared.weightUnit
        let wStr = unit == "kg"
            ? String(format: "%.1f kg", item.currentWeightLb * WeightConversion.kgPerLb)
            : String(format: "%.0f lb", item.currentWeightLb)
        let dateFmt = DateFormatter.cached(dateStyle: .medium)
        return HStack {
            HStack(spacing: 6) {
                Image(systemName: "trophy.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(statsGreen)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(statsCream)
                    if let d = item.lastHitDate {
                        Text(dateFmt.string(from: d))
                            .font(Theme.Font.micro).foregroundStyle(statsWarmGray)
                    }
                }
            }
            Spacer()
            Text(wStr)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(statsGreen)
        }
        .padding(.vertical, 4)
    }

    // MARK: Progress Tracking pill (unchanged)

    private var progressTrackingPill: some View {
        Button { showProgressTracking = true } label: {
            HStack(spacing: 10) {
                Image(systemName: "chart.line.uptrend.xyaxis")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(statsGreen)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Progress Tracking")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(statsCream)
                    Text("Muscle groups · exercises · PRs")
                        .font(Theme.Font.micro)
                        .foregroundStyle(statsWarmGray)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(statsWarmGray.opacity(0.6))
            }
            .padding(Theme.Spacing.md)
            .background {
                RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                    .fill(Color.black)
                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                        .fill(LinearGradient(colors: [statsGreen.opacity(0.13), statsGreen.opacity(0.05)],
                                             startPoint: .leading, endPoint: .trailing)))
            }
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                .stroke(statsGreen.opacity(0.25), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
    }

    private var volumeChartTitle: String {
        switch period {
        case .week:    return "DAILY VOLUME"
        case .month:   return "WEEKLY VOLUME"
        case .year:    return "MONTHLY VOLUME"
        case .overall: return "MONTHLY VOLUME (12 MONTHS)"
        }
    }

    // MARK: Volume chart (tappable bars)

    private var volumeChartCard: some View {
        let (start, end) = dateRange
        let sessions = periodSessions
        let bars: [(label: String, count: Int, barSessions: [ProgressWorkout])] = buildVolumeBars(sessions: sessions, start: start, end: end)

        return TintedMetricCard(tint: statsGreen) {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                Text(volumeChartTitle).font(Theme.Font.micro).foregroundStyle(statsWarmGray)
                if bars.isEmpty || bars.allSatisfy({ $0.count == 0 }) {
                    Text("No lifting sessions in this period.")
                        .font(Theme.Font.caption).foregroundStyle(statsWarmGray)
                        .padding(.vertical, 20)
                } else {
                    let maxVal = max(bars.map(\.count).max() ?? 1, 1)
                    HStack(alignment: .bottom, spacing: 5) {
                        ForEach(bars.indices, id: \.self) { i in
                            let h    = CGFloat(bars[i].count) / CGFloat(maxVal)
                            let isSel = selectedVolumeBarIdx == i
                            Button {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    selectedVolumeBarIdx = isSel ? nil : i
                                }
                            } label: {
                                VStack(spacing: 3) {
                                    RoundedRectangle(cornerRadius: 4)
                                        .fill(isSel ? statsGreen : (bars[i].count > 0 ? statsGreen.opacity(0.45) : statsGreen.opacity(0.10)))
                                        .frame(maxWidth: .infinity)
                                        .frame(height: max(4, 96 * h))
                                        .overlay(
                                            isSel ? RoundedRectangle(cornerRadius: 4).stroke(statsGreen, lineWidth: 1.5) : nil
                                        )
                                    Text(bars[i].label)
                                        .font(.system(size: 8))
                                        .foregroundStyle(isSel ? statsGreen : statsWarmGray.opacity(0.65))
                                        .lineLimit(1)
                                    if bars[i].count > 0 {
                                        Text("\(bars[i].count)")
                                            .font(.system(size: 7, weight: .semibold))
                                            .foregroundStyle(isSel ? statsGreen : statsGreen.opacity(0.6))
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .frame(height: 120)

                    // Expanded session list for selected bar
                    if let idx = selectedVolumeBarIdx, idx < bars.count, !bars[idx].barSessions.isEmpty {
                        barSessionExpansion(sessions: bars[idx].barSessions, label: bars[idx].label)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
            }
        }
    }

    private func barSessionExpansion(sessions: [ProgressWorkout], label: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(label) · \(sessions.count) session\(sessions.count == 1 ? "" : "s")")
                .font(Theme.Font.micro).foregroundStyle(statsWarmGray)
            ForEach(sessions) { w in
                liftSessionRow(w)
                    .padding(Theme.Spacing.sm)
                    .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
        .padding(.top, Theme.Spacing.xs)
    }

    private func buildVolumeBars(sessions: [ProgressWorkout], start: Date, end: Date) -> [(label: String, count: Int, barSessions: [ProgressWorkout])] {
        let dayFmt = DateFormatter.cached("E")
        let weekFmt = DateFormatter.cached("M/d")
        let monFmt = DateFormatter.cached("MMM")

        func bar(_ label: String, _ s: Date, _ e: Date, pool: [ProgressWorkout]) -> (String, Int, [ProgressWorkout]) {
            let ws = pool.filter { $0.startedAt >= s && $0.startedAt < e }
            return (label, ws.count, ws)
        }

        switch period {
        case .week:
            return (0..<7).map { offset in
                let day    = cal.date(byAdding: .day, value: offset, to: start) ?? start
                let dayEnd = cal.date(byAdding: .day, value: 1, to: day) ?? day
                return bar(dayFmt.string(from: day), day, dayEnd, pool: sessions)
            }
        case .month:
            var bars: [(String, Int, [ProgressWorkout])] = []
            var cursor = start
            while cursor < end {
                let wEnd = min(cal.date(byAdding: .weekOfYear, value: 1, to: cursor) ?? end, end)
                bars.append(bar(weekFmt.string(from: cursor), cursor, wEnd, pool: sessions))
                cursor = wEnd
            }
            return bars
        case .year:
            return (0..<12).map { monthOffset in
                let mStart = cal.date(byAdding: .month, value: monthOffset, to: start) ?? start
                let mEnd   = cal.date(byAdding: .month, value: 1, to: mStart) ?? mStart
                return bar(monFmt.string(from: mStart), mStart, mEnd, pool: sessions)
            }
        case .overall:
            let now = Date()
            let overallStart = cal.date(byAdding: .month, value: -11, to: cal.date(from: cal.dateComponents([.year, .month], from: now)) ?? now) ?? now
            return (0..<12).map { mOffset in
                let mStart = cal.date(byAdding: .month, value: mOffset, to: overallStart) ?? overallStart
                let mEnd   = cal.date(byAdding: .month, value: 1, to: mStart) ?? mStart
                return bar(monFmt.string(from: mStart), mStart, mEnd, pool: sessions)
            }
        }
    }

    private var analyzeButtonView: some View {
        Button { showAnalyze = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "sparkles").font(.system(size: 15))
                Text("Analyze Lifting").font(Theme.Font.headline)
            }
            .foregroundStyle(.black)
            .frame(maxWidth: .infinity)
            .padding(.vertical, Theme.Spacing.sm)
            .background(statsGreen, in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - RunningDetailScreen

struct RunningDetailScreen: View {
    let vm: ProgressViewModel
    let userId: UUID?

    @State private var period: StatsPeriod = .month
    @State private var anchor: Date = Date()
    @State private var showAnalyze = false
    @State private var showProgressTracking = false
    @State private var showRunsSheet = false
    @State private var selectedMileageBarIdx: Int? = nil

    init(vm: ProgressViewModel, userId: UUID?) {
        self.vm = vm
        self.userId = userId
    }

    private var cal: Calendar = {
        var c = Calendar.current; c.firstWeekday = 2; return c
    }()

    /// All runs deduplicated by 1-minute timestamp bucket.
    /// NOTE: Do NOT filter by runStats.distanceKm here — Atlas-linked HK runs carry Atlas UUIDs
    /// but hkRunStats is keyed by HK UUIDs, so runStats returns nil even when data exists.
    /// The mileage chart and stats use compactMap so nil-stat runs are silently skipped there.
    private var validRuns: [ProgressWorkout] {
        var seen = Set<Int>()
        return vm.workouts
            .filter { $0.workoutType == "run" }
            .sorted { $0.startedAt > $1.startedAt }
            .filter { run in
                let bucket = Int(run.startedAt.timeIntervalSince1970 / 60)
                return seen.insert(bucket).inserted
            }
    }

    private var dateRange: (start: Date, end: Date) { period.dateRange(anchor: anchor) }

    private var periodRuns: [ProgressWorkout] {
        let (start, end) = dateRange
        return validRuns.filter { $0.startedAt >= start && $0.startedAt < end }
    }

    var body: some View {
        let runs = periodRuns

        ScrollView {
            VStack(spacing: Theme.Spacing.lg) {
                StatsPeriodSelector(period: $period, anchor: $anchor, tint: statsBlue)
                runStatsRow(runs: runs)
                runProgressTrackingPill
                mileageChartCard(runs: runs)
                analyzeButtonView
                Spacer().frame(height: 60)
            }
            .padding(Theme.Spacing.md)
        }
        .background(Color.black.ignoresSafeArea())
        .navigationTitle("Running")
        .navigationBarTitleDisplayMode(.large)
        .onChange(of: period) { _, _ in selectedMileageBarIdx = nil }
        .onChange(of: anchor) { _, _ in selectedMileageBarIdx = nil }
        .sheet(isPresented: $showAnalyze) {
            DetailAnalyzeSheet(vm: vm, userId: userId, category: .running)
                .presentationDetents([.medium, .large])
                .presentationBackground(Color(hex: "111111"))
        }
        .sheet(isPresented: $showProgressTracking) {
            RunProgressTrackingScreen(vm: vm, userId: userId, allRuns: validRuns)
                .presentationBackground(Color.black)
        }
        .sheet(isPresented: $showRunsSheet) {
            runSessionsSheet
        }
    }

    // MARK: Stats row

    private func runStatsRow(runs: [ProgressWorkout]) -> some View {
        let totalMi  = runs.compactMap { vm.runStats(for: $0.id)?.distanceKm }.reduce(0, +) * 0.621371
        let totalSec = runs.compactMap { $0.durationSeconds }.reduce(0, +)

        let distStr = totalMi > 0 ? String(format: "%.1f mi", totalMi) : "--"
        let timeStr: String = {
            guard totalSec > 0 else { return "--" }
            let h = totalSec / 3600; let m = (totalSec % 3600) / 60
            return h > 0 ? "\(h)h \(m)m" : "\(m)m"
        }()

        return TintedMetricCard(tint: statsBlue) {
            HStack(spacing: 0) {
                Button { showRunsSheet = true } label: {
                    runStat(label: "Runs", value: "\(runs.count)", unit: "total", tappable: true)
                }
                .buttonStyle(.plain)
                Rectangle().fill(statsBlue.opacity(0.15)).frame(width: 0.5)
                runStat(label: "Distance", value: distStr, unit: "miles")
                Rectangle().fill(statsBlue.opacity(0.15)).frame(width: 0.5)
                runStat(label: "Time", value: timeStr, unit: "total")
            }
        }
    }

    private func runStat(label: String, value: String, unit: String, tappable: Bool = false) -> some View {
        VStack(spacing: 3) {
            Text(value).font(Theme.Font.rounded(15, weight: .bold)).foregroundStyle(statsCream)
                .minimumScaleFactor(0.6).lineLimit(1)
            Text(unit).font(.system(size: 9)).foregroundStyle(statsBlue.opacity(0.6))
            HStack(spacing: 3) {
                Text(label).font(Theme.Font.micro).foregroundStyle(statsWarmGray)
                if tappable {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(statsWarmGray.opacity(0.5))
                }
            }
        }
        .frame(maxWidth: .infinity).padding(Theme.Spacing.sm)
    }

    // MARK: Mileage chart (tappable bars)

    private func mileageChartCard(runs: [ProgressWorkout]) -> some View {
        let (start, end) = dateRange
        let bars = buildMileageBars(runs: runs, start: start, end: end)
        let maxVal = max(bars.map(\.mi).max() ?? 1, 0.1)

        return TintedMetricCard(tint: statsBlue) {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                Text(mileageChartTitle).font(Theme.Font.micro).foregroundStyle(statsWarmGray)

                if bars.isEmpty || bars.allSatisfy({ $0.mi < 0.01 }) {
                    Text("No runs in this period.")
                        .font(Theme.Font.caption).foregroundStyle(statsWarmGray).padding(.vertical, 20)
                } else {
                    HStack(alignment: .bottom, spacing: 5) {
                        ForEach(bars.indices, id: \.self) { i in
                            let h     = CGFloat(bars[i].mi / maxVal)
                            let isSel = selectedMileageBarIdx == i
                            Button {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    selectedMileageBarIdx = isSel ? nil : i
                                }
                            } label: {
                                VStack(spacing: 3) {
                                    RoundedRectangle(cornerRadius: 4)
                                        .fill(isSel ? statsBlue : (bars[i].mi > 0 ? statsBlue.opacity(0.5) : statsBlue.opacity(0.08)))
                                        .frame(maxWidth: .infinity)
                                        .frame(height: max(4, 100 * h))
                                        .overlay(
                                            isSel ? RoundedRectangle(cornerRadius: 4).stroke(statsBlue, lineWidth: 1.5) : nil
                                        )
                                    Text(bars[i].label)
                                        .font(.system(size: 8))
                                        .foregroundStyle(isSel ? statsBlue : statsWarmGray.opacity(0.65))
                                        .lineLimit(1)
                                    if bars[i].mi > 0 {
                                        Text(String(format: "%.1f", bars[i].mi))
                                            .font(.system(size: 7, weight: .semibold))
                                            .foregroundStyle(isSel ? statsBlue : statsBlue.opacity(0.7))
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .frame(height: 120)

                    // Expanded run list for selected bar
                    if let idx = selectedMileageBarIdx, idx < bars.count, !bars[idx].barRuns.isEmpty {
                        barRunExpansion(runs: bars[idx].barRuns, label: bars[idx].label)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
            }
        }
    }

    private func barRunExpansion(runs: [ProgressWorkout], label: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(label) · \(runs.count) run\(runs.count == 1 ? "" : "s")")
                .font(Theme.Font.micro).foregroundStyle(statsWarmGray)
            ForEach(runs.sorted { $0.startedAt > $1.startedAt }) { run in
                recentRunRow(run: run)
            }
        }
        .padding(.top, Theme.Spacing.xs)
    }

    private var mileageChartTitle: String {
        switch period {
        case .week:    return "DAILY MILEAGE"
        case .month:   return "WEEKLY MILEAGE"
        case .year:    return "MONTHLY MILEAGE"
        case .overall: return "MONTHLY MILEAGE (12 MONTHS)"
        }
    }

    private func buildMileageBars(runs: [ProgressWorkout], start: Date, end: Date) -> [(label: String, mi: Double, barRuns: [ProgressWorkout])] {
        let dayFmt = DateFormatter.cached("E")
        let dateFmt = DateFormatter.cached("M/d")
        let monFmt = DateFormatter.cached("MMM")

        func miFor(_ r: ProgressWorkout) -> Double {
            (vm.runStats(for: r.id)?.distanceKm ?? 0) * 0.621371
        }

        func bar(_ label: String, _ s: Date, _ e: Date, pool: [ProgressWorkout]) -> (String, Double, [ProgressWorkout]) {
            let rs = pool.filter { $0.startedAt >= s && $0.startedAt < e }
            return (label, rs.map(miFor).reduce(0, +), rs)
        }

        switch period {
        case .week:
            return (0..<7).map { offset in
                let day    = cal.date(byAdding: .day, value: offset, to: start) ?? start
                let dayEnd = cal.date(byAdding: .day, value: 1, to: day) ?? day
                return bar(dayFmt.string(from: day), day, dayEnd, pool: runs)
            }
        case .month:
            var bars: [(String, Double, [ProgressWorkout])] = []
            var cursor = start
            while cursor < end {
                let wEnd = min(cal.date(byAdding: .weekOfYear, value: 1, to: cursor) ?? end, end)
                bars.append(bar(dateFmt.string(from: cursor), cursor, wEnd, pool: runs))
                cursor = wEnd
            }
            return bars
        case .year:
            return (0..<12).map { monthOffset in
                let mStart = cal.date(byAdding: .month, value: monthOffset, to: start) ?? start
                let mEnd   = cal.date(byAdding: .month, value: 1, to: mStart) ?? mStart
                return bar(monFmt.string(from: mStart), mStart, mEnd, pool: runs)
            }
        case .overall:
            let now = Date()
            let overallStart = cal.date(byAdding: .month, value: -11, to: cal.date(from: cal.dateComponents([.year, .month], from: now)) ?? now) ?? now
            return (0..<12).map { mOffset in
                let mStart = cal.date(byAdding: .month, value: mOffset, to: overallStart) ?? overallStart
                let mEnd   = cal.date(byAdding: .month, value: 1, to: mStart) ?? mStart
                return bar(monFmt.string(from: mStart), mStart, mEnd, pool: validRuns)
            }
        }
    }

    // MARK: Recent runs list

    private func recentRunsList(runs: [ProgressWorkout]) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Text("RECENT RUNS").font(Theme.Font.micro).foregroundStyle(statsWarmGray)
            if runs.isEmpty {
                Text("No runs in this period.")
                    .font(Theme.Font.caption).foregroundStyle(statsWarmGray)
            } else {
                ForEach(runs.prefix(10)) { run in recentRunRow(run: run) }
            }
        }
    }

    @ViewBuilder
    private func recentRunRow(run: ProgressWorkout) -> some View {
        let stats  = vm.runStats(for: run.id)
        let distMi = stats.map { String(format: "%.2f mi", $0.distanceKm * 0.621371) }
        let pace   = stats?.avgPaceSecPerKm.map { paceStr($0) }
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(run.startedAt, style: .date)
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(statsCream)
                if let sub = run.subtypeLabel {
                    Text(sub).font(Theme.Font.micro).foregroundStyle(statsBlue)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                if let d = distMi { Text(d).font(Theme.Font.callout).foregroundStyle(statsCream) }
                if let p = pace   { Text(p).font(Theme.Font.micro).foregroundStyle(statsWarmGray) }
            }
        }
        .padding(Theme.Spacing.sm)
        .background {
            RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                .fill(Color.black)
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                    .fill(LinearGradient(colors: [statsBlue.opacity(0.08), statsBlue.opacity(0.03)],
                                         startPoint: .leading, endPoint: .trailing)))
        }
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
            .stroke(statsBlue.opacity(0.12), lineWidth: 0.5))
    }

    private func paceStr(_ secPerKm: Int) -> String {
        let spm = Int(Double(secPerKm) * 1.60934)
        return String(format: "%d:%02d /mi", spm / 60, spm % 60)
    }

    // MARK: Runs sheet (tappable session list)

    private var runSessionsSheet: some View {
        let runs = periodRuns
        return NavigationStack {
            List(runs) { run in
                NavigationLink {
                    let feedItem = WorkoutFeedItem(
                        id: run.id,
                        workoutType: run.workoutType,
                        workoutSubtype: run.workoutSubtype,
                        title: run.displayTitle,
                        startedAt: run.startedAt,
                        endedAt: run.endedAt,
                        durationSeconds: run.durationSeconds,
                        caloriesBurned: nil,
                        source: vm.sourceForWorkout(run.id),
                        runStats: vm.runStats(for: run.id),
                        liftStats: nil,
                        notes: nil,
                        appleHealthId: run.appleHealthId
                    )
                    if let uid = userId {
                        WorkoutDetailView(item: feedItem, userId: uid, onContextSaved: {})
                    }
                } label: {
                    runSessionRow(run)
                }
                .listRowBackground(Color.white.opacity(0.04))
                .listRowSeparatorTint(Color.white.opacity(0.08))
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Color(hex: "111111").ignoresSafeArea())
            .navigationTitle("Runs (\(runs.count))")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationBackground(Color(hex: "111111"))
        .presentationDetents([.medium, .large])
    }

    private func runSessionRow(_ run: ProgressWorkout) -> some View {
        let stats  = vm.runStats(for: run.id)
        let distMi = stats.map { String(format: "%.2f mi", $0.distanceKm * 0.621371) }
        let pace: String? = stats?.avgPaceSecPerKm.map {
            let spm = Int(Double($0) * 1.60934)
            return String(format: "%d:%02d /mi", spm / 60, spm % 60)
        }
        let dateFmt = DateFormatter.cached(dateStyle: .medium, timeStyle: .short)
        return HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(dateFmt.string(from: run.startedAt))
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(statsCream)
                if let sub = run.subtypeLabel {
                    Text(sub).font(Theme.Font.micro).foregroundStyle(statsBlue)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                if let d = distMi { Text(d).font(Theme.Font.callout).foregroundStyle(statsCream) }
                if let p = pace   { Text(p).font(Theme.Font.micro).foregroundStyle(statsWarmGray) }
            }
        }
        .padding(.vertical, 4)
    }

    private var runProgressTrackingPill: some View {
        Button { showProgressTracking = true } label: {
            HStack(spacing: 10) {
                Image(systemName: "figure.run.circle")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(statsBlue)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Progress Tracking")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(statsCream)
                    Text("Goals · run types · pace targets")
                        .font(Theme.Font.micro)
                        .foregroundStyle(statsWarmGray)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(statsWarmGray.opacity(0.6))
            }
            .padding(Theme.Spacing.md)
            .background {
                RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                    .fill(Color.black)
                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                        .fill(LinearGradient(colors: [statsBlue.opacity(0.13), statsBlue.opacity(0.05)],
                                             startPoint: .leading, endPoint: .trailing)))
            }
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                .stroke(statsBlue.opacity(0.18), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
    }

    private var analyzeButtonView: some View {
        Button { showAnalyze = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "sparkles").font(.system(size: 15))
                Text("Analyze Running").font(Theme.Font.headline)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, Theme.Spacing.sm)
            .background(statsBlue, in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - RunProgressTrackingScreen

struct RunProgressTrackingScreen: View {
    let vm: ProgressViewModel
    let userId: UUID?
    let allRuns: [ProgressWorkout]

    @Environment(\.dismiss) private var dismiss
    @State private var showGoalsHub = false
    @State private var selectedPRRun: WorkoutFeedItem? = nil

    private let cal = Calendar.current
    private let blue = Color(hex: "0A84FF")

    // Current week's runs
    private var thisWeekRuns: [ProgressWorkout] {
        var c = cal; c.firstWeekday = 2
        let now = Date()
        let wd = c.component(.weekday, from: now)
        let back = (wd - 2 + 7) % 7
        let monday = c.date(byAdding: .day, value: -back, to: c.startOfDay(for: now)) ?? now
        let nextMon = c.date(byAdding: .weekOfYear, value: 1, to: monday) ?? now
        return allRuns.filter { $0.startedAt >= monday && $0.startedAt < nextMon }
    }

    // Last 4 weeks runs
    private var last4WeeksRuns: [ProgressWorkout] {
        let cutoff = cal.date(byAdding: .weekOfYear, value: -4, to: Date()) ?? Date()
        return allRuns.filter { $0.startedAt >= cutoff }
    }

    // Runs of a specific subtype
    private func runsOfType(_ subtype: String) -> [ProgressWorkout] {
        allRuns.filter { $0.workoutSubtype == subtype }
    }

    private func distanceMi(_ run: ProgressWorkout) -> Double {
        (vm.runStats(for: run.id)?.distanceKm ?? 0) * 0.621371
    }

    private func avgPaceSec(_ runs: [ProgressWorkout]) -> Int? {
        let paces = runs.compactMap { vm.runStats(for: $0.id)?.avgPaceSecPerKm }
        guard !paces.isEmpty else { return nil }
        return paces.reduce(0, +) / paces.count
    }

    private func paceStr(_ secPerKm: Int) -> String {
        let spm = Int(Double(secPerKm) * 1.60934)
        return String(format: "%d:%02d /mi", spm / 60, spm % 60)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.Spacing.lg) {

                    // ── Weekly summary ───────────────────────────────────────
                    weeklyOverviewCard

                    // ── Goal progress cards ──────────────────────────────────
                    goalProgressSection

                    // ── Race PRs ─────────────────────────────────────────────
                    racePRsCard

                    // ── All-time best efforts ─────────────────────────────────
                    bestEffortsCard

                    // ── Run type breakdown ───────────────────────────────────
                    runTypeBreakdownCard

                    // ── Pace by run type ─────────────────────────────────────
                    paceByTypeCard

                    Spacer().frame(height: 60)
                }
                .padding(Theme.Spacing.md)
            }
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("Run Tracking")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(statsWarmGray)
                            .symbolRenderingMode(.hierarchical)
                    }
                    .buttonStyle(.plain)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { showGoalsHub = true } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "target")
                                .font(.system(size: 13, weight: .semibold))
                            Text("Goals")
                                .font(.system(size: 14, weight: .semibold))
                        }
                        .foregroundStyle(blue)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(blue.opacity(0.15), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .sheet(isPresented: $showGoalsHub) {
                RunGoalsHubSheet(vm: vm, userId: userId, allRuns: allRuns)
                    .presentationBackground(Color.black)
            }
            .sheet(item: $selectedPRRun) { item in
                if let uid = userId {
                    WorkoutDetailView(item: item, userId: uid, onContextSaved: {})
                        .presentationBackground(Theme.background)
                }
            }
        }
    }

    // MARK: - Weekly overview

    private var weeklyOverviewCard: some View {
        let weekRuns    = thisWeekRuns
        let weekMiles   = weekRuns.map(distanceMi).reduce(0, +)
        let distGoal    = vm.runningGoals[.distance]
        let goalMi      = distGoal.flatMap { $0.targetDistanceKm.map { $0 * 0.621371 } }
        let fraction    = goalMi.map { min(weekMiles / max($0, 0.1), 1.0) } ?? 0

        return TintedMetricCard(tint: blue) {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                HStack {
                    Text("THIS WEEK")
                        .font(Theme.Font.micro).foregroundStyle(statsWarmGray)
                    Spacer()
                    if let gm = goalMi {
                        Text(String(format: "Goal: %.0f mi", gm))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(blue.opacity(0.7))
                    }
                }

                HStack(alignment: .bottom, spacing: Theme.Spacing.lg) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(format: "%.1f mi", weekMiles))
                            .font(Theme.Font.rounded(26, weight: .bold))
                            .foregroundStyle(statsCream)
                        Text("\(weekRuns.count) run\(weekRuns.count == 1 ? "" : "s") this week")
                            .font(Theme.Font.micro).foregroundStyle(statsWarmGray)
                    }
                    Spacer()
                    if goalMi != nil {
                        let pct = Int(fraction * 100)
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("\(pct)%")
                                .font(Theme.Font.rounded(22, weight: .bold))
                                .foregroundStyle(fraction >= 1 ? statsGreen : blue)
                            Text("of goal").font(Theme.Font.micro).foregroundStyle(statsWarmGray)
                        }
                    }
                }

                if let goalMi {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(blue.opacity(0.15))
                                .frame(height: 6)
                            RoundedRectangle(cornerRadius: 4)
                                .fill(fraction >= 1 ?
                                      LinearGradient(colors: [statsGreen, statsGreen.opacity(0.7)],
                                                     startPoint: .leading, endPoint: .trailing) :
                                      LinearGradient(colors: [blue, blue.opacity(0.6)],
                                                     startPoint: .leading, endPoint: .trailing))
                                .frame(width: geo.size.width * CGFloat(fraction), height: 6)
                        }
                    }
                    .frame(height: 6)

                    HStack {
                        Text(String(format: "%.1f / %.0f mi", weekMiles, goalMi))
                            .font(Theme.Font.micro).foregroundStyle(statsWarmGray)
                        Spacer()
                        if fraction >= 1 {
                            Label("Goal reached!", systemImage: "checkmark.circle.fill")
                                .font(Theme.Font.micro).foregroundStyle(statsGreen)
                        } else {
                            let remaining = goalMi - weekMiles
                            Text(String(format: "%.1f mi to go", remaining))
                                .font(Theme.Font.micro).foregroundStyle(statsWarmGray)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Goal progress section

    private var goalProgressSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            HStack {
                Text("GOALS").font(Theme.Font.micro).foregroundStyle(statsWarmGray)
                Spacer()
            }

            runGoalCard(
                icon: "figure.run",
                title: "Long Run Distance",
                subtitle: "Tagged long_run",
                goal: vm.runningGoals[.distance],
                goalLabel: { g in
                    g.targetDistanceKm.map { String(format: "Goal: %.0f mi", $0 * 0.621371) }
                },
                actualLabel: {
                    let lr = runsOfType("long_run")
                    let best = lr.map(distanceMi).max() ?? 0
                    return best > 0 ? String(format: "Best: %.1f mi", best) : "No long runs yet"
                },
                fraction: {
                    guard let target = vm.runningGoals[.distance]?.targetDistanceKm else { return nil }
                    let best = runsOfType("long_run").map(distanceMi).max() ?? 0
                    return min(best / (target * 0.621371), 1.0)
                },
                editAction: { showGoalsHub = true }
            )

            runGoalCard(
                icon: "stopwatch",
                title: "Pace Goal",
                subtitle: "Target pace per mile",
                goal: vm.runningGoals[.pace],
                goalLabel: { g in
                    g.targetPaceSecPerKm.map { "Target: \(paceStr($0))" }
                },
                actualLabel: {
                    let recent = Array(allRuns.prefix(10))
                    if let avgSec = avgPaceSec(recent) {
                        return "Recent avg: \(paceStr(avgSec))"
                    }
                    return "No recent runs"
                },
                fraction: {
                    guard let target = vm.runningGoals[.pace]?.targetPaceSecPerKm,
                          let avg = avgPaceSec(Array(allRuns.prefix(10))) else { return nil }
                    return min(Double(target) / Double(max(avg, 1)), 1.0)
                },
                editAction: { showGoalsHub = true }
            )

            runGoalCard(
                icon: "clock",
                title: "Weekly Run Time",
                subtitle: "Total minutes per week",
                goal: vm.runningGoals[.duration],
                goalLabel: { g in
                    g.targetDurationSeconds.map { "Goal: \(Int($0) / 60) min/wk" }
                },
                actualLabel: {
                    let secs = thisWeekRuns.compactMap(\.durationSeconds).reduce(0, +)
                    return secs > 0 ? "\(secs / 60) min this week" : "No runs logged"
                },
                fraction: {
                    guard let target = vm.runningGoals[.duration]?.targetDurationSeconds, target > 0 else { return nil }
                    let secs = thisWeekRuns.compactMap(\.durationSeconds).reduce(0, +)
                    return min(Double(secs) / Double(target), 1.0)
                },
                editAction: { showGoalsHub = true }
            )
        }
    }

    @ViewBuilder
    private func runGoalCard(
        icon: String, title: String, subtitle: String,
        goal: RunGoal?,
        goalLabel: (RunGoal) -> String?,
        actualLabel: () -> String,
        fraction: () -> Double?,
        editAction: @escaping () -> Void
    ) -> some View {
        let frac = fraction()
        let isAchieved = frac.map { $0 >= 1.0 } ?? false

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(blue.opacity(0.9))
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(statsCream)
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(statsWarmGray.opacity(0.7))
                }
                Spacer()
                Button(action: editAction) {
                    HStack(spacing: 3) {
                        Image(systemName: goal == nil ? "plus" : "pencil")
                            .font(.system(size: 9, weight: .semibold))
                        Text(goal.flatMap(goalLabel) ?? "Set goal")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(isAchieved ? statsGreen : blue.opacity(0.8))
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background((isAchieved ? statsGreen : blue).opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
            }

            let actual = actualLabel()
            HStack {
                Text(actual)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isAchieved ? statsGreen : statsCream.opacity(0.8))
                Spacer()
                if isAchieved {
                    Label("Done", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 11)).foregroundStyle(statsGreen)
                }
            }

            if let frac {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 3).fill(blue.opacity(0.12)).frame(height: 5)
                        RoundedRectangle(cornerRadius: 3)
                            .fill(isAchieved ?
                                  LinearGradient(colors: [statsGreen, statsGreen.opacity(0.6)],
                                                 startPoint: .leading, endPoint: .trailing) :
                                  LinearGradient(colors: [blue, blue.opacity(0.55)],
                                                 startPoint: .leading, endPoint: .trailing))
                            .frame(width: geo.size.width * CGFloat(frac), height: 5)
                    }
                }
                .frame(height: 5)
            }
        }
        .padding(Theme.Spacing.md)
        .background {
            RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                .fill(Color.black)
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                    .fill(LinearGradient(colors: [blue.opacity(0.09), blue.opacity(0.03)],
                                         startPoint: .leading, endPoint: .trailing)))
        }
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
            .stroke(isAchieved ? statsGreen.opacity(0.3) : blue.opacity(0.14), lineWidth: 0.5))
    }

    // MARK: - Race PRs

    private let raceDefs: [(label: String, km: Double)] = [
        ("400m",          0.4),
        ("½ Mile",        0.804672),
        ("1K",            1.0),
        ("1 Mile",        1.60934),
        ("2 Miles",       3.21869),
        ("5K",            5.0),
        ("10K",           10.0),
        ("15K",           15.0),
        ("10 Miles",      16.0934),
        ("Half Marathon", 21.0975),
        ("Marathon",      42.195),
    ]

    /// Finds the actual fastest run for a given target distance.
    /// Only qualifies runs whose logged distance is within ±15% of the target.
    /// Returns the run and the time scaled to the exact target distance.
    private func bestPRRun(forKm target: Double) -> (run: ProgressWorkout, timeSec: Int)? {
        let lower = target * 0.85
        let upper = target * 1.20

        let candidates: [(ProgressWorkout, Int)] = allRuns.compactMap { run in
            guard let stats = vm.runStats(for: run.id),
                  stats.distanceKm >= lower,
                  stats.distanceKm <= upper,
                  let dur = run.durationSeconds, dur > 0,
                  stats.distanceKm > 0
            else { return nil }
            // Scale actual duration proportionally to the exact target distance
            let scaled = Int(Double(dur) * target / stats.distanceKm)
            return (run, scaled)
        }
        return candidates.min { $0.1 < $1.1 }
    }

    private func formatRaceTime(_ seconds: Int) -> String {
        if seconds >= 3600 {
            let h = seconds / 3600; let m = (seconds % 3600) / 60; let s = seconds % 60
            return String(format: "%d:%02d:%02d", h, m, s)
        } else {
            return String(format: "%d:%02d", seconds / 60, seconds % 60)
        }
    }

    private var racePRsCard: some View {
        struct PRResult { let label: String; let km: Double; let timeSec: Int; let run: ProgressWorkout }

        let results: [PRResult] = raceDefs.compactMap { def in
            guard let found = bestPRRun(forKm: def.km) else { return nil }
            return PRResult(label: def.label, km: def.km, timeSec: found.timeSec, run: found.run)
        }

        guard !results.isEmpty else {
            return AnyView(
                TintedMetricCard(tint: blue) {
                    VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                        HStack(spacing: 6) {
                            Image(systemName: "trophy.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(blue)
                            Text("RACE PRs").font(Theme.Font.micro).foregroundStyle(statsWarmGray)
                        }
                        Text("No qualifying runs yet. Log runs at each distance to see your PRs here.")
                            .font(Theme.Font.caption).foregroundStyle(statsWarmGray).padding(.top, 2)
                    }
                }
            )
        }

        let minSec = results.map(\.timeSec).min() ?? 1

        return AnyView(
            TintedMetricCard(tint: blue) {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    HStack(spacing: 6) {
                        Image(systemName: "trophy.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(blue)
                        Text("RACE PRs").font(Theme.Font.micro).foregroundStyle(statsWarmGray)
                        Spacer()
                        Text("Actual run times").font(.system(size: 9)).foregroundStyle(statsWarmGray.opacity(0.5))
                    }

                    ForEach(Array(results.enumerated()), id: \.offset) { idx, result in
                        VStack(spacing: 0) {
                            Button {
                                let feedItem = WorkoutFeedItem(
                                    id: result.run.id,
                                    workoutType: result.run.workoutType,
                                    workoutSubtype: result.run.workoutSubtype,
                                    title: result.run.displayTitle,
                                    startedAt: result.run.startedAt,
                                    endedAt: result.run.endedAt,
                                    durationSeconds: result.run.durationSeconds,
                                    caloriesBurned: nil,
                                    source: .atlas,
                                    runStats: vm.runStats(for: result.run.id),
                                    liftStats: nil,
                                    notes: nil,
                                    appleHealthId: result.run.appleHealthId
                                )
                                selectedPRRun = feedItem
                            } label: {
                                HStack(spacing: 10) {
                                    Text(result.label)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(statsCream)
                                        .frame(width: 100, alignment: .leading)

                                    GeometryReader { geo in
                                        let barFrac = max(0.04, Double(minSec) / Double(max(result.timeSec, 1)))
                                        ZStack(alignment: .leading) {
                                            RoundedRectangle(cornerRadius: 3).fill(blue.opacity(0.10)).frame(height: 5)
                                            RoundedRectangle(cornerRadius: 3)
                                                .fill(LinearGradient(colors: [blue.opacity(0.9), blue.opacity(0.55)],
                                                                     startPoint: .leading, endPoint: .trailing))
                                                .frame(width: geo.size.width * CGFloat(barFrac), height: 5)
                                        }
                                    }
                                    .frame(height: 5)

                                    HStack(spacing: 3) {
                                        Text(formatRaceTime(result.timeSec))
                                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                                            .foregroundStyle(statsCream)
                                            .frame(width: 68, alignment: .trailing)
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 9, weight: .medium))
                                            .foregroundStyle(statsWarmGray.opacity(0.4))
                                    }
                                }
                                .padding(.vertical, 6)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if idx < results.count - 1 {
                                Divider().background(blue.opacity(0.08))
                            }
                        }
                    }

                    Text("From actual runs within ±15% of each distance · tap to see the run")
                        .font(.system(size: 9)).foregroundStyle(statsWarmGray.opacity(0.45))
                        .padding(.top, 2)
                }
            }
        )
    }

    // MARK: - All-time best efforts

    private var bestEffortsCard: some View {
        let be = vm.runningBestEfforts()
        guard be.longestDistanceKm != nil || be.fastestPaceSecPerKm != nil || be.longestDurationSeconds != nil else {
            return AnyView(EmptyView())
        }

        func paceSecToStr(_ sec: Int) -> String {
            let spm = Int(Double(sec) * 1.60934)
            return String(format: "%d:%02d /mi", spm / 60, spm % 60)
        }

        return AnyView(
            TintedMetricCard(tint: blue) {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    HStack(spacing: 6) {
                        Image(systemName: "star.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(blue)
                        Text("ALL-TIME BEST").font(Theme.Font.micro).foregroundStyle(statsWarmGray)
                    }

                    if let km = be.longestDistanceKm {
                        bestEffortRow(
                            icon: "arrow.right.to.line",
                            label: "Longest Run",
                            value: String(format: "%.2f mi", km * 0.621371),
                            date: be.longestDistanceDate
                        )
                    }
                    if let pace = be.fastestPaceSecPerKm {
                        let distStr = be.fastestPaceDistanceKm.map { String(format: " (%.1f mi)", $0 * 0.621371) } ?? ""
                        bestEffortRow(
                            icon: "bolt.fill",
                            label: "Fastest Pace\(distStr)",
                            value: paceSecToStr(pace),
                            date: be.fastestPaceDate
                        )
                    }
                    if let secs = be.longestDurationSeconds {
                        let h = secs / 3600; let m = (secs % 3600) / 60
                        let durStr = h > 0 ? "\(h)h \(m)m" : "\(m)m"
                        bestEffortRow(
                            icon: "clock.fill",
                            label: "Longest Time",
                            value: durStr,
                            date: be.longestDurationDate
                        )
                    }
                }
            }
        )
    }

    private func bestEffortRow(icon: String, label: String, value: String, date: Date?) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(blue.opacity(0.8))
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(statsCream)
                if let d = date {
                    Text(d.ordinalString())
                        .font(.system(size: 10))
                        .foregroundStyle(statsWarmGray.opacity(0.7))
                }
            }
            Spacer()
            Text(value)
                .font(.system(size: 14, weight: .bold).monospacedDigit())
                .foregroundStyle(blue)
        }
        .padding(.vertical, 3)
    }

    // MARK: - Run type breakdown

    private var runTypeBreakdownCard: some View {
        let types: [(tag: String, label: String, icon: String)] = [
            ("long_run",     "Long Run",      "arrow.right.to.line"),
            ("easy_run",     "Easy",          "figure.walk"),
            ("tempo_run",    "Tempo",         "gauge.with.dots.needle.67percent"),
            ("interval_run", "Intervals",     "bolt.circle"),
            ("recovery_run", "Recovery",      "heart.circle"),
            ("speed_run",    "Speed",         "hare"),
            ("trail_run",    "Trail",         "mountain.2"),
            ("race_run",     "Race",          "flag.checkered"),
        ]
        let active = types.filter { t in !runsOfType(t.tag).isEmpty }
        guard !active.isEmpty else { return AnyView(EmptyView()) }

        return AnyView(
            TintedMetricCard(tint: blue) {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    Text("BY RUN TYPE").font(Theme.Font.micro).foregroundStyle(statsWarmGray)

                    ForEach(active, id: \.tag) { t in
                        let runs = runsOfType(t.tag)
                        let miles = runs.map(distanceMi).reduce(0, +)
                        let lastMi = runs.first.map(distanceMi)

                        HStack(spacing: 10) {
                            Image(systemName: t.icon)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(blue.opacity(0.8))
                                .frame(width: 16)
                            Text(t.label)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(statsCream)
                            Spacer()
                            VStack(alignment: .trailing, spacing: 1) {
                                Text("\(runs.count) run\(runs.count == 1 ? "" : "s")")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(statsCream)
                                HStack(spacing: 4) {
                                    Text(String(format: "%.1f mi total", miles))
                                        .font(.system(size: 10))
                                        .foregroundStyle(statsWarmGray)
                                    if let last = lastMi {
                                        Text("· last \(String(format: "%.1f", last)) mi")
                                            .font(.system(size: 10))
                                            .foregroundStyle(blue.opacity(0.7))
                                    }
                                }
                            }
                        }
                        .padding(.vertical, 4)

                        // If long run goal set, show progress inline
                        if t.tag == "long_run",
                           let targetKm = vm.runningGoals[.distance]?.targetDistanceKm {
                            let targetMi = targetKm * 0.621371
                            let bestMi   = runs.map(distanceMi).max() ?? 0
                            let frac     = min(bestMi / max(targetMi, 0.1), 1.0)
                            HStack(spacing: 6) {
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        RoundedRectangle(cornerRadius: 3).fill(blue.opacity(0.10)).frame(height: 4)
                                        RoundedRectangle(cornerRadius: 3)
                                            .fill(frac >= 1 ? statsGreen : blue)
                                            .frame(width: geo.size.width * CGFloat(frac), height: 4)
                                    }
                                }
                                .frame(height: 4)
                                Text(String(format: "%.0f%%", frac * 100))
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(frac >= 1 ? statsGreen : blue.opacity(0.8))
                            }
                            .padding(.bottom, 4)
                        }

                        if t.tag != active.last?.tag {
                            Divider().background(blue.opacity(0.08))
                        }
                    }
                }
            }
        )
    }

    // MARK: - Pace by run type

    private var paceByTypeCard: some View {
        let typed: [(String, String)] = [
            ("easy_run",     "Easy"),
            ("long_run",     "Long Run"),
            ("tempo_run",    "Tempo"),
            ("interval_run", "Intervals"),
            ("race_run",     "Race"),
        ]
        let active = typed.filter { avgPaceSec(runsOfType($0.0)) != nil }
        guard !active.isEmpty else { return AnyView(EmptyView()) }

        return AnyView(
            TintedMetricCard(tint: blue) {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    HStack {
                        Text("AVG PACE BY TYPE").font(Theme.Font.micro).foregroundStyle(statsWarmGray)
                        Spacer()
                        if let paceGoal = vm.runningGoals[.pace]?.targetPaceSecPerKm {
                            Text("Goal: \(paceStr(paceGoal))")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(blue.opacity(0.7))
                        }
                    }

                    // Find fastest and slowest for bar scaling
                    let paces = active.compactMap { avgPaceSec(runsOfType($0.0)) }
                    let minPace = paces.min() ?? 1
                    let maxPace = paces.max() ?? 1

                    ForEach(active, id: \.0) { tag, label in
                        if let avg = avgPaceSec(runsOfType(tag)) {
                            let goalSec = vm.runningGoals[.pace]?.targetPaceSecPerKm
                            let isAtGoal = goalSec.map { avg <= $0 } ?? false
                            let barFrac = maxPace > minPace
                                ? CGFloat(maxPace - avg) / CGFloat(maxPace - minPace)
                                : 0.85

                            HStack(spacing: 10) {
                                Text(label)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(statsWarmGray)
                                    .frame(width: 70, alignment: .leading)
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        RoundedRectangle(cornerRadius: 3).fill(blue.opacity(0.10)).frame(height: 6)
                                        RoundedRectangle(cornerRadius: 3)
                                            .fill(isAtGoal ? statsGreen : blue.opacity(0.7))
                                            .frame(width: max(geo.size.width * barFrac, 4), height: 6)
                                    }
                                }
                                .frame(height: 6)
                                Text(paceStr(avg))
                                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(isAtGoal ? statsGreen : statsCream)
                                    .frame(width: 72, alignment: .trailing)
                            }
                        }
                    }

                    if let goalSec = vm.runningGoals[.pace]?.targetPaceSecPerKm {
                        HStack(spacing: 4) {
                            Circle().fill(blue.opacity(0.5)).frame(width: 5, height: 5)
                            Text("Goal pace: \(paceStr(goalSec))")
                                .font(.system(size: 10)).foregroundStyle(statsWarmGray)
                        }
                        .padding(.top, 2)
                    }
                }
            }
        )
    }
}

// MARK: - RunGoalEditSheet

struct RunGoalEditSheet: View {
    let vm: ProgressViewModel
    let userId: UUID
    let goalType: RunGoalType

    init(vm: ProgressViewModel, userId: UUID, goalType: RunGoalType) {
        self.vm = vm
        self.userId = userId
        self.goalType = goalType
    }

    @Environment(\.dismiss) private var dismiss
    @State private var inputText: String = ""
    @State private var isSaving = false
    @FocusState private var focused: Bool

    private var blue = Color(hex: "0A84FF")

    private var isPaceType: Bool { goalType == .pace }
    private var isDistanceType: Bool {
        goalType == .distance || goalType == .monthlyDistance || goalType == .yearlyDistance
    }

    private var title: String {
        switch goalType {
        case .distance:         return "Weekly Distance"
        case .monthlyDistance:  return "Monthly Distance"
        case .yearlyDistance:   return "Yearly Distance"
        case .duration:         return "Weekly Run Time"
        case .pace:             return "Target Pace"
        }
    }
    private var unit: String {
        switch goalType {
        case .distance:         return "mi / week"
        case .monthlyDistance:  return "mi / month"
        case .yearlyDistance:   return "mi / year"
        case .duration:         return "min / week"
        case .pace:             return "min : sec  per mile"
        }
    }
    private var placeholder: String {
        switch goalType {
        case .distance:         return "e.g. 20"
        case .monthlyDistance:  return "e.g. 80"
        case .yearlyDistance:   return "e.g. 1000"
        case .duration:         return "e.g. 180"
        case .pace:             return "e.g. 9:30"
        }
    }
    private var hint: String {
        switch goalType {
        case .distance:         return "Total miles you want to run each week"
        case .monthlyDistance:  return "Total miles you want to run each month"
        case .yearlyDistance:   return "Total miles you want to run this year"
        case .duration:         return "Total minutes of running per week"
        case .pace:             return "Target average pace per mile (mm:ss)"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Text(title)
                .font(Theme.Font.headline)
                .foregroundStyle(statsCream)
                .padding(.top, 16)

            Text(hint)
                .font(Theme.Font.caption)
                .foregroundStyle(statsWarmGray)
                .multilineTextAlignment(.center)
                .padding(.top, 4)
                .padding(.horizontal, 24)

            VStack(spacing: 6) {
                TextField(placeholder, text: $inputText)
                    .keyboardType(isPaceType ? .numbersAndPunctuation : .decimalPad)
                    .multilineTextAlignment(.center)
                    .font(.system(size: 34, weight: .bold).monospacedDigit())
                    .foregroundStyle(blue)
                    .tint(blue)
                    .focused($focused)
                    .frame(height: 70)
                    .background(Color(hex: "2C2C2E"), in: RoundedRectangle(cornerRadius: 12))
                    .onChange(of: inputText) { _, new in
                        let allowed: CharacterSet = isPaceType
                            ? CharacterSet.decimalDigits.union(CharacterSet(charactersIn: ":"))
                            : CharacterSet.decimalDigits.union(CharacterSet(charactersIn: "."))
                        let filtered = new.unicodeScalars.filter { allowed.contains($0) }
                        let result = String(String.UnicodeScalarView(filtered))
                        if result != new { inputText = result }
                    }
                Text(unit)
                    .font(Theme.Font.micro)
                    .foregroundStyle(statsWarmGray)
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)

            Button {
                Task { await save() }
            } label: {
                Group {
                    if isSaving {
                        ProgressView().tint(.black)
                    } else {
                        Text("Save Goal")
                            .font(Theme.Font.headline)
                            .foregroundStyle(.black)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(blue, in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 24)
            .padding(.top, 24)
            .padding(.bottom, 20)
        }
        .task {
            let goal = vm.runningGoals[goalType]
            if isDistanceType {
                if let km = goal?.targetDistanceKm {
                    inputText = String(format: "%.0f", km * 0.621371)
                }
            } else if goalType == .duration {
                if let sec = goal?.targetDurationSeconds {
                    inputText = String(sec / 60)
                }
            } else if isPaceType {
                if let sec = goal?.targetPaceSecPerKm {
                    let spm = Int(Double(sec) * 1.60934)
                    inputText = String(format: "%d:%02d", spm / 60, spm % 60)
                }
            }
            focused = true
        }
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        let trimmed = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if isDistanceType {
            guard let mi = Double(trimmed) else { return }
            let km = mi / 0.621371
            _ = await vm.saveRunGoal(type: goalType, userId: userId,
                                     targetDistanceKm: km, targetDurationSeconds: nil,
                                     targetPaceSecPerKm: nil, paceBasis: nil, paceBasisValue: nil)
        } else if goalType == .duration {
            guard let mins = Double(trimmed) else { return }
            _ = await vm.saveRunGoal(type: .duration, userId: userId,
                                     targetDistanceKm: nil, targetDurationSeconds: Int(mins * 60),
                                     targetPaceSecPerKm: nil, paceBasis: nil, paceBasisValue: nil)
        } else if isPaceType {
            let parts = trimmed.split(separator: ":").map { Int($0) }
            guard parts.count == 2, let mm = parts[0], let ss = parts[1] else { return }
            let secPerKm = Int(Double(mm * 60 + ss) / 1.60934)
            _ = await vm.saveRunGoal(type: .pace, userId: userId,
                                     targetDistanceKm: nil, targetDurationSeconds: nil,
                                     targetPaceSecPerKm: secPerKm, paceBasis: nil, paceBasisValue: nil)
        }
        dismiss()
    }
}

// MARK: - RunGoalsHubSheet

struct RunGoalsHubSheet: View {
    let vm: ProgressViewModel
    let userId: UUID?
    let allRuns: [ProgressWorkout]

    @Environment(\.dismiss) private var dismiss
    @State private var editingGoal: RunGoalType? = nil

    private let blue  = Color(hex: "0A84FF")
    private let green = Color(hex: "30D158")
    private let cream = Color(hex: "F5F0E8")
    private let gray  = Color(hex: "A39888")
    private let cal   = Calendar.current

    // MARK: - Progress helpers

    private func milesThisPeriod(from: Date, to: Date) -> Double {
        allRuns
            .filter { $0.startedAt >= from && $0.startedAt < to }
            .compactMap { vm.runStats(for: $0.id)?.distanceKm }
            .reduce(0, +) * 0.621371
    }

    private var weeklyMiles: Double {
        var c = cal; c.firstWeekday = 2
        let now = Date()
        let wd = c.component(.weekday, from: now)
        let back = (wd - 2 + 7) % 7
        let monday = c.date(byAdding: .day, value: -back, to: c.startOfDay(for: now)) ?? now
        let sunday = c.date(byAdding: .day, value: 7, to: monday) ?? now
        return milesThisPeriod(from: monday, to: sunday)
    }

    private var monthlyMiles: Double {
        let start = cal.date(from: cal.dateComponents([.year, .month], from: Date())) ?? Date()
        let end   = cal.date(byAdding: .month, value: 1, to: start) ?? Date()
        return milesThisPeriod(from: start, to: end)
    }

    private var yearlyMiles: Double {
        let start = cal.date(from: cal.dateComponents([.year], from: Date())) ?? Date()
        let end   = cal.date(byAdding: .year, value: 1, to: start) ?? Date()
        return milesThisPeriod(from: start, to: end)
    }

    private func formattedGoalMi(_ type: RunGoalType) -> String? {
        vm.runningGoals[type]?.targetDistanceKm.map { String(format: "%.0f mi", $0 * 0.621371) }
    }

    private func formattedPaceGoal() -> String? {
        vm.runningGoals[.pace]?.targetPaceSecPerKm.map { sec -> String in
            let spm = Int(Double(sec) * 1.60934)
            return String(format: "%d:%02d /mi", spm / 60, spm % 60)
        }
    }

    private func formattedDurationGoal() -> String? {
        vm.runningGoals[.duration]?.targetDurationSeconds.map { "\($0 / 60) min/wk" }
    }

    // MARK: - Body

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    mileageSection
                    paceTimeSection
                    Spacer().frame(height: 40)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
            }
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("Run Goals")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(gray)
                            .symbolRenderingMode(.hierarchical)
                    }
                    .buttonStyle(.plain)
                }
            }
            .sheet(item: $editingGoal) { goalType in
                if let uid = userId {
                    RunGoalEditSheet(vm: vm, userId: uid, goalType: goalType)
                        .presentationDetents([.height(380)])
                        .presentationDragIndicator(.visible)
                        .presentationBackground(Color(hex: "1C1C1E"))
                }
            }
        }
    }

    // MARK: - Mileage section

    private var mileageSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("MILEAGE", systemImage: "figure.run")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(gray)

            VStack(spacing: 0) {
                goalRow(
                    icon: "calendar.badge.checkmark",
                    title: "Weekly",
                    subtitle: "miles per week",
                    goalText: formattedGoalMi(.distance),
                    currentText: String(format: "%.1f mi this week", weeklyMiles),
                    current: weeklyMiles,
                    target: vm.runningGoals[.distance]?.targetDistanceKm.map { $0 * 0.621371 },
                    type: .distance
                )
                Divider().background(blue.opacity(0.1)).padding(.horizontal, 16)
                goalRow(
                    icon: "calendar",
                    title: "Monthly",
                    subtitle: "miles per month",
                    goalText: formattedGoalMi(.monthlyDistance),
                    currentText: String(format: "%.1f mi this month", monthlyMiles),
                    current: monthlyMiles,
                    target: vm.runningGoals[.monthlyDistance]?.targetDistanceKm.map { $0 * 0.621371 },
                    type: .monthlyDistance
                )
                Divider().background(blue.opacity(0.1)).padding(.horizontal, 16)
                goalRow(
                    icon: "chart.bar.xaxis",
                    title: "Yearly",
                    subtitle: "miles per year",
                    goalText: formattedGoalMi(.yearlyDistance),
                    currentText: String(format: "%.0f mi this year", yearlyMiles),
                    current: yearlyMiles,
                    target: vm.runningGoals[.yearlyDistance]?.targetDistanceKm.map { $0 * 0.621371 },
                    type: .yearlyDistance
                )
            }
            .background {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(hex: "0A84FF").opacity(0.06))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(blue.opacity(0.14), lineWidth: 0.5))
            }
        }
    }

    // MARK: - Pace & Time section

    private var paceTimeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("PACE & TIME", systemImage: "stopwatch")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(gray)

            VStack(spacing: 0) {
                goalRow(
                    icon: "gauge.with.dots.needle.67percent",
                    title: "Target Pace",
                    subtitle: "average pace per mile",
                    goalText: formattedPaceGoal(),
                    currentText: nil,
                    current: nil,
                    target: nil,
                    type: .pace
                )
                Divider().background(blue.opacity(0.1)).padding(.horizontal, 16)
                goalRow(
                    icon: "clock",
                    title: "Weekly Time",
                    subtitle: "total minutes per week",
                    goalText: formattedDurationGoal(),
                    currentText: {
                        let secs = allRuns
                            .filter { run in
                                var c = cal; c.firstWeekday = 2
                                let now = Date()
                                let wd = c.component(.weekday, from: now)
                                let back = (wd - 2 + 7) % 7
                                let monday = c.date(byAdding: .day, value: -back, to: c.startOfDay(for: now)) ?? now
                                return run.startedAt >= monday
                            }
                            .compactMap(\.durationSeconds).reduce(0, +)
                        return secs > 0 ? "\(secs / 60) min this week" : nil
                    }(),
                    current: {
                        let secs = allRuns
                            .filter { run in
                                var c = cal; c.firstWeekday = 2
                                let now = Date()
                                let wd = c.component(.weekday, from: now)
                                let back = (wd - 2 + 7) % 7
                                let monday = c.date(byAdding: .day, value: -back, to: c.startOfDay(for: now)) ?? now
                                return run.startedAt >= monday
                            }
                            .compactMap(\.durationSeconds).reduce(0, +)
                        return secs > 0 ? Double(secs / 60) : nil
                    }(),
                    target: vm.runningGoals[.duration]?.targetDurationSeconds.map { Double($0 / 60) },
                    type: .duration
                )
            }
            .background {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(hex: "0A84FF").opacity(0.06))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(blue.opacity(0.14), lineWidth: 0.5))
            }
        }
    }

    // MARK: - Goal row

    private func goalRow(
        icon: String, title: String, subtitle: String,
        goalText: String?,
        currentText: String?,
        current: Double?,
        target: Double?,
        type: RunGoalType
    ) -> some View {
        let isSet = goalText != nil
        let frac: Double? = {
            guard let c = current, let t = target, t > 0 else { return nil }
            return min(c / t, 1.0)
        }()
        let achieved = frac.map { $0 >= 1.0 } ?? false

        return Button { editingGoal = type } label: {
            HStack(spacing: 14) {
                // Icon
                ZStack {
                    Circle()
                        .fill(blue.opacity(0.12))
                        .frame(width: 36, height: 36)
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(achieved ? green : blue)
                }

                // Title + current progress
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(cream)
                    if let ct = currentText {
                        Text(ct)
                            .font(.system(size: 11))
                            .foregroundStyle(achieved ? green : gray)
                    } else {
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(gray.opacity(0.7))
                    }
                    // Progress bar if goal is set and we have current data
                    if let frac {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(blue.opacity(0.12)).frame(height: 3)
                                Capsule()
                                    .fill(achieved ? green : blue)
                                    .frame(width: geo.size.width * CGFloat(frac), height: 3)
                            }
                        }
                        .frame(height: 3)
                        .padding(.top, 3)
                    }
                }

                Spacer()

                // Goal badge / Set button
                VStack(alignment: .trailing, spacing: 2) {
                    HStack(spacing: 4) {
                        if isSet {
                            Text(goalText!)
                                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                                .foregroundStyle(achieved ? green : cream)
                        } else {
                            Text("Set goal")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(blue)
                        }
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(gray.opacity(0.5))
                    }
                    if achieved {
                        Label("Done", systemImage: "checkmark.circle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(green)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - RecoveryDetailScreen

struct RecoveryDetailScreen: View {
    let vm: ProgressViewModel

    @State private var period: StatsPeriod = .month
    @State private var anchor: Date = Date()
    @State private var metrics: HealthMetrics? = nil
    @State private var sleepTrend: [(date: Date, value: Double)] = []
    @State private var hrvTrend:   [(date: Date, value: Double)] = []
    @State private var rhrTrend:   [(date: Date, value: Double)] = []
    @State private var isLoading  = true
    @State private var showAnalyze = false

    // Filtered to selected period
    private var periodSleep: [(date: Date, value: Double)] {
        let (start, end) = period.dateRange(anchor: anchor)
        return sleepTrend.filter { $0.date >= start && $0.date < end }
    }
    private var periodHRV: [(date: Date, value: Double)] {
        let (start, end) = period.dateRange(anchor: anchor)
        return hrvTrend.filter { $0.date >= start && $0.date < end }
    }
    private var periodRHR: [(date: Date, value: Double)] {
        let (start, end) = period.dateRange(anchor: anchor)
        return rhrTrend.filter { $0.date >= start && $0.date < end }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.Spacing.lg) {
                if isLoading {
                    ProgressView().tint(statsDeepRed).padding(.top, 60)
                } else {
                    StatsPeriodSelector(period: $period, anchor: $anchor, tint: statsDeepRed)
                    currentSummaryCard
                    sleepChartCard
                    if !periodHRV.isEmpty { hrvChartCard }
                    if !periodRHR.isEmpty { rhrChartCard }
                    analyzeButtonView
                    Spacer().frame(height: 60)
                }
            }
            .padding(Theme.Spacing.md)
        }
        .background(Color.black.ignoresSafeArea())
        .navigationTitle("Recovery")
        .navigationBarTitleDisplayMode(.large)
        .task {
            async let m  = HealthKitService.shared.fetchTodayMetrics()
            async let s  = HealthKitService.shared.fetchSleepTrend(days: 365)
            async let h  = HealthKitService.shared.fetchHRVTrend(days: 90)
            async let r  = HealthKitService.shared.fetchRHRTrend(days: 90)
            let (met, slp, hrv, rhr) = await (m, s, h, r)
            metrics = met; sleepTrend = slp; hrvTrend = hrv; rhrTrend = rhr; isLoading = false
        }
        .sheet(isPresented: $showAnalyze) {
            DetailAnalyzeSheet(vm: vm, userId: nil, category: .recovery)
                .presentationDetents([.medium, .large])
                .presentationBackground(Color(hex: "111111"))
        }
    }

    // MARK: Period average summary card

    private var currentSummaryCard: some View {
        let slp = periodSleep
        let hrv = periodHRV
        let rhr = periodRHR

        let avgSleep: String = {
            let vals = slp.map(\.value).filter { $0 > 0 }
            guard !vals.isEmpty else { return "--" }
            return String(format: "%.1f", vals.reduce(0, +) / Double(vals.count))
        }()
        let avgHRV: String = {
            let vals = hrv.map(\.value).filter { $0 > 0 }
            guard !vals.isEmpty else { return "--" }
            return String(format: "%.0f", vals.reduce(0, +) / Double(vals.count))
        }()
        let avgRHR: String = {
            let vals = rhr.map(\.value).filter { $0 > 0 }
            guard !vals.isEmpty else { return "--" }
            return String(format: "%.0f", vals.reduce(0, +) / Double(vals.count))
        }()

        let subLabel: String = {
            switch period {
            case .week: return "Weekly avg"
            case .month: return "Monthly avg"
            case .year: return "Yearly avg"
            case .overall: return "All-time avg"
            }
        }()

        return TintedMetricCard(tint: statsDeepRed) {
            VStack(spacing: 0) {
                Text(subLabel.uppercased())
                    .font(Theme.Font.micro).foregroundStyle(statsWarmGray)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Theme.Spacing.sm)
                    .padding(.top, 4)
                HStack(spacing: 0) {
                    recoveryStatCell(label: "HRV",        value: avgHRV,   unit: "ms",  tint: statsHRVPurple)
                    Rectangle().fill(statsDeepRed.opacity(0.15)).frame(width: 0.5)
                    recoveryStatCell(label: "Resting HR", value: avgRHR,   unit: "bpm", tint: statsRHRPink)
                    Rectangle().fill(statsDeepRed.opacity(0.15)).frame(width: 0.5)
                    recoveryStatCell(label: "Sleep",      value: avgSleep, unit: "hrs", tint: statsSleepCyan)
                }
            }
        }
    }

    private func recoveryStatCell(label: String, value: String, unit: String, tint: Color) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(Theme.Font.rounded(22, weight: .bold))
                .foregroundStyle(tint)
            Text(unit).font(Theme.Font.micro).foregroundStyle(tint.opacity(0.55))
            Text(label).font(Theme.Font.micro).foregroundStyle(statsWarmGray)
        }
        .frame(maxWidth: .infinity).padding(Theme.Spacing.sm)
    }

    // MARK: Sleep Chart (Swift Charts, period-aware)

    private var sleepChartCard: some View {
        // For year: aggregate daily data into monthly averages for readability
        let rawData = periodSleep
        let data: [(date: Date, value: Double)] = {
            if period == .year && !rawData.isEmpty {
                var cal = Calendar.current; cal.firstWeekday = 2
                let grouped = Dictionary(grouping: rawData) { point -> Date in
                    let comps = cal.dateComponents([.year, .month], from: point.date)
                    return cal.date(from: comps) ?? point.date
                }
                return grouped.map { month, pts in
                    let avg = pts.map(\.value).reduce(0, +) / Double(pts.count)
                    return (date: month, value: avg)
                }.sorted { $0.date < $1.date }
            }
            return rawData
        }()

        let maxVal = max(data.map(\.value).max() ?? 0, 8)
        let yTop   = maxVal * 1.15

        return TintedMetricCard(tint: statsSleepCyan) {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                HStack {
                    Text(period == .year ? "SLEEP (MONTHLY AVG)" : "SLEEP").font(Theme.Font.micro).foregroundStyle(statsWarmGray)
                    Spacer()
                    if !data.isEmpty {
                        let avg = data.map(\.value).reduce(0, +) / Double(data.count)
                        Text(String(format: "Avg %.1fh", avg))
                            .font(Theme.Font.micro).foregroundStyle(statsSleepCyan.opacity(0.8))
                    }
                }
                if data.isEmpty {
                    Text("No sleep data for this period.")
                        .font(Theme.Font.caption).foregroundStyle(statsWarmGray).padding(.vertical, 20)
                } else {
                    Chart(data, id: \.date) { point in
                        BarMark(
                            x: .value("Date", point.date, unit: period == .year ? .month : .day),
                            y: .value("Hours", point.value)
                        )
                        .foregroundStyle(
                            point.value >= 7 ? statsSleepCyan :
                            point.value >= 6 ? statsSleepCyan.opacity(0.65) :
                            statsSleepCyan.opacity(0.35)
                        )
                        .cornerRadius(3)
                        RuleMark(y: .value("Goal", 8))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4]))
                            .foregroundStyle(statsSleepCyan.opacity(0.35))
                            .annotation(position: .trailing) {
                                Text("8h").font(.system(size: 8)).foregroundStyle(statsSleepCyan.opacity(0.5))
                            }
                    }
                    .chartXAxis {
                        let stride = period == .year ? Calendar.Component.month : Calendar.Component.day
                        let count  = period == .year ? 1 : max(1, data.count / 5)
                        AxisMarks(values: .stride(by: stride, count: count)) { _ in
                            AxisValueLabel(format: period == .year
                                ? .dateTime.month(.abbreviated)
                                : .dateTime.month(.abbreviated).day())
                            .foregroundStyle(statsWarmGray.opacity(0.7))
                        }
                    }
                    .chartYAxis {
                        AxisMarks(position: .trailing, values: .stride(by: yTop <= 9 ? 2 : 3)) { value in
                            AxisGridLine().foregroundStyle(.white.opacity(0.06))
                            AxisValueLabel {
                                if let v = value.as(Double.self), v >= 0 {
                                    Text(String(format: "%.0fh", v))
                                        .font(.system(size: 8)).foregroundStyle(statsWarmGray.opacity(0.6))
                                }
                            }
                        }
                    }
                    .chartYScale(domain: 0...yTop)
                    .frame(height: 140)
                }
            }
        }
    }

    // MARK: HRV Chart (line chart)

    private var hrvChartCard: some View {
        let data = periodHRV

        return TintedMetricCard(tint: statsHRVPurple) {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                HStack {
                    Text("HRV (SDNN)").font(Theme.Font.micro).foregroundStyle(statsWarmGray)
                    Spacer()
                    if let avg = data.isEmpty ? nil : data.map(\.value).reduce(0, +) / Double(data.count) {
                        Text(String(format: "Avg %.0fms", avg))
                            .font(Theme.Font.micro).foregroundStyle(statsHRVPurple.opacity(0.8))
                    }
                }
                Chart(data, id: \.date) { point in
                    AreaMark(
                        x: .value("Date", point.date, unit: .day),
                        y: .value("HRV", point.value)
                    )
                    .foregroundStyle(
                        LinearGradient(colors: [statsHRVPurple.opacity(0.3), statsHRVPurple.opacity(0.02)],
                                       startPoint: .top, endPoint: .bottom)
                    )
                    LineMark(
                        x: .value("Date", point.date, unit: .day),
                        y: .value("HRV", point.value)
                    )
                    .foregroundStyle(statsHRVPurple)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                    PointMark(
                        x: .value("Date", point.date, unit: .day),
                        y: .value("HRV", point.value)
                    )
                    .symbolSize(16)
                    .foregroundStyle(statsHRVPurple)
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day, count: max(1, data.count / 4))) { value in
                        AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                            .foregroundStyle(statsWarmGray)
                    }
                }
                .chartYAxis {
                    AxisMarks { value in
                        AxisGridLine().foregroundStyle(.white.opacity(0.06))
                        AxisValueLabel {
                            if let v = value.as(Int.self) {
                                Text("\(v)ms").font(.system(size: 9)).foregroundStyle(statsWarmGray)
                            }
                        }
                    }
                }
                .frame(height: 120)
            }
        }
    }

    // MARK: RHR Chart (line chart)

    private var rhrChartCard: some View {
        let data = periodRHR

        return TintedMetricCard(tint: statsRHRPink) {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                HStack {
                    Text("RESTING HEART RATE").font(Theme.Font.micro).foregroundStyle(statsWarmGray)
                    Spacer()
                    if let avg = data.isEmpty ? nil : data.map(\.value).reduce(0, +) / Double(data.count) {
                        Text(String(format: "Avg %.0f bpm", avg))
                            .font(Theme.Font.micro).foregroundStyle(statsRHRPink.opacity(0.8))
                    }
                }
                Chart(data, id: \.date) { point in
                    AreaMark(
                        x: .value("Date", point.date, unit: .day),
                        y: .value("RHR", point.value)
                    )
                    .foregroundStyle(
                        LinearGradient(colors: [statsRHRPink.opacity(0.25), statsRHRPink.opacity(0.02)],
                                       startPoint: .top, endPoint: .bottom)
                    )
                    LineMark(
                        x: .value("Date", point.date, unit: .day),
                        y: .value("RHR", point.value)
                    )
                    .foregroundStyle(statsRHRPink)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day, count: max(1, data.count / 4))) { value in
                        AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                            .foregroundStyle(statsWarmGray)
                    }
                }
                .chartYAxis {
                    AxisMarks { value in
                        AxisGridLine().foregroundStyle(.white.opacity(0.06))
                        AxisValueLabel {
                            if let v = value.as(Int.self) {
                                Text("\(v)").font(.system(size: 9)).foregroundStyle(statsWarmGray)
                            }
                        }
                    }
                }
                .frame(height: 120)
            }
        }
    }

    private var analyzeButtonView: some View {
        Button { showAnalyze = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "sparkles").font(.system(size: 15))
                Text("Analyze Recovery").font(Theme.Font.headline)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, Theme.Spacing.sm)
            .background(statsDeepRed, in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - SetGoalSheet

private struct SetGoalSheet: View {
    let vm: ProgressViewModel
    let exerciseId: UUID
    let userId: UUID

    @Environment(\.dismiss) private var dismiss
    @State private var targetText = ""
    @State private var isSaving   = false
    @State private var errorMsg: String? = nil

    private var item: ExerciseProgressItem? { vm.exerciseProgressItem(exerciseId: exerciseId) }
    private var unit: String { UserPreferences.shared.weightUnit == "kg" ? "kg" : "lb" }

    var body: some View {
        NavigationStack {
            VStack(spacing: Theme.Spacing.lg) {
                if let item {
                    Text(item.name).font(Theme.Font.title2).foregroundStyle(Theme.textPrimary)
                    Text("Current best: \(unit == "kg" ? String(format: "%.1f kg", item.currentWeightLb * WeightConversion.kgPerLb) : String(format: "%.0f lb", item.currentWeightLb))")
                        .font(Theme.Font.callout).foregroundStyle(Theme.textSecondary)
                }
                HStack {
                    TextField("Target weight", text: $targetText)
                        .keyboardType(.decimalPad)
                        .font(Theme.Font.largeNumber).foregroundStyle(Theme.textPrimary)
                        .multilineTextAlignment(.center)
                    Text(unit).font(Theme.Font.headline).foregroundStyle(Theme.textSecondary)
                }
                .padding(Theme.Spacing.md)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.md))

                if let err = errorMsg {
                    Text(err).font(Theme.Font.caption).foregroundStyle(Theme.readinessRed)
                }
                Button { Task { await save() } } label: {
                    HStack {
                        if isSaving { ProgressView().tint(.black).scaleEffect(0.9) }
                        Text(isSaving ? "Saving…" : "Save Goal").font(Theme.Font.headline).foregroundStyle(.black)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, Theme.Spacing.sm)
                }
                .buttonStyle(.glassProminent)
                .tint(statsGreen)
                .disabled(targetText.isEmpty || isSaving)
                Spacer()
            }
            .padding(Theme.Spacing.md)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Set PR Goal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.tint(statsGreen)
                }
            }
        }
    }

    private func save() async {
        guard var val = Double(targetText.trimmingCharacters(in: .whitespaces)) else {
            errorMsg = "Enter a valid number"; return
        }
        if unit == "kg" { val = val / WeightConversion.kgPerLb }
        isSaving = true
        let ok = await vm.setGoal(exerciseId: exerciseId, targetWeightLb: val, userId: userId)
        isSaving = false
        if ok { dismiss() } else { errorMsg = "Could not save goal. Please try again." }
    }
}

// MARK: - CalendarSnapshotView

private struct CalendarSnapshotView: View {
    let monthLabel: String
    let workoutsByDay: [Date: [ProgressWorkout]]
    let visibleMonth: Date

    var body: some View {
        VStack(spacing: 8) {
            Text(monthLabel).font(Theme.Font.rounded(20, weight: .bold)).foregroundStyle(statsCream)
            Text("Workout calendar").font(Theme.Font.caption).foregroundStyle(statsWarmGray)
        }
        .padding(Theme.Spacing.lg)
        .background(Color.black)
    }
}
