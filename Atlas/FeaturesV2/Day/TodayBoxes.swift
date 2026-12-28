import SwiftUI

/// The four boxes under the pentagon: start, look back, eat, and where the week stands. Each one opens the page behind it.
struct TodayBoxes: View {
    let stores: AthleteStores
    var isTraining = false
    let start: () -> Void
    @Environment(\.dynamicTypeSize) private var type

    private var canEdit: Bool { stores.sharing.scope.canEdit }

    var body: some View {
        SquareGrid(columns: type.isAccessibilitySize ? 1 : 2, tall: type.isAccessibilitySize ? 0.4 : 1) {
            if canEdit {
                Button(action: start) { StartBox(isTraining: isTraining) }.accessibilityIdentifier("today.start")
            }
            NavigationLink { RecentSessions(stores: stores) } label: { RecentBox(stores: stores) }.accessibilityIdentifier("today.recent")
            if stores.preferences.current.tracksFood {
                NavigationLink { DayMeals(stores: stores) } label: { MealsBox(stores: stores) }.accessibilityIdentifier("today.food")
            }
            NavigationLink { TrainingWeek(stores: stores) } label: { WeekBox(stores: stores) }.accessibilityIdentifier("today.week")
        }
        .buttonStyle(PressStyle())
    }
}

/// A picture at the top of a box, and one value with its note at the bottom.
private struct BoxContent: View {
    var picture: DotPicture?
    let value: String
    var note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let picture {
                DotPicture.still(picture).frame(maxWidth: .infinity, maxHeight: 54, alignment: .leading).padding(.top, 4).accessibilityHidden(true)
            }
            Spacer(minLength: 6)
            Text(value).font(.body.weight(.medium).monospacedDigit()).lineLimit(2)
            if let note { Text(note).font(.footnote.monospacedDigit()).foregroundStyle(AtlasDesign.Ink.secondary).lineLimit(2) }
        }
    }
}

private struct StartBox: View {
    let isTraining: Bool
    @Environment(WorkoutSessionManager.self) private var workout: WorkoutSessionManager?

    var body: some View {
        SquareBox(isTraining ? "Training now" : "Start a workout", symbol: "dumbbell", role: .training) {
            VStack(alignment: .leading, spacing: 2) {
                Spacer(minLength: 6)
                HStack(alignment: .bottom, spacing: 8) {
                    Text(isTraining ? workout?.activeLogger?.sessionName ?? "Climbing" : "Empty, planned or a routine")
                        .font(isTraining ? .body.weight(.medium) : .footnote).foregroundStyle(isTraining ? AtlasDesign.Ink.primary : AtlasDesign.Ink.secondary).lineLimit(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "play.fill").font(.title3).foregroundStyle(AtlasDesign.Ink.onColor)
                        .frame(width: 52, height: 52).background(DotRole.training.fill, in: Circle()).accessibilityHidden(true)
                }
            }
        }
    }
}

private struct RecentBox: View {
    let stores: AthleteStores

    var body: some View {
        let log = stores.history.current, last = log.workouts.last
        SquareBox("Recent sessions", symbol: "clock.arrow.circlepath", role: .training) {
            if let last {
                BoxContent(picture: .session(last, in: log, palette: Look.shared.palette), value: last.name, note: ([Words.day(last.startedAt)] + (WorkoutLook.length(last.seconds.map { Int($0) }).map { [$0] } ?? [])).joined(separator: ", "))
            } else {
                BoxContent(picture: .minutes(0, palette: Look.shared.palette), value: "None yet", note: "Your workouts appear here")
            }
        }
    }
}

private struct MealsBox: View {
    let stores: AthleteStores

    var body: some View {
        let day = FoodDay(stores)
        SquareBox("Meals", symbol: "fork.knife", role: .energy) {
            BoxContent(picture: day.picture, value: day.meals.isEmpty ? "No meals yet" : "\(day.kcal.formatted()) kcal",
                       note: day.meals.isEmpty ? day.target.map { "\($0.formatted()) kcal is your target" } : day.target.map { $0 > day.kcal ? "\(($0 - day.kcal).formatted()) left today" : "Target of \($0.formatted()) reached" } ?? "\(day.meals.count) \(day.meals.count == 1 ? "meal" : "meals")")
        }
    }
}

private struct WeekBox: View {
    let stores: AthleteStores

