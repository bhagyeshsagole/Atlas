import SwiftUI

/// The first tab. The pentagon of today, and under it what the day still holds.
struct TodayTab: View {
    @Environment(AthleteSession.self) private var session
    @Environment(AppShell.self) private var shell
    @State private var path: [AppShell.Page] = []
    @State private var router = AppDeepLinkRouter.shared
    @State private var metric: MetricDetailSheet.Metric?

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if let stores = session.stores { TodayPage(stores: stores) } else { AtlasRoom() }
            }
            .navigationDestination(for: AppShell.Page.self) { ShellPage(page: $0, account: shell.account) }
        }
        .onChange(of: shell.page, initial: true) { _, page in
            guard let page, shell.tab == .today else { return }
            shell.page = nil
            if path.last != page { path = [page] }
        }
        .onChange(of: shell.tab) { _, tab in
            guard tab == .today, let page = shell.page else { return }
            shell.page = nil
            path = [page]
        }
        // A widget or link that asked for one health reading.
        .onChange(of: router.pendingHealthMetric, initial: true) { _, name in
            guard let name else { return }
            router.pendingHealthMetric = nil
            metric = .init(link: name)
        }
        .sheet(item: $metric) { MetricDetailSheet(metric: $0, currentValue: "", extended: shell.home.extendedMetrics) }
    }
}

/// The three pages that had a tab of their own before.
struct ShellPage: View {
    let page: AppShell.Page
    let account: UUID

    var body: some View {
        switch page {
        case .history: LogView()
        case .nutrition: NutritionView()
        case .friends: SocialsView()
        }
    }
}

struct TodayPage: View {
    let stores: AthleteStores
    /// The stage shows a page without the running app around it.
    var isPreview = false
    var startsWith: DayPart?
    @State private var part: DayPart?
    @State private var form: DayForm?
    @State private var wave = 0
    @State private var showsCalendar = false
    @State private var next: QuickDestination?
    @State private var asksUnlogged: UnloggedSession?
    @State private var isPlanning = false
    /// The session from the planner. It opens over the whole app, so the planner has to be gone first.
    @State private var planned: WorkoutLoggerService?
    /// The panel closed because someone scrolled on, and the page stays where they are.
    @State private var isPutAway = false
    private enum Place { case top, pentagon }
    @Environment(AppShell.self) private var shell: AppShell?
    @Environment(ShellSurface.self) private var surface: ShellSurface?
    @Environment(WorkoutSessionManager.self) private var workout: WorkoutSessionManager?
    @Environment(ClimbingSessionManager.self) private var climb: ClimbingSessionManager?
    @Environment(\.accessibilityReduceMotion) private var isStill
    @Environment(\.dynamicTypeSize) private var type

    private var isTraining: Bool { workout?.isSessionActive == true || climb?.isSessionActive == true }

