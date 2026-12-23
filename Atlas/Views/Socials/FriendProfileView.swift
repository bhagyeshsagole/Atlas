import SwiftUI
import Auth

struct FriendProfileView: View {

    let friend: FriendProfile
    let friendshipId: String

    @Environment(AuthViewModel.self) private var auth
    @Environment(\.dismiss) private var dismiss

    @State private var workouts: [FriendWorkout] = []
    @State private var foodLogs: [FriendFoodLog] = []
    @State private var healthMetrics: [FriendHealthMetric] = []
    @State private var isLoading = true
    @State private var selectedTab: ProfileTab = .workouts
    @State private var isRemoving = false

    @State private var expandedWorkoutId: String? = nil
    @State private var workoutSets: [String: [FriendWorkoutSet]] = [:]
    @State private var loadingWorkoutId: String? = nil
    @State private var expandedNutritionDate: String? = nil

    // Per-friend inbound notification prefs (default on) — whether *I* get
    // notified about this specific friend's workouts / meals.
    @State private var notifyWorkouts = true
    @State private var notifyMeals    = true

    @Namespace private var tabNS

    enum ProfileTab: String, CaseIterable, Identifiable {
        case workouts  = "Workouts"
        case nutrition = "Nutrition"
        case recovery  = "Recovery"
        var id: String { rawValue }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                // Blue-to-black gradient backdrop (mirrors SocialsView)
                Color.black.ignoresSafeArea()
                LinearGradient(
                    colors: [Color(hex: "1A3A5C"),
                             Color(hex: "0B1E30").opacity(0.7),
                             Color(hex: "050E18").opacity(0.4),
                             Color.black],
                    startPoint: .top, endPoint: .bottom
                )
                .ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 20) {
                        profileHeader
                        statsRow
                        notifPrefsCard
                        tabBar
                        tabContent
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 4)
                    .padding(.bottom, 40)
                }
                .scrollIndicators(.hidden)
            }
            .navigationTitle(friend.displayTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(.white)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(role: .destructive) {
                        Task { await removeFriend() }
                    } label: {
                        if isRemoving {
                            ProgressView().tint(Theme.readinessRed)
                        } else {
                            Image(systemName: "person.badge.minus")
                                .foregroundStyle(Theme.readinessRed)
                        }
                    }
                }
            }
            .task { await loadData() }
        }
    }

    // MARK: - Header

    private var profileHeader: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(Color(hex: "1E5FE0").opacity(0.25))
                    .glassEffect(.regular, in: Circle())
                Text(friend.initial)
                    .font(Theme.Font.rounded(26, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 64, height: 64)

            VStack(alignment: .leading, spacing: 4) {
                Text(friend.displayTitle)
                    .font(Theme.Font.rounded(20, weight: .bold))
                    .foregroundStyle(.white)
                if let name = friend.display_name {
                    Text(name)
                        .font(Theme.Font.callout)
                        .foregroundStyle(.white.opacity(0.55))
                }
            }
            Spacer()
        }
        .padding(.top, 8)
    }

    // MARK: - Stats row

    private var statsRow: some View {
        HStack(spacing: 10) {
            statCard(label: "Streak",
                     value: currentStreak > 0 ? "\(currentStreak)d 🔥" : "0d",
                     color: Theme.accent)
            statCard(label: "Last Sleep", value: lastNightSleep, color: Theme.metricSleep)
            statCard(label: "Today Cal",  value: todayCalories,  color: Theme.metricHRV)
        }
    }

    // MARK: - Per-friend notification prefs

    private var notifPrefsCard: some View {
        VStack(spacing: 0) {
            notifPrefRow(
                icon: "dumbbell.fill",
                title: "Notify me about their workouts",
                isOn: $notifyWorkouts
            )
            Divider().overlay(.white.opacity(0.1)).padding(.leading, 46)
            notifPrefRow(
                icon: "fork.knife",
                title: "Notify me about their meals",
                isOn: $notifyMeals
            )
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func notifPrefRow(icon: String, title: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14))
                .foregroundStyle(Theme.metricSleep)
                .frame(width: 22)
            Text(title)
                .font(Theme.Font.rounded(14, weight: .medium))
                .foregroundStyle(.white)
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .tint(Color(hex: "1E5FE0"))
                .onChange(of: isOn.wrappedValue) { _, _ in saveNotifPrefs() }
        }
        .padding(.vertical, 12)
    }

    private func saveNotifPrefs() {
        var prefs = SocialNotificationService.shared.friendPrefs(for: friend.id)
        prefs.workoutNotifications = notifyWorkouts
        prefs.mealNotifications    = notifyMeals
        SocialNotificationService.shared.updateFriendPref(friendId: friend.id, prefs: prefs)
    }

    private func statCard(label: String, value: String, color: Color) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(Theme.Font.rounded(17, weight: .bold))
                .foregroundStyle(color)
                .minimumScaleFactor(0.7)
                .lineLimit(1)
            Text(label)
                .font(Theme.Font.micro)
                .foregroundStyle(.white.opacity(0.55))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - Computed stats

    private var currentStreak: Int {
        let cal = Calendar.current
        let df  = ISO8601DateFormatter()
        let today = cal.startOfDay(for: Date())
        let workoutDays = Set(workouts.compactMap { df.date(from: $0.started_at) }
            .map { cal.startOfDay(for: $0) })
        var streak = 0
        var check  = workoutDays.contains(today)
            ? today
            : (cal.date(byAdding: .day, value: -1, to: today) ?? today)
        while workoutDays.contains(check) {
            streak += 1
            check = cal.date(byAdding: .day, value: -1, to: check) ?? check
        }
        return streak
    }

    private var lastNightSleep: String {
        healthMetrics.first?.sleep_hours.map { String(format: "%.1fh", $0) } ?? "--"
    }

    private var todayCalories: String {
        let df = DateFormatter.cached("yyyy-MM-dd")
        let today = df.string(from: Date())
        let total = foodLogs.filter { $0.logged_at.hasPrefix(today) }
            .compactMap(\.calories).reduce(0, +)
        return total > 0 ? "\(total)" : "--"
    }

    // MARK: - Tab bar (sliding pill, like NutritionDashboardView)

    private var tabBar: some View {
        HStack(spacing: 4) {
            ForEach(ProfileTab.allCases) { t in
                let on = selectedTab == t
                Button {
                    withAnimation(.snappy(duration: 0.25)) { selectedTab = t }
                    Haptics.selection()
                } label: {
                    Text(t.rawValue)
                        .font(Theme.Font.rounded(15, weight: .semibold))
                        .foregroundStyle(on ? Color(hex: "1E5FE0") : .white.opacity(0.8))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background {
                            if on {
                                Capsule().fill(.white)
                                    .matchedGeometryEffect(id: "friendTabPill", in: tabNS)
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

    // MARK: - Tab content

    @ViewBuilder
    private var tabContent: some View {
        if isLoading {
            ProgressView().tint(.white).padding(.top, 40)
        } else {
            switch selectedTab {
            case .workouts:   workoutsTab
            case .nutrition:  nutritionTab
            case .recovery:   recoveryTab
            }
        }
    }

    // MARK: - Workouts tab (expandable rows)

    private var workoutsTab: some View {
        VStack(spacing: 10) {
            sectionLabel("Recent Workouts")
            if workouts.isEmpty {
                emptyState("No recent workouts")
            } else {
                ForEach(workouts.prefix(7)) { w in workoutRow(w) }
            }
        }
    }

    private func workoutRow(_ w: FriendWorkout) -> some View {
        let expanded = expandedWorkoutId == w.id
        return VStack(spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    if expanded {
                        expandedWorkoutId = nil
                    } else {
                        expandedWorkoutId = w.id
                        if workoutSets[w.id] == nil {
                            Task { await loadWorkoutSets(w.id) }
                        }
                    }
                }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: workoutIcon(w.workout_type))
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.metricSleep)
                        .frame(width: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(w.title ?? w.workout_type.capitalized)
                            .font(Theme.Font.rounded(15, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(relativeDate(w.started_at))
                            .font(Theme.Font.micro)
                            .foregroundStyle(.white.opacity(0.5))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Spacer(minLength: 8)
                    if let dur = w.duration_seconds {
                        Text(formatDuration(dur))
                            .font(Theme.Font.micro)
                            .foregroundStyle(.white.opacity(0.5))
                    }
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.4))
                }
                .padding(14)
            }
            .buttonStyle(.plain)

            if expanded {
                Divider().overlay(.white.opacity(0.1))
                workoutDetailContent(w.id)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 14)
            }
        }
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    @ViewBuilder
    private func workoutDetailContent(_ workoutId: String) -> some View {
        if loadingWorkoutId == workoutId {
            HStack { Spacer(); ProgressView().tint(.white); Spacer() }.padding(.vertical, 12)
        } else if let sets = workoutSets[workoutId], !sets.isEmpty {
            let grouped = Dictionary(grouping: sets, by: \.exercise_name)
            let orderedKeys = sets.map(\.exercise_name).uniqued()
            VStack(alignment: .leading, spacing: 10) {
                ForEach(orderedKeys, id: \.self) { name in
                    if let exSets = grouped[name] {
                        exerciseDetailBlock(name: name, sets: exSets)
                    }
                }
            }
            .padding(.top, 10)
        } else {
            Text("No data available")
                .font(Theme.Font.micro)
                .foregroundStyle(.white.opacity(0.4))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
        }
    }

    private func exerciseDetailBlock(name: String, sets: [FriendWorkoutSet]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name)
                .font(Theme.Font.rounded(13, weight: .semibold))
                .foregroundStyle(.white)
            ForEach(sets) { s in
                HStack(spacing: 8) {
                    if s.is_warmup {
                        Text("W")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Theme.readinessYellow)
                            .padding(3)
                            .background(Theme.readinessYellow.opacity(0.15), in: Circle())
                    } else {
                        Text("Set \(s.set_number)")
                            .font(Theme.Font.micro)
                            .foregroundStyle(.white.opacity(0.5))
                            .frame(width: 36, alignment: .leading)
                    }
                    if let lb = s.weight_lb {
                        Text(lb.truncatingRemainder(dividingBy: 1) == 0
                             ? "\(Int(lb)) lb" : String(format: "%.1f lb", lb))
                        .font(Theme.Font.micro).fontWeight(.semibold).foregroundStyle(Theme.accent)
                    }
                    if let r = s.reps {
                        Text("× \(r) reps").font(Theme.Font.micro).foregroundStyle(.white.opacity(0.5))
                    }
                    if s.weight_lb == nil && s.reps == nil {
                        Text("—").font(Theme.Font.micro).foregroundStyle(.white.opacity(0.5))
                    }
                    Spacer()
                }
            }
        }
        .padding(12)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(.white.opacity(0.08), lineWidth: 0.5)
        )
    }

    // MARK: - Nutrition tab (7 days, expandable)

    private var nutritionTab: some View {
        VStack(spacing: 10) {
            sectionLabel("Last 7 Days")
            ForEach(last7Days(), id: \.self) { date in
                nutritionDayRow(date: date)
            }
        }
    }

    private func nutritionDayRow(date: String) -> some View {
        let logs     = logsByDate[date] ?? []
        let totalCal = logs.compactMap(\.calories).reduce(0, +)
        let expanded = expandedNutritionDate == date
        return VStack(spacing: 0) {
            Button {
                guard !logs.isEmpty else { return }
                withAnimation(.easeInOut(duration: 0.2)) {
                    expandedNutritionDate = expanded ? nil : date
                }
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(formatNutritionDate(date))
                            .font(Theme.Font.rounded(15, weight: .semibold))
                            .foregroundStyle(logs.isEmpty ? .white.opacity(0.4) : .white)
                        if !logs.isEmpty {
                            Text("\(logs.count) meal\(logs.count == 1 ? "" : "s")")
                                .font(Theme.Font.micro)
                                .foregroundStyle(.white.opacity(0.5))
                        }
                    }
                    Spacer()
                    if totalCal > 0 {
                        HStack(spacing: 3) {
                            Text("\(totalCal)")
                                .font(Theme.Font.rounded(15, weight: .bold))
                                .foregroundStyle(Color(hex: "8FC0FF"))
                            Text("kcal")
                                .font(Theme.Font.micro)
                                .foregroundStyle(.white.opacity(0.5))
                        }
                    } else {
                        Text("—")
                            .font(Theme.Font.micro)
                            .foregroundStyle(.white.opacity(0.35))
                    }
                    if !logs.isEmpty {
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.4))
                    }
                }
                .padding(14)
            }
            .buttonStyle(.plain)
            .disabled(logs.isEmpty)

            if expanded {
                Divider().overlay(.white.opacity(0.1))
                VStack(spacing: 0) {
                    ForEach(logs) { log in
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: mealIcon(log.meal_type))
                                .font(.system(size: 13))
                                .foregroundStyle(Color(hex: "8FC0FF"))
                                .frame(width: 22)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(log.description)
                                    .font(Theme.Font.rounded(13, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .fixedSize(horizontal: false, vertical: true)
                                macroLine(log)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        if log.id != logs.last?.id {
                            Divider().overlay(.white.opacity(0.07)).padding(.leading, 48)
                        }
                    }
                }
                .padding(.bottom, 6)
            }
        }
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func macroLine(_ log: FriendFoodLog) -> some View {
        let parts: [String] = [
            log.calories.map { "\($0) kcal" },
            log.protein_g.map  { String(format: "P %.0fg",  $0) },
            log.carbs_g.map    { String(format: "C %.0fg",  $0) },
            log.fat_g.map      { String(format: "F %.0fg",  $0) }
        ].compactMap { $0 }
        return Text(parts.joined(separator: " · "))
            .font(Theme.Font.micro)
            .foregroundStyle(.white.opacity(0.5))
    }

    private var logsByDate: [String: [FriendFoodLog]] {
        let shortDf = DateFormatter.cached("yyyy-MM-dd")
        let isoDf   = ISO8601DateFormatter()
        return Dictionary(grouping: foodLogs) { log in
            if let d = isoDf.date(from: log.logged_at) { return shortDf.string(from: d) }
            return String(log.logged_at.prefix(10))
        }
    }

    private func last7Days() -> [String] {
        let df = DateFormatter.cached("yyyy-MM-dd")
        return (0..<7).compactMap { i in
            Calendar.current.date(byAdding: .day, value: -i, to: Date()).map { df.string(from: $0) }
        }
    }

    // MARK: - Recovery tab

    private var recoveryTab: some View {
        VStack(spacing: 10) {
            sectionLabel("Last 7 Days")
            if healthMetrics.isEmpty {
                emptyState("No health data available")
            } else {
                ForEach(healthMetrics.prefix(7), id: \.date) { m in healthRow(m) }
            }
        }
    }

    private func healthRow(_ m: FriendHealthMetric) -> some View {
        HStack(spacing: 12) {
            Text(shortDate(m.date))
                .font(Theme.Font.rounded(13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.5))
                .frame(width: 48, alignment: .leading)
            Spacer()
            if let s = m.sleep_hours {
                metricPill("\(String(format: "%.1f", s))h", icon: "moon.fill", color: Theme.metricSleep)
            }
            if let h = m.hrv_ms {
                metricPill("\(Int(h))ms", icon: "waveform.path.ecg", color: Theme.metricHRV)
            }
            if let r = m.resting_heart_rate {
                metricPill("\(Int(r))bpm", icon: "heart.fill", color: Theme.metricRHR)
            }
        }
        .padding(14)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func metricPill(_ value: String, icon: String, color: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon).font(.system(size: 9)).foregroundStyle(color)
            Text(value).font(Theme.Font.micro).foregroundStyle(.white)
        }
        .padding(.horizontal, 7).padding(.vertical, 4)
        .background(color.opacity(0.12), in: Capsule())
        .overlay(Capsule().stroke(color.opacity(0.25), lineWidth: 0.5))
    }

    // MARK: - Shared helpers

    private func sectionLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .bold, design: .rounded))
            .foregroundStyle(.white.opacity(0.45))
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func emptyState(_ text: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "tray")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.white.opacity(0.35))
            Text(text)
                .font(Theme.Font.callout)
                .foregroundStyle(.white.opacity(0.45))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    // MARK: - Actions

    private func removeFriend() async {
        isRemoving = true
        try? await SocialService.shared.removeFriend(friendshipId: friendshipId, userId: userId)
        dismiss()
    }

    private var userId: String {
        guard case .authenticated(let user) = auth.authState else { return "" }
        return user.id.uuidString.lowercased()
    }

    // MARK: - Data loading

    @MainActor
    private func loadData() async {
        isLoading = true
        let prefs = SocialNotificationService.shared.friendPrefs(for: friend.id)
        notifyWorkouts = prefs.workoutNotifications
        notifyMeals    = prefs.mealNotifications
        async let w = SocialService.shared.fetchFriendWorkouts(friendId: friend.id)
        async let f = SocialService.shared.fetchFriendFoodLogs(friendId: friend.id)
        async let h = SocialService.shared.fetchFriendHealthMetrics(friendId: friend.id)
        let (fetchedWorkouts, fetchedFoodLogs, fetchedMetrics) = await (w, f, h)
        workouts      = fetchedWorkouts
        foodLogs      = fetchedFoodLogs
        healthMetrics = fetchedMetrics
        isLoading = false
    }

    private func loadWorkoutSets(_ workoutId: String) async {
        loadingWorkoutId = workoutId
        workoutSets[workoutId] = await SocialService.shared.fetchWorkoutDetail(workoutId: workoutId)
        loadingWorkoutId = nil
    }

    // MARK: - Formatting

    private func workoutIcon(_ type: String) -> String {
        switch type {
        case "run": return "figure.run"
        case "swim": return "figure.pool.swim"
        default: return "dumbbell.fill"
        }
    }

    private func mealIcon(_ type: String) -> String {
        switch type {
        case "breakfast":    return "sunrise.fill"
        case "lunch":        return "sun.max.fill"
        case "dinner":       return "moon.fill"
        case "pre_workout":  return "bolt.fill"
        case "post_workout": return "checkmark.circle.fill"
        default:             return "fork.knife"
        }
    }

    private func relativeDate(_ iso: String) -> String {
        guard let date = ISO8601DateFormatter().date(from: iso) else { return "" }
        let diff = Date().timeIntervalSince(date)
        if diff < 3600  { return "Just now" }
        if diff < 86400 { return "\(Int(diff / 3600))h ago" }
        return "\(Int(diff / 86400))d ago"
    }

    private func formatNutritionDate(_ dateStr: String) -> String {
        let df = DateFormatter.cached("yyyy-MM-dd")
        guard let d = df.date(from: dateStr) else { return dateStr }
        let today     = df.string(from: Date())
        let yesterday = df.string(from: Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date())
        if dateStr == today     { return "Today" }
        if dateStr == yesterday { return "Yesterday" }
        let out = DateFormatter.cached("EEE, MMM d")
        return out.string(from: d)
    }

    private func shortDate(_ iso: String) -> String {
        let f = DateFormatter.cached("yyyy-MM-dd")
        guard let d = f.date(from: iso) else { return iso }
        let out = DateFormatter.cached("MMM d")
        return out.string(from: d)
    }

    private func formatDuration(_ seconds: Int) -> String {
        let h = seconds / 3600; let m = (seconds % 3600) / 60
        return h > 0 ? "\(h)h \(m)m" : "\(m)m"
    }
}

// MARK: - Array unique helper

private extension Array where Element: Hashable {
    func uniqued() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}
