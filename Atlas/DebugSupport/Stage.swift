#if DEBUG
import SwiftUI

/// Opens one page with a made-up athlete, for screenshots: `ATLAS_STAGE=today ATLAS_SCENE=multiSport`. Release builds don't contain it.
enum Stage {
    static let page = ProcessInfo.processInfo.environment["ATLAS_STAGE"]
    static let isLive = ProcessInfo.processInfo.environment["ATLAS_SCENE"] == "live"
    static let scene = ProcessInfo.processInfo.environment["ATLAS_SCENE"].flatMap(PreviewScene.init) ?? .multiSport
    /// Something the page starts with open, such as a part of the pentagon.
    static let open = ProcessInfo.processInfo.environment["ATLAS_OPEN"] ?? ""
    static let scroll = ProcessInfo.processInfo.environment["ATLAS_SCROLL"].flatMap(Double.init) ?? 0
    static let colors = ProcessInfo.processInfo.environment["ATLAS_COLORS"].flatMap(ColorSet.init)
    static let background = ProcessInfo.processInfo.environment["ATLAS_BACKGROUND"].flatMap(Backdrop.init)
}

struct StageRoot: View {
    let page: String
    @State private var stores: AthleteStores?

    var body: some View {
        Group {
            if Stage.isLive { LiveStage(page: page) } else if let stores { StagePage(page: page, stores: stores) } else { AtlasRoom() }
        }
        .task {
            if Stage.colors != nil || Stage.background != nil { Look.shared.wear(Stage.colors ?? .oceanCoral, on: Stage.background) }
            if !Stage.isLive { stores = await Stage.scene.stores(now: .now, strap: page.hasPrefix("whoop") && page != "whoopoff" || Stage.open == "strap") }
            if let background = Stage.background { stores?.preferences.change { $0.background = background } }
            guard Stage.scroll > 0 else { return }
            try? await Task.sleep(for: .milliseconds(900))
            @MainActor func find(_ view: UIView) -> UIScrollView? {
                if let found = view as? UIScrollView, found.contentSize.height > found.bounds.height { return found }
                for child in view.subviews { if let found = find(child) { return found } }
                return nil
            }
            let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
            if let window, let scroll = find(window) { scroll.contentOffset.y = min(Stage.scroll, scroll.contentSize.height - scroll.bounds.height + 80) }
        }
        // As in the app: a pick on the page changes everything at once.
        .onChange(of: stores?.preferences.background) { _, picked in if let stores { Look.shared.wear(Stage.colors ?? stores.preferences.colors, on: picked) } }
    }
}

private struct StagePage: View {
    let page: String
    let stores: AthleteStores

    var body: some View {
        // These bring a stack of their own.
        if ["calendar", "goalstart", "write", "app", "runsession", "chat", "planner", "empty", "saysets"].contains(page) { content } else { NavigationStack { content } }
    }