    var body: some View {
        ScrollViewReader { page in
            ScrollView {
                VStack(spacing: AtlasDesign.Space.section) {
                    TimelineView(.everyMinute) { DayLine(stores: stores, now: $0.date) }.id(Place.top)
                    DayTop(stores: stores, part: $part, wave: wave, openBody: { form = .readings }).id(Place.pentagon)
                    TodaySections(stores: stores, isTraining: isTraining, open: { form = $0 }, unlogged: { asksUnlogged = $0 }, start: start)
                }
                .padding(.horizontal, AtlasDesign.Space.gutter)
                .padding(.bottom, part == nil ? AtlasDesign.Space.breakBetweenSections : 400)
                .frame(maxWidth: AtlasDesign.Layout.readingWidth)
                .frame(maxWidth: .infinity)
            }
            // The panel needs the lower half, so the pentagon moves up to stay in sight.
            .onChange(of: part) { old, new in
                guard (old == nil) != (new == nil) else { return }
                if new != nil { withAnimation(isStill ? nil : .smooth(duration: 0.28)) { page.scrollTo(Place.pentagon, anchor: UnitPoint(x: 0.5, y: 0.04)) } } else if !isPutAway { withAnimation(isStill ? nil : .smooth(duration: 0.28)) { page.scrollTo(Place.top, anchor: .bottom) } }
                isPutAway = false
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .modifier(TabsAtTop(tab: .today))
        .onScrollPhaseChange { _, phase in
            guard phase == .interacting, part != nil, !type.isAccessibilitySize else { return }
            isPutAway = true
            close()
        }
        .refreshable { await shell?.refresh() }
        .foregroundStyle(AtlasDesign.Ink.primary)
        .atlasRoom()
        .overlay(alignment: .bottom) { panel }
        .navigationTitle("Today")
        .pageSubtitle(Date.now.formatted(.dateTime.weekday(.wide).month(.wide).day()))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Calendar", systemImage: "calendar") { showsCalendar = true }.accessibilityIdentifier("today.calendar")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Settings", systemImage: "person.crop.circle") { shell?.sheet = .profile }
            }
        }
        .sheet(isPresented: $showsCalendar) { CalendarPage(stores: stores) }
        .sheet(item: $form, onDismiss: followUp) { form in
            DayFormSheet(stores: stores, form: form) { destination in
                next = destination
                self.form = nil
            }
            .presentationDetents(form.isShort ? [.medium, .large] : [.large])
            .presentationBackground { AtlasRoom(isCalm: true) }
        }
        .sheet(isPresented: $isPlanning, onDismiss: {
            guard let logger = planned else { return }
            planned = nil
            begin(logger)
        }) { SessionPlanner(stores: stores) { planned = $0 } }
        .sheet(item: $asksUnlogged) { UnloggedForm(stores: stores, session: $0).presentationBackground { AtlasRoom(isCalm: true) } }
        .onChange(of: part) { _, part in surface?.panel = part }
        .onChange(of: surface?.panel) { _, open in if open == nil, part != nil { part = nil } }
        .onAppear {
            surface?.isFirstPage = true
            if part == nil, let startsWith { part = startsWith }
        }
        .onDisappear { surface?.isFirstPage = false }
        .onChange(of: stores.days.today.value?.isComplete, initial: true) { _, isComplete in
            guard isComplete == true, stores.days.takeCelebration() else { return }
            if !isStill { wave += 1 }
            HapticPlayer.shared.play(.success)
        }
        .onChange(of: stores.days.today.value == nil, initial: true) { _, isEmpty in if !isEmpty { Speed.end(.start); Speed.end(.tab) } }
    }

    private func close() { withAnimation(.smooth(duration: 0.24)) { part = nil } }

    // MARK: - The panel

    @ViewBuilder private var panel: some View {
        if let open = part, let shape = stores.days.today.value, stores.sharing.scope.canEdit {
            PartPanel(stores: stores, shape: shape, response: stores.days.body, day: .now, part: Binding { open } set: { part = $0 }, isTraining: isTraining, run: run)
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
                .frame(maxWidth: AtlasDesign.Layout.readingWidth)
                .gesture(DragGesture(minimumDistance: 20).onEnded { if $0.translation.height > 40 { close() } })
                .accessibilityAction(.escape) { close() }
                .transition(isStill ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        }
    }

    private func start() { if isTraining { resume() } else { shell?.sheet = .startWorkout() } }

    private func resume() { if workout?.isSessionActive == true { workout?.resume() } else { climb?.resume() } }

    private func begin(_ logger: WorkoutLoggerService) {
        if logger !== workout?.activeLogger { logger.startTimer() }
        workout?.startSession(logger)
    }

    private func run(_ action: PartAction) {
        switch action.kind {
        case .resume: resume()
        case .emptySession: begin(.open())
        case .planSession: isPlanning = true
        case .start, .hangTimer: if let route = action.route { AppDeepLinkRouter.shared.go(to: route) }
        case .templates: shell?.sheet = .startWorkout()
        case .tickOffStep:
            guard let step = stores.goals.leading?.todayStep else { return }
            stores.goals.tick(step, isDone: !step.isDone)
            HapticPlayer.shared.play(step.isDone ? .tick : .confirm)
        case .startGoal: shell?.tab = .goals
        case .mealPhoto:
            AppDeepLinkRouter.shared.pendingMealCameraCapture = true
            form = .meal(action.day)
        case .meals: shell?.page = .nutrition
        default: form = action.form
        }
    }

    /// A form can hand over to another place. It opens when the form is gone.
    private func followUp() {
        let place = next
        next = nil
        switch place {
        case .workout: form = .finished(.now)
        case .url(let url): _ = AppDeepLinkRouter.shared.route(url)
        case .meal(let text):
            AppDeepLinkRouter.shared.pendingMealDescription = text
            form = .meal(.now)
        case .camera:
            AppDeepLinkRouter.shared.pendingMealCameraCapture = true
            form = .meal(.now)
        case nil: break
        }
    }
}

