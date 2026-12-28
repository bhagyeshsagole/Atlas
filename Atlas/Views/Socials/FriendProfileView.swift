import SwiftUI
import Auth

/// What a friend shares, one week at a time.
struct FriendProfileView: View {
    let friend: FriendProfile
    let friendshipId: String
    @Environment(AuthViewModel.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State private var workouts: [FriendWorkout] = []
    @State private var meals: [FriendFoodLog] = []
    @State private var nights: [FriendHealthMetric] = []
    @State private var tab = Tab.training
    @State private var sharing: FriendDetail.Sharing?
    @State private var isLoading = true
    @State private var sharingFailed = false
    @State private var failedTabs = Set<Tab>()
    @State private var isRemoving = false
    @State private var asksRemoval = false
    @State private var removalFailed = false
    @State private var notifyWorkouts = true
    @State private var notifyMeals = true

    private enum Tab: String, CaseIterable, Identifiable {
        case training, food, sleep
        var id: String { rawValue }
        var title: String { rawValue.capitalizedFirst }
    }

    private var detail: FriendDetail { FriendDetail(friend: friend.id, client: SupabaseService.shared.client) }
    private var userId: String { if case .authenticated(let user) = auth.authState { user.id.uuidString.lowercased() } else { "" } }

    /// The last seven days, today on the right.
    private var week: [Date] {
        let calendar = Calendar.current, today = calendar.startOfDay(for: .now)
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0 - 6, to: today) }
    }

    var body: some View {
        NavigationStack {
            AtlasPage {
                VStack(alignment: .leading, spacing: AtlasDesign.Space.inset) {
                    Picker("Show", selection: $tab) { ForEach(Tab.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
                    content
                }
                if removalFailed { LoadRetry("Couldn’t remove this friend.") { await remove() } }
                if let stores = AthleteSession.shared.stores, let id = UUID(uuidString: friend.id) {
                    VStack(spacing: 0) {
                        NavigationLink { FriendSummaryPage(stores: stores, person: id) } label: { AtlasRow("Compare the last 14 days", opens: true) }
                        NavigationLink { FriendActions(stores: stores, person: id) } label: { AtlasRow("Invite, nudge or manage sharing", opens: true) }
                    }
                    .buttonStyle(PressStyle())
                }
                AtlasSection("Tell me when \(friend.displayTitle)") {
                    Toggle("Finishes a workout", isOn: $notifyWorkouts).frame(minHeight: 44)
                    Toggle("Logs a meal", isOn: $notifyMeals).frame(minHeight: 44)
                }
                .onChange(of: notifyWorkouts) { saveAlerts() }.onChange(of: notifyMeals) { saveAlerts() }
                Button("Remove friend", role: .destructive) { asksRemoval = true }.buttonStyle(ChipStyle()).disabled(isRemoving)
                    .confirmationDialog("Remove this friend?", isPresented: $asksRemoval, titleVisibility: .visible) {
                        Button("Remove", role: .destructive) { Task { await remove() } }
                    } message: { Text("You stop sharing with each other. You can add this person again later.") }
            }
            .navigationTitle(friend.displayTitle).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .refreshable { await load() }
        }
        .tint(AtlasDesign.Ink.primary)
        .task { await load() }
    }

    private var isShared: Bool {
        switch tab {
        case .training: sharing?.workouts == true
        case .food: sharing?.meals == true
        case .sleep: sharing?.sleep == true
        }
    }

    private var hasRows: Bool {
        switch tab {
        case .training: !workouts.isEmpty
        case .food: !meals.isEmpty
        case .sleep: !nights.isEmpty
        }
    }

    @ViewBuilder private var content: some View {
        let failed = failedTabs.contains(tab)
        if sharingFailed || failed {
            LoadRetry(sharingFailed ? "Couldn’t check the sharing settings." : "Couldn’t load \(tab.rawValue).") { await load() }
        }
        if isLoading && !hasRows { ProgressView("Loading \(tab.rawValue)") } else if !isShared {
            if !sharingFailed { Label("You both need to share \(tab.rawValue) to see it here.", systemImage: "lock").foregroundStyle(AtlasDesign.Ink.secondary) }
        } else if hasRows || (!failed && !sharingFailed) {
            switch tab {
            case .training: training
            case .food: food
            case .sleep: sleep
            }
        }
    }

    // MARK: - Training

    private var training: some View {
        let dates = workouts.compactMap { Timestamp.date($0.started_at) }, calendar = Calendar.current
        let counts = week.map { day in dates.count { calendar.isDate($0, inSameDayAs: day) } }, total = counts.reduce(0, +)
        return Group {
            PageLead(picture: .weeks(counts, palette: Look.shared.palette), meaning: "Workouts on each of the last seven days", figure: total.formatted(), note: total == 1 ? "workout this week" : "workouts this week", sentence: friend.streak.flatMap { $0 > 1 ? "\($0) weeks in a row." : nil }, tallest: 100)
            if workouts.isEmpty { Text("No recent workouts.").foregroundStyle(AtlasDesign.Ink.secondary) }
            VStack(spacing: 0) {
                ForEach(workouts.prefix(7)) { workout in
                    NavigationLink { FriendWorkoutPage(friend: friend.id, workout: workout) } label: {
                        AtlasRow(workout.title ?? workout.workout_type.athleteTitle, detail: Timestamp.date(workout.started_at).map(WorkoutLook.when), value: workout.duration_seconds.map { Words.minutes($0 / 60) }, opens: true)
                    }
                }
            }
            .buttonStyle(PressStyle())
        }
    }

    // MARK: - Food

    private var food: some View {
        let calendar = Calendar.current
        let days = week.map { day in meals.filter { meal in Timestamp.date(meal.logged_at).map { calendar.isDate($0, inSameDayAs: day) } ?? false } }
        let energy = days.map { $0.compactMap(\.calories).reduce(0, +) }, most = Double(max(energy.max() ?? 0, 1)), logged = energy.filter { $0 > 0 }
        return Group {
            PageLead(picture: .columns(energy.map { .init($0 == 0 ? nil : Double($0) / most, .energy) }, rows: 8, thick: 3, gap: 1, palette: Look.shared.palette), meaning: "Energy on each of the last seven days",
                     figure: logged.isEmpty ? nil : Words.whole(Double(logged.reduce(0, +)) / Double(logged.count)), note: "kcal a day on average", sentence: logged.isEmpty ? "No meals in the last seven days." : nil, tallest: 110)
            VStack(spacing: 0) {
                ForEach(Array(zip(week, days)).reversed().filter { !$0.1.isEmpty }, id: \.0) { day, eaten in
                    DisclosureGroup {
                        VStack(spacing: 0) { ForEach(eaten) { meal in AtlasRow(meal.description, detail: macros(meal), value: meal.calories.map { "\($0) kcal" }) } }
                    } label: { AtlasRow(Words.day(day), detail: TrendWords.count(eaten.count, "meal", "meals"), value: "\(eaten.compactMap(\.calories).reduce(0, +).formatted()) kcal") }
                }
            }
        }
    }

    private func macros(_ meal: FriendFoodLog) -> String? {
        let parts = [meal.protein_g.map { "\(Words.whole($0)) g protein" }, meal.carbs_g.map { "\(Words.whole($0)) g carbs" }, meal.fat_g.map { "\(Words.whole($0)) g fat" }].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    // MARK: - Sleep

    private var sleep: some View {
        let shown = nights.prefix(7).filter { $0.sleep_hours != nil }, hours = shown.compactMap(\.sleep_hours)
        return Group {
            PageLead(picture: .columns(Array(shown.reversed()).map { .init(min(($0.sleep_hours ?? 0) / 10, 1), .sleep) } + Array(repeating: .init(nil, .sleep), count: 7 - shown.count), rows: 10, thick: 3, gap: 1, palette: Look.shared.palette), meaning: "Hours slept on the last nights",
                     figure: hours.isEmpty ? nil : Words.hours(hours.reduce(0, +) / Double(hours.count)), note: "a night on average", sentence: hours.isEmpty ? "No sleep readings yet." : nil, tallest: 110)
            VStack(spacing: 0) {
                ForEach(shown, id: \.date) { night in
                    AtlasRow(night.date.split(separator: "-").compactMap { Int($0) }.asDay.map(Words.day) ?? night.date, value: night.sleep_hours.map(Words.hours))
                }
            }
        }
    }

    // MARK: - Loading

    private func saveAlerts() {
        var prefs = SocialNotificationService.shared.friendPrefs(for: friend.id)
        prefs.workoutNotifications = notifyWorkouts
        prefs.mealNotifications = notifyMeals
        SocialNotificationService.shared.updateFriendPref(friendId: friend.id, prefs: prefs)
    }

    private func remove() async {
        guard !isRemoving else { return }
        isRemoving = true
        defer { isRemoving = false }
        do {
            try await SocialService.shared.removeFriend(friendshipId: friendshipId, userId: userId)
            dismiss()
        } catch { removalFailed = true }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        let prefs = SocialNotificationService.shared.friendPrefs(for: friend.id)
        (notifyWorkouts, notifyMeals) = (prefs.workoutNotifications, prefs.mealNotifications)
        do {
            let scope = try await detail.sharing()
            sharing = scope
            sharingFailed = false
            failedTabs.removeAll()
            if !scope.workouts { workouts = [] }
            if !scope.meals { meals = [] }
            if !scope.sleep { nights = [] }
            if scope.workouts { do { workouts = try await detail.workouts() } catch { failedTabs.insert(.training) } }
            if scope.meals { do { meals = try await detail.meals() } catch { failedTabs.insert(.food) } }
            if scope.sleep { do { nights = try await detail.sleep() } catch { failedTabs.insert(.sleep) } }
        } catch { if !error.isCancellation { sharingFailed = true } }
    }
}

private extension [Int] {
    var asDay: Date? { count == 3 ? Calendar.current.date(from: DateComponents(year: self[0], month: self[1], day: self[2])) : nil }
}

/// The exercises and sets of a friend's workout.
private struct FriendWorkoutPage: View {
    let friend: String
    let workout: FriendWorkout
    @State private var loaded: WorkoutDetails.Workout?
    @State private var failed = false
    @State private var isMissing = false

    var body: some View {
        AtlasPage {
            VStack(alignment: .leading, spacing: AtlasDesign.Space.hair) {
                if let seconds = workout.duration_seconds { Figure(value: Words.minutes(seconds / 60)) }
                if let date = Timestamp.date(workout.started_at) { Text(WorkoutLook.when(date)).font(.title3) }
            }
            if failed { LoadRetry("Couldn’t load the exercises.") { await load() } } else if isMissing { Text("This workout is no longer available.") } else if let loaded {
                if loaded.exercises.isEmpty { Text("No exercises recorded.").foregroundStyle(AtlasDesign.Ink.secondary) }
                ForEach(loaded.exercises) { exercise in
                    AtlasSection(exercise.name) {
                        VStack(spacing: 0) {
                            ForEach(exercise.sets) { row in
                                AtlasRow("Set \(row.set_number)" + (row.is_warmup == true ? ", warm-up" : ""), value: [row.pounds.map(load), row.reps.map { TrendWords.count($0, "rep", "reps") }].compactMap(\.self).joined(separator: ", "))
                            }
                        }
                    }
                }
            } else { ProgressView("Loading the exercises") }
        }
        .navigationTitle(workout.title ?? workout.workout_type.athleteTitle).navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load(_ pounds: Double) -> String {
        let unit = UserPreferences.shared.weightUnit
        return "\((unit == "kg" ? WeightConversion.kg(fromLb: pounds) : pounds).formatted(.number.precision(.fractionLength(0...1)))) \(unit)"
    }

    private func load() async {
        guard let id = UUID(uuidString: workout.id) else { isMissing = true; return }
        do {
            loaded = try await FriendDetail(friend: friend, client: SupabaseService.shared.client).workout(id)
            isMissing = loaded == nil
            failed = false
        } catch { if !error.isCancellation { failed = true } }
    }
}