    @ViewBuilder private var content: some View {
        switch page {
        case "dots": DotSamples()
        case "today": TodayPage(stores: stores, isPreview: true, startsWith: DayPart(rawValue: Stage.open))
        case "todaybedtime": TodayPage(stores: stores, isPreview: true).onAppear { stores.today.wakeMinutes = 7 * 60 + 15 }
        case "calendar": CalendarPage(stores: stores)
        case "day": PastDayPage(stores: stores, day: Calendar.current.date(byAdding: .day, value: -(Int(Stage.open) ?? 3), to: .now) ?? .now) {}
        case "goals": GoalsPage(stores: stores)
        case "goal": PreviewGoal(stores: stores)
        case "goalrun": StartedGoal(stores: stores)
        case "goalstart": GoalStart(stores: stores, first: GoalStart.First(rawValue: Stage.open) ?? .sleep)
        case "targets": NewTargetPage(stores: stores)
        case "progress": ProgressPage(stores: stores)
        case "rank": RankPage(stores: stores, lift: .bench)
        case "ask": AskPage(stores: stores)
        case "chat": PreviewChat(stores: stores, open: Stage.open)
        case "planner": SessionPlanner(stores: stores, exercises: Stage.open.isEmpty ? [] : ["Back Squat", "Romanian Deadlift", "Box Jump", "Plank"].map { Exercise(id: UUID(), name: $0, muscle_group: ExerciseCatalog[$0]?.muscle ?? "core", category: "compound", is_default: false, created_by: nil) }) { _ in }
        case "empty", "saysets": RunningSession(stores: stores, says: page == "saysets")
        case "askhistory": AskHistoryPage(stores: stores) { _ in }
        case "askchoices": AskChoices(stores: stores)
        case "whoop", "whoopoff": WhoopPage(stores: stores)
        case "whoopday": StrapDayPage(stores: stores, day: .now)
        case "whoopworkout": if let row = stores.history.strapWorkouts.last { StrapWorkoutPage(row: row) }
        case "assistants":
            if Stage.open == "one", let key = stores.assistants.keys.value?.first { AssistantKeyPage(assistants: stores.assistants, id: key.id) } else { AssistantsPage(stores: stores) }
        case "addassistant": AddAssistant(assistants: stores.assistants).task { if Stage.open == "key" { await stores.assistants.makeKey(for: "Claude", sharesHealth: true) } }
        case "night": NightForm(stores: stores, day: .now)
        case "feeling": FeelingForm(stores: stores, day: .now)
        case "foodtarget": FoodTargetForm(stores: stores)
        case "finished": FinishedForm(stores: stores, day: .now)
        case "sleepsource": SleepSourcePage(stores: stores)
        case "write": QuickLog(stores: stores) { _ in }
        case "intake": IntakeForm(stores: stores, kind: .water)
        case "modes": TrainingModes(recovery: stores.recovery)
        case "load": TrainingWeek(stores: stores)
        case "muscles": MuscleWeekPage(stores: stores)
        case "timeline": TimelinePage(stores: stores)
        case "widgets": WidgetStage(stores: stores, open: Stage.open)
        case "whatsnew": WhatsNewView(release: LocalWhatsNewProvider.releases[0]) {}
        case "healthprimer": HealthPrimer {}
        case "aboutprimer": AboutPrimer(stores: stores) {}
        case "backgroundprimer": BackgroundPrimer(stores: stores) {}
        case "opening": LaunchMark()
        case "openingslow": LaunchStatus(stage: .checking, retry: {}, signOut: {})
        case "background": BackgroundPage(preferences: stores.preferences)
        case "about": AboutYouPage(stores: stores)
        case "alertprimer": NotificationPrimer {}
        case "runsession": StageRun(stores: stores)
        case "milestone": if let one = Milestone.catalog.first(where: { $0.id == Stage.open }) ?? Milestone.streakMilestones.first { MilestoneCelebrationOverlay(milestone: one, onDismiss: {}, duration: 60) }
        case "camera": MealPermissionPrimingView(kind: .camera, status: .notDetermined, onContinue: {}, onNotNow: {})
        case "coffee": IntakeForm(stores: stores, kind: .caffeine)
        case "mealcopies": MealLibrary(stores: stores, target: .now)
        case "weight": WeightPage(stores: stores)
        case "review": TrainingReview(stores: stores)
        case "studio": StudioPage(stores: stores)
        case "swim": SwimPage(stores: stores)
        case "shoes": ShoePage(stores: stores)
        case "run": RunPage(stores: stores)
        case "runtools": RunTools(distance: .run10k)
        case "bricks": BrickPage(stores: stores)
        case "race": if let race = stores.endurance.races.first { RacePage(stores: stores, id: race.id, checklist: Stage.open == "list") }
        case "hands": HandCheckPage(store: stores.climbing)
        case "crag": CragPage(store: stores.climbing, place: "Red Rock")
        case "projectedit": if let first = stores.climbing.projects.first { ProjectEditor(stores: stores, project: first.project) }
        case "legs": if let race = stores.endurance.races.first, let plan = stores.endurance.budget(for: race) { LegPlanner(store: stores.endurance, race: race, plan: plan) }
        case "racefuel": if let race = stores.endurance.races.first, let plan = stores.endurance.fuel(for: race) { FuelPlanner(store: stores.endurance, race: race, plan: plan) }
        case "sendoff": if let plan = stores.endurance.sendOff(reps: 8, distance: 100, rest: 10) { SendOffRibbon(plan: plan, unit: "m") }
        case "gear": GearPage(stores: stores)
        case "hang": HangPage(stores: stores)
        case "challenges": ChallengeList(stores: stores)
        case "community": CommunityPage(stores: stores)
        case "highlights": HighlightsPage(stores: stores)
        case "gyms": GymSettings(store: stores.strength)
        case "plates": RackCalculator(store: stores.strength)
        case "patterns": JournalPatterns(stores: stores)
        case "lift": if let id = stores.strength.marks.value?.first?.lifts.first?.exercise { LiftProgress(stores: stores, id: id) }
        case "recovery": RecoveryPage(stores: stores)
        case "recent": RecentSessions(stores: stores)
        case "meals": DayMeals(stores: stores)
        case "sleep": SleepPage(stores: stores)
        case "strength": StrengthPage(stores: stores)
        case "season": SeasonPage(stores: stores)
        case "projects": ProjectShelf(stores: stores)
        case "grades": GradePage(stores: stores)
        case "journal": DayJournal(stores: stores)
        case "sharing": SharingPage(stores: stores)
        case "digest": DigestPage(stores: stores)
        default: Text("No page \(page)")
        }
    }
}

/// The chat as the Atlas button opens it. `ATLAS_OPEN` is "intro", "full", a kind to log, or a message to send.
private struct PreviewChat: View {
    let stores: AthleteStores
    let open: String
    @State private var isOpen = false