    var body: some View {
        let week = TrainedDays(stores)
        SquareBox("This week", symbol: "calendar", role: .training) {
            BoxContent(picture: week.picture, value: week.target > 0 ? "\(min(week.done, week.target)) of \(week.target) sessions" : week.sessions == 0 ? "No session yet" : "\(week.sessions) \(week.sessions == 1 ? "session" : "sessions")",
                       note: week.minutes > 0 ? "\(Words.minutes(week.minutes)) of training" : "Since \(week.start.formatted(.dateTime.weekday(.wide)))")
        }
    }
}

/// The week from its first day: how long each day's training was, and how much of the weekly targets is done.
@MainActor struct TrainedDays {
    let start: Date
    let days: [Int]
    let sessions: Int
    let done: Int
    let target: Int
    var minutes: Int { days.reduce(0, +) }

    init(_ stores: AthleteStores, now: Date = .now, calendar: Calendar = .current) {
        let week = TrainingPeriod(length: .week, anchor: now, calendar: calendar).interval(now: now)
        start = calendar.startOfDay(for: week.start)
        var days = [Int](repeating: 0, count: 7), sessions = 0
        for workout in stores.history.current.workouts.suffix(60) where week.covers(workout.startedAt) {
            guard let day = calendar.dateComponents([.day], from: calendar.startOfDay(for: week.start), to: calendar.startOfDay(for: workout.startedAt)).day, days.indices.contains(day) else { continue }
            days[day] += max(Int((workout.seconds ?? 0) / 60), 1)
            sessions += 1
        }
        (self.days, self.sessions) = (days, sessions)
        let targets = stores.standing.goals.filter { if case .sessions = $0.kind { true } else { false } }
        // More runs than planned don't make up for a missing lift.
        done = targets.map { min(Int($0.current ?? 0), Int($0.target)) }.reduce(0, +)
        target = targets.map { Int($0.target) }.reduce(0, +)
    }

    var picture: DotPicture {
        let most = Double(max(days.max() ?? 0, 90))
        return .columns(days.map { .init($0 == 0 ? nil : Double($0) / most, .training) }, rows: 6, thick: 2, gap: 1, palette: Look.shared.palette)
    }
}

/// Today's meals against the targets.
@MainActor struct FoodDay {
    let meals: [MealMemory.Item]
    let target: Int?, proteinTarget: Int?
    var kcal: Int { meals.compactMap(\.kcal).reduce(0, +) }
    var protein: Double { meals.compactMap(\.proteinG).reduce(0, +) }

    init(_ stores: AthleteStores) {
        meals = stores.fuel.meals.filter { Calendar.current.isDateInToday($0.date) }.sorted { $0.date < $1.date }
        let shape = stores.days.today.value
        target = shape?[.energy]?.target.map { Int($0.rounded()) }
        proteinTarget = shape?[.protein]?.target.map { Int($0.rounded()) }
    }

    var picture: DotPicture {
        .meals(meals.map { $0.kcal ?? 0 }, target: target, protein: meals.map { $0.proteinG ?? 0 }, proteinTarget: proteinTarget, palette: Look.shared.palette)
    }
}

extension Tables.WorkoutRow {
    /// Its own title, or what kind of training it was.
    var name: String { title.flatMap { $0.trimmed.isEmpty ? nil : $0 } ?? (workoutType == "lift" ? "Lifting" : workoutType.athleteTitle) }
}

extension DotPicture {
    /// A lift by its sets and reps, a climb by its tries, a run by its distance, and everything else by its minutes.
    @MainActor static func session(_ workout: Tables.WorkoutRow, in log: History, palette: DotPalette) -> DotPicture {
        let sets = log.sets.filter { $0.workout == workout.id }
        if !sets.isEmpty {
            var order: [UUID] = [], groups: [UUID: [(reps: Int, isWarmup: Bool)]] = [:]
            for set in sets {
                if groups[set.exercise] == nil { order.append(set.exercise) }
                groups[set.exercise, default: []].append((set.reps, set.kind == .warmup))
            }
            return .lift(order.compactMap { groups[$0] }, palette: palette)
        }
        if let run = log.runs.last(where: { $0.id == workout.id }) { return .distance(TrendWords.units(run.meters / 1_000), palette: palette) }
        return .minutes(Int((workout.seconds ?? 0) / 60), palette: palette)
    }
}

/// The last workouts, newest first. Each opens its summary, and the whole history is one tap away.
struct RecentSessions: View {
    let stores: AthleteStores
    @State private var feed = WorkoutFeedService.shared
    @Environment(\.atlasPreviewMode) private var isPreview

