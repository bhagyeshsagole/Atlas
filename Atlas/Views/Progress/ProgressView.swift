import SwiftUI
import Auth

/// Workouts and meals by month. Above each date, one dot for every workout, and under it one for every meal.
struct StatsView: View {
    let vm: ProgressViewModel
    @Environment(AuthViewModel.self) private var auth
    @State private var month = Calendar.current.dateInterval(of: .month, for: .now)?.start ?? .now
    @State private var day: Date? = Calendar.current.startOfDay(for: .now)
    @State private var meals = MealMonths()
    @State private var opened: WorkoutFeedItem?
    @State private var picks = false
    @State private var shared: UIImage?
    @State private var celebration: Milestone?
    private let calendar = Calendar.current

    private var userId: UUID? {
        guard case .authenticated(let user) = auth.authState else { return nil }
        return user.id
    }
    private var isNewest: Bool { month >= (calendar.dateInterval(of: .month, for: .now)?.start ?? .now) }

    var body: some View {
        let workouts = vm.workoutsByDay(inMonth: month), food = meals.days(of: month)
        AtlasPage {
            VStack(spacing: AtlasDesign.Space.related) {
                monthBar
                ActivityMonth(month: month, workouts: workouts, food: food, chosen: $day)
                    .gesture(DragGesture(minimumDistance: 28).onEnded { drag in
                        guard abs(drag.translation.width) > abs(drag.translation.height), abs(drag.translation.width) > 30 else { return }
                        step(drag.translation.width < 0 ? 1 : -1)
                    })
                problems
            }
            if let day, calendar.isDate(day, equalTo: month, toGranularity: .month) { chosenDay(day, workouts[day] ?? [], food[day] ?? []) }
            totals(workouts, food)
            rows
            year
        }
        .navigationTitle("Activity calendar").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .primaryAction) { Button("Share this month", systemImage: "square.and.arrow.up") { share(workouts, food) } } }
        .milestoneCelebration($celebration)
        .task(id: userId) {
            guard let userId else { return }
            await vm.loadIfNeeded(userId: userId)
            await vm.loadHKRunStats()
            MilestoneTracker.shared.seedWorkoutBaseline(totalWorkouts: vm.workouts.count)
            if let reached = MilestoneTracker.shared.updateStreak(weeks: WeekStreak(vm.workouts.map(\.startedAt)).weeks) { celebration = reached }
            if let earlier = calendar.date(byAdding: .month, value: -1, to: month) { await meals.load(earlier, for: userId) }
        }
        .task(id: month) {
            guard let userId else { return }
            await vm.loadMonthIfNeeded(month, userId: userId)
            await meals.load(month, for: userId)
        }
        .refreshable { await reload() }
        .onReceive(NotificationCenter.default.publisher(for: .atlasWorkoutsDidSync)) { note in
            guard let userId, (note.object as? UUID).map({ $0 == userId }) ?? true else { return }
            Task { await vm.load(userId: userId) }
        }
        .opensWorkout($opened, account: userId) { Task { await reload() } }
        .sheet(isPresented: $picks) { MonthPicker(vm: vm, month: $month).presentationDetents([.medium, .large]) }
        .sheet(isPresented: Binding { shared != nil } set: { if !$0 { shared = nil } }) { if let shared { ActivityShareSheet(items: [shared]).presentationBackground { AtlasRoom(isCalm: true) } } }
        .onChange(of: month) { day = isNewest ? calendar.startOfDay(for: .now) : nil }
    }

    private func reload() async {
        guard let userId else { return }
        await vm.load(userId: userId)
        await vm.loadHKRunStats()
        await meals.load(month, for: userId)
    }

    private func step(_ by: Int) {
        guard by < 0 || !isNewest, let next = calendar.date(byAdding: .month, value: by, to: month) else { return }
        month = next
        HapticPlayer.shared.play(.tick)
    }

    // MARK: - The month

    private var monthBar: some View {
        HStack {
            Button("Earlier month", systemImage: "chevron.backward") { step(-1) }.labelStyle(TapIcon())
            Button { picks = true } label: { Text(month.formatted(.dateTime.month(.wide).year())).font(AtlasDesign.TypeStyle.heading).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle()) }
                .accessibilityHint("Pick another month")
            Button("Later month", systemImage: "chevron.forward") { step(1) }.labelStyle(TapIcon()).disabled(isNewest).opacity(isNewest ? 0.25 : 1)
        }
        .buttonStyle(PressStyle())
    }

    @ViewBuilder private var problems: some View {
        if let userId {
            if vm.loadFailed { LoadRetry("Couldn’t load workout history.") { await vm.load(userId: userId) } }
            if vm.failedMonths.contains(month) { LoadRetry("Couldn’t load workouts for this month.") { await vm.loadMonthIfNeeded(month, userId: userId) } }
            if meals.failed.contains(month) { LoadRetry("Couldn’t load meals for this month.") { await meals.load(month, for: userId) } }
        }
    }

    // MARK: - One day

    private func chosenDay(_ day: Date, _ workouts: [ProgressWorkout], _ food: [FoodLog]) -> some View {
        let counts = vm.setCounts, sessions = workouts.sorted { $0.startedAt < $1.startedAt }
        return AtlasSection(Words.day(day)) {
            Text(sentence(sessions, food)).foregroundStyle(AtlasDesign.Ink.secondary)
            if !sessions.isEmpty {
                VStack(spacing: 0) { ForEach(sessions) { workout in TrendWorkoutRow(vm: vm, workout: workout, sets: counts[workout.id], isOneDay: true) { opened = $0 } } }
            }
            if !food.isEmpty {
                let sum = DailyNutritionSummary(food)
                Facts([.init("Energy", "\(sum.totalCalories.formatted()) kcal"), .init("Protein", "\(Words.whole(sum.totalProteinG)) g"), .init("Carbs", "\(Words.whole(sum.totalCarbsG)) g"), .init("Fat", "\(Words.whole(sum.totalFatG)) g")])
                VStack(spacing: 0) {
                    ForEach(food.sorted { ($0.loggedAtDate ?? .distantPast) < ($1.loggedAtDate ?? .distantPast) }) { meal in
                        AtlasRow(meal.description, detail: [meal.mealTypeLabel, meal.loggedAtDate.map(Words.time)].compactMap(\.self).joined(separator: ", "), value: meal.calories.map { "\($0.formatted()) kcal" })
                    }
                }
            }
        }
    }

    private func sentence(_ sessions: [ProgressWorkout], _ food: [FoodLog]) -> String {
        let minutes = sessions.map { workout in workout.durationSeconds.map { $0 / 60 } ?? workout.endedAt.map { max(Int($0.timeIntervalSince(workout.startedAt) / 60), 0) } ?? 0 }.reduce(0, +)
        let training = sessions.isEmpty ? nil : TrendWords.count(sessions.count, "workout", "workouts") + (minutes > 0 ? ", \(Words.minutes(minutes))" : "")
        let eaten = food.isEmpty ? nil : TrendWords.count(food.count, "meal", "meals")
        let all = [training, eaten].compactMap(\.self)
        return all.isEmpty ? "Nothing logged on this day." : all.joined(separator: " and ") + "."
    }

    // MARK: - Totals

    private func totals(_ workouts: [Date: [ProgressWorkout]], _ food: [Date: [FoodLog]]) -> some View {
        let all = workouts.values.joined(), kinds = Dictionary(grouping: all, by: \.workoutType).mapValues(\.count).sorted { $0.value > $1.value }, foodDays = food.values.count { !$0.isEmpty }
        return AtlasSection(isNewest ? "This month" : month.formatted(.dateTime.month(.wide))) {
            if all.isEmpty && foodDays == 0 {
                Text(vm.isLoading || meals.loading.contains(month) ? "Reading this month" : "Nothing logged in this month.").foregroundStyle(AtlasDesign.Ink.secondary)
            } else {
                Facts([.init("Workouts", all.count.formatted()), .init("Active days", workouts.values.count { !$0.isEmpty }.formatted())] + kinds.map { .init(WorkoutLook.group($0.key), $0.value.formatted()) } + [foodDays > 0 ? .init("Meal days", foodDays.formatted()) : nil])
            }
        }
    }

    private var rows: some View {
        let training = WeekStreak(vm.workouts.map(\.startedAt)).weeks, food = WeekStreak(meals.all.compactMap { $0.value.isEmpty ? nil : $0.key }).weeks
        return AtlasSection("Weeks in a row") {
            VStack(spacing: 0) {
                NavigationLink { StreakDetailScreen(vm: vm) } label: { AtlasRow("With a workout", value: TrendWords.count(training, "week", "weeks"), opens: true) }.buttonStyle(PressStyle())
                AtlasRow("With meals logged", detail: food >= meals.loaded.count * 4 && food > 0 ? "Counted over the months opened here" : nil, value: TrendWords.count(food, "week", "weeks"))
            }
        }
    }

    /// The last 12 months together, with the way into each part.
    private var year: some View {
        let from = calendar.date(byAdding: .month, value: -12, to: .now) ?? .now, all = vm.workouts.filter { $0.startedAt >= from }
        let km = RunLog.km(vm.runLog.runs.filter { $0.start >= from }), hours = all.compactMap(\.durationSeconds).reduce(0, +) / 3_600
        return AtlasSection("Last 12 months") {
            if !all.isEmpty {
                Facts([.init("Workouts", all.count.formatted()), .init("Running", km > 0 ? TrendWords.distance(km) : nil), .init("Active time", hours > 0 ? "\(hours.formatted()) h" : nil),
                       .init("Exercises", vm.exercisesById.isEmpty ? nil : vm.exercisesById.count.formatted())])
            }
            VStack(spacing: 0) {
                NavigationLink { LiftingDetailScreen(vm: vm, userId: userId) } label: { AtlasRow("Lifting", opens: true) }
                NavigationLink { RunningDetailScreen(vm: vm, userId: userId) } label: { AtlasRow("Running", opens: true) }
                NavigationLink { NutritionDetailScreen(userId: userId, vm: vm) } label: { AtlasRow("Food", opens: true) }
                NavigationLink { RecoveryDetailScreen(vm: vm, userId: userId) } label: { AtlasRow("Health trends", opens: true) }
            }
            .buttonStyle(PressStyle())
        }
    }

    // MARK: - Sharing

    private func share(_ workouts: [Date: [ProgressWorkout]], _ food: [Date: [FoodLog]]) {
        let renderer = ImageRenderer(content: MonthPoster(month: month, workouts: workouts, food: food))
        renderer.scale = 3
        shared = renderer.uiImage
    }
}

/// The meals of the months that were opened.
@Observable @MainActor
private final class MealMonths {
    private(set) var all: [Date: [FoodLog]] = [:]
    private(set) var failed: Set<Date> = []
    private(set) var loaded: Set<Date> = []
    private(set) var loading: Set<Date> = []

    func days(of month: Date) -> [Date: [FoodLog]] { all.filter { Calendar.current.isDate($0.key, equalTo: month, toGranularity: .month) } }

    func load(_ date: Date, for account: UUID) async {
        guard let month = Calendar.current.dateInterval(of: .month, for: date), loading.insert(month.start).inserted else { return }
        defer { loading.remove(month.start) }
        do {
            let logs = try await NutritionService.shared.logsByDay(from: month.start, to: month.end.addingTimeInterval(-1), userId: account)
            guard !Task.isCancelled else { return }
            all = all.filter { !month.covers($0.key) }.merging(logs) { _, new in new }
            failed.remove(month.start)
            loaded.insert(month.start)
        } catch {
            if !error.isCancellation { failed.insert(month.start) }
        }
    }
}