    var body: some View {
        TodayPage(stores: stores, isPreview: true)
            .sheet(isPresented: $isOpen) { if open.hasPrefix("full") { ChatSheet(stores: stores, height: .large) } else { ChatSheet(stores: stores) } }
            .task {
                var words = open
                if words.hasPrefix("full") { words = String(words.dropFirst(4)).trimmed }
                if words != "intro" { stores.ask.finishIntroduction() }
                if words.hasPrefix("consent") { words = String(words.dropFirst(7)).trimmed } else if words != "intro" { stores.ask.allow(asking: true); stores.ask.allow(health: true) }
                isOpen = true
                if !["", "intro"].contains(words) { for part in words.components(separatedBy: "|") { stores.ask.say(AskMessage(text: part)); await stores.ask.settle() } }
            }
    }
}

/// A session that started empty.
private struct RunningSession: View {
    let stores: AthleteStores
    let says: Bool
    @State private var logger = WorkoutLoggerService.open()
    @State private var details: [UUID: SetDetails] = [:]

    var body: some View {
        Group { if says { SaySetsSheet(stores: stores, logger: logger, details: $details) { _ in } } else { ActiveWorkoutView(logger: logger, userId: stores.account) {} } }
            .onAppear { logger.startTimer(at: .now.addingTimeInterval(-95)) }
    }
}

/// The goals of the design sketch. `ATLAS_OPEN` picks one by its number.
private struct PreviewGoal: View {
    let stores: AthleteStores
    var body: some View {
        let all = GoalPlan.previews, plan = all[min(Int(Stage.open) ?? 0, all.count - 1)].plan
        AtlasPage { GoalPage(stores: stores, plan: plan, others: all.map(\.plan).prefix(3).map(\.self)) }
            .navigationTitle(GoalWords.name(plan, stores)).pageSubtitle(GoalWords.place(plan)).navigationBarTitleDisplayMode(.inline)
    }
}

/// A goal that really runs on the made-up athlete. `ATLAS_OPEN` is lift, run, sleep or weight, and "weeks" after it opens the whole plan.
private struct StartedGoal: View {
    let stores: AthleteStores
    var body: some View {
        Group {
            if Stage.open.hasSuffix("weeks"), let plan = stores.goals.plans.first, let outline = stores.goals.outline(plan.id) { GoalWeeksPage(stores: stores, plan: plan, outline: outline) } else { GoalsPage(stores: stores) }
        }
        .task {
            let kind: GoalPlan.Kind = Stage.open.hasPrefix("run") ? .run(meters: 5_000) : Stage.open.hasPrefix("sleep") ? .sleep : Stage.open.hasPrefix("weight") ? .weight : .lift(exercise: PreviewScene.bench.id)
            guard stores.goals.plans.isEmpty, let base = stores.goals.baseline(kind).value else { return }
            stores.goals.start(stores.goals.draft(kind, target: base.suggestion ?? base.value * 0.95))
        }
    }
}

/// The dot picture in its states.
struct DotSamples: View {
    @State private var step = 0
    var body: some View {
        let palette = Look.shared.palette, preview = DayShape.previews[step % DayShape.previews.count]
        AtlasPage {
            DotView(picture: .day(preview.shape, body: preview.body.value, palette: palette)).frame(maxWidth: .infinity)
            Text(preview.name).font(.title3)
            HStack {
                Button("Before") { step += DayShape.previews.count - 1 }.buttonStyle(ChipStyle())
                Button("Next") { step += 1 }.buttonStyle(ChipStyle(isOn: true))
            }
            AtlasPanel {
                Figure(value: "1,280", note: "of 2,350 kcal")
                HStack { ForEach(DayPart.allCases) { PartBadge(role: $0.role, symbol: $0.symbol) } }
            }
            DotView(picture: .bar(0.6, .energy, usual: 0.8, palette: palette))
            DotView(picture: .columns((0..<14).map { .init(0.5 + 0.4 * sin(Double($0)), .hrv, usual: 0.4...0.6) }, rows: 8, thick: 2, gap: 1, palette: palette))
            HStack { ForEach(DayPart.allCases) { part in RoundAction(role: part.role, label: "Add", size: 48) {} } }
        }
    }
}

/// A run that began 23 minutes ago. `ATLAS_OPEN=end` shows the question for the distance.
private struct StageRun: View {
    let stores: AthleteStores
    @State private var logger = WorkoutLoggerService(name: "Run", workoutType: "run")
    @State private var isReady = false

    var body: some View {
        ZStack { if isReady { RunSession(logger: logger, stores: stores, goal: Stage.open == "goal" ? GoalPlan.previews.map(\.plan).first { if case .run = $0.kind { $0.todayStep != nil } else { false } } : nil, end: Stage.open == "end" ? .now : nil) {} } }
            .onAppear {
                logger.startTimer(at: .now.addingTimeInterval(-1_412))
                isReady = true
            }
    }
}
#endif