    var body: some View {
        let log = stores.history.current, rows = Array(log.workouts.suffix(12).reversed())
        AtlasPage {
            if let last = rows.first {
                PageLead(picture: .session(last, in: log, palette: Look.shared.palette), meaning: "The last session in dots", sentence: "Your last session was \(last.name), \(WorkoutLook.when(last.startedAt).lowercasedFirst).", tallest: 130)
                let start = TrainedDays(stores).start, recent = rows.filter { $0.startedAt >= start }, earlier = rows.filter { $0.startedAt < start }
                if !recent.isEmpty { AtlasBox("This week") { list(recent, isThisWeek: true) } }
                if !earlier.isEmpty { AtlasBox("Earlier") { list(earlier) } }
                NavigationLink(value: AppShell.Page.history) { Text("All workouts") }.buttonStyle(AtlasActionStyle(emphasis: .secondary)).accessibilityIdentifier("recent.all")
            } else if case .failed = stores.history.state {
                LoadRetry("Couldn’t load your workouts.") { await stores.history.load(force: true) }
            } else {
                EmptyPicture(picture: .minutes(0, palette: Look.shared.palette), sentence: "Your workouts appear here after the first one.", action: "Start a workout") { AppDeepLinkRouter.shared.go(to: .open(.startWorkout(type: "lift"))) }
            }
        }
        .navigationTitle("Recent sessions").navigationBarTitleDisplayMode(.inline)
        .task { if !isPreview { await feed.loadFeedIfNeeded(userId: stores.account) } }
    }

    private func list(_ rows: [Tables.WorkoutRow], isThisWeek: Bool = false) -> some View {
        RowStack {
            ForEach(rows, id: \.id) { row in
                NavigationLink { page(row) } label: { WorkoutLine(type: row.workoutType, title: row.name, detail: isThisWeek ? WorkoutLook.whenThisWeek(row.startedAt) : WorkoutLook.when(row.startedAt), value: WorkoutLook.length(row.seconds.map { Int($0) })) }.buttonStyle(PressStyle())
            }
        }
    }

    @ViewBuilder private func page(_ row: Tables.WorkoutRow) -> some View {
        if let item = feed.feedItems.first(where: { $0.id == row.id }) {
            WorkoutDetailView(item: item, userId: stores.account) { Task { await stores.history.load(force: true) } }
        } else if let load = stores.history.current.loads.first(where: { $0.id == row.id }) {
            SessionLoadDetail(stores: stores, row: load)
        } else {
            LogView()
        }
    }
}

/// Everything eaten today, the ways to add more, and the way to the rest of food.
struct DayMeals: View {
    let stores: AthleteStores
    @State private var form: DayForm?

    var body: some View {
        let day = FoodDay(stores)
        AtlasPage {
            PageLead(picture: day.picture, meaning: "Energy above and protein below, one block for each meal", figure: day.kcal.formatted(), note: day.target.map { "of \($0.formatted()) kcal" } ?? "kcal",
                     sentence: day.meals.isEmpty ? "Nothing logged yet today." : "\(Words.whole(day.protein))\(day.proteinTarget.map { " of \($0)" } ?? "") g of protein so far.", tallest: 150)
            if case .failed = stores.fuel.state { LoadRetry("Couldn’t load today’s meals.") { await stores.fuel.load() } }
            if stores.sharing.scope.canEdit {
                ActionGrid(columns: 3) {
                    ActionTile("Log a meal", symbol: "plus") { form = .meal(.now) }
                    ActionTile("Photo", symbol: "camera") {
                        AppDeepLinkRouter.shared.pendingMealCameraCapture = true
                        form = .meal(.now)
                    }
                    ActionTile("Food target", symbol: "target") { form = .foodTarget }
                }
            }
            if !day.meals.isEmpty {
                AtlasBox("Today") {
                    RowStack {
                        ForEach(day.meals) { meal in
                            AtlasRow(meal.name, detail: "\(meal.mealType.capitalizedFirst), \(Words.time(meal.date))" + (meal.proteinG.map { ", \(Words.whole($0)) g protein" } ?? ""), value: meal.kcal.map { "\($0.formatted()) kcal" })
                        }
                    }
                }
            }
            NavigationLink(value: AppShell.Page.nutrition) { Text("All food") }.buttonStyle(AtlasActionStyle(emphasis: .secondary)).accessibilityIdentifier("food.all")
        }
        .navigationTitle("Meals").navigationBarTitleDisplayMode(.inline)
        .sheet(item: $form) { form in
            DayFormSheet(stores: stores, form: form).presentationDetents(form.isShort ? [.medium, .large] : [.large]).presentationBackground { AtlasRoom(isCalm: true) }
        }
    }
}