extension PartAction {
    /// The form of this entry, on its own day.
    var form: DayForm? {
        switch kind {
        case .logWorkout: .finished(day)
        case .logMeal, .mealPhoto, .describeMeal: .meal(day)
        case .setFoodTarget: .foodTarget
        case .intake(let kind): .intake(kind, day)
        case .logNight: .night(day)
        case .chooseSleepDevice: .sleepSource
        case .bedtime: .bedtime
        case .checklist(let id): .checklist(id)
        case .feeling: .feeling(day)
        case .journal: .journal(day)
        case .logWeight: .weight(day)
        case .sickOrInjured: .modes
        case .measurements: .readings
        case .typeOrDictate: .write
        case .resume, .start, .emptySession, .planSession, .templates, .hangTimer, .meals, .tickOffStep, .startGoal: nil
        }
    }
}

/// The pentagon, its sentence and how the body answered. Its own view, so nothing below it is drawn again when a corner fills.
private struct DayTop: View {
    let stores: AthleteStores
    @Binding var part: DayPart?
    let wave: Int
    let openBody: () -> Void
    @Environment(\.dynamicTypeSize) private var type
    @Environment(ShellSurface.self) private var surface: ShellSurface?

    var body: some View {
        let state = stores.days.today, response = stores.days.body
        VStack(spacing: AtlasDesign.Space.inset) {
            if let shape = state.value {
                DayPentagon(shape: shape, response: response, part: $part, wave: wave, lightsUp: true, canTap: stores.sharing.scope.canEdit)
                    .containerRelativeFrame(.vertical) { height, _ in tall(height) }
                    .frame(maxWidth: .infinity)
                    .padding(.top, type.isAccessibilitySize ? 0 : 26)
                    .overlay {
                        if !type.isAccessibilitySize {
                            PartNames(shape: shape) { name in
                                guard stores.sharing.scope.canEdit else { return }
                                HapticPlayer.shared.play(.tick)
                                withAnimation(.smooth(duration: 0.28)) { part = part == name ? nil : name }
                            }
                        }
                    }
                    // Smaller while the panel is open, so the part that changes stays in sight above it.
                    .scaleEffect(part == nil || type.isAccessibilitySize ? 1 : 0.86, anchor: .top)
                Text(shape.words(taps: stores.sharing.scope.canEdit)).font(.title3).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity).contentTransition(.opacity).accessibilityIdentifier("day.sentence")
                if case .offline = state {
                    Text("Offline. New entries are sent when you’re back.").font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary)
                }
                BodyWords(response: response, open: openBody)
            } else {
                DotView(picture: .pentagon(size: 9, core: 3, parts: DayShape.Kind.allCases.map { .init(DotRole($0), 0) }, body: [], palette: Look.shared.palette))
                    .containerRelativeFrame(.vertical) { height, _ in tall(height) }
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("Loading today")
            }
        }
    }

    /// A share of the whole screen. The room above the tabs changes when the bar makes way for the panel, and the pentagon has to stay where it is.
    private func tall(_ room: CGFloat) -> CGFloat {
        let screen = surface?.height ?? 0, large = type.isAccessibilitySize
        return min(screen > 0 ? screen * (large ? 0.3 : 0.36) : room * (large ? 0.42 : 0.5), 460)
    }
}
