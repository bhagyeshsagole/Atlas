import Auth
import SwiftUI

struct RootView: View {
    @Environment(AthleteSession.self) private var session
    @Environment(AuthViewModel.self) private var auth

    var body: some View {
        LaunchGate { SignedInView() }
            .onChange(of: wish, initial: true) { _, wish in if let wish { Look.shared.wear(wish.colors, on: wish.background) } }
    }

    private struct Wish: Equatable {
        var colors: ColorSet
        var background: Backdrop?
    }

    /// Nil while it isn't known yet who is there, so the look of the last start stays. A background that someone picked goes away with them.
    private var wish: Wish? {
        if let preferences = session.stores?.preferences { return !preferences.isKnown ? nil : Wish(colors: preferences.colors, background: preferences.background) }
        if case .welcome = auth.entry { return Wish(colors: Look.shared.colors) }
        return nil
    }
}

struct SplashView: View {
    var body: some View { AtlasRoom() }
}

/// Everything behind the sign-in. A new account gets a new shell.
private struct SignedInView: View {
    @Environment(AuthViewModel.self) private var auth

    var body: some View {
        if case .authenticated(let user) = auth.authState {
            MainTabView(account: user.id).id(user.id)
        } else {
            AtlasRoom()
        }
    }
}

// MARK: - Three tabs

private struct MainTabView: View {
    let account: UUID
    @State private var shell: AppShell
    @State private var surface = ShellSurface()
    @State private var links = AppDeepLinkRouter.shared
    @State private var history = HistoryRouter.shared
    @Environment(AthleteSession.self) private var session
    @Environment(WorkoutSessionManager.self) private var workout
    @Environment(ClimbingSessionManager.self) private var climb
    @Environment(\.scenePhase) private var scenePhase

    init(account: UUID) {
        self.account = account
        _shell = State(initialValue: AppShell(account: account))
    }

    var body: some View {
        TabView(selection: place) {
            Tab("Today", systemImage: "pentagon", value: BarPlace.tab(.today)) { TodayTab() }
            Tab("Goals", systemImage: "flag", value: BarPlace.tab(.goals)) { GoalsTab() }
            Tab("Progress", systemImage: "chart.bar", value: BarPlace.tab(.progress)) { ProgressTab() }
            Tab(value: BarPlace.atlas, role: .besideTheTabs) { AtlasRoom() } label: { Label { Text("Atlas") } icon: { Image(uiImage: AtlasRing.icon) } }
        }
        .tint(AtlasDesign.Ink.primary)
        .tabBarMinimizeBehavior(surface.isFirstPage && !surface.scrolled.contains(shell.tab) ? .never : .onScrollDown)
        .modifier(SessionAccessory(isShown: surface.panel == nil && isTraining))
        .sheet(isPresented: $surface.showsAtlas) { AtlasSheetRoot() }
        .overlay(alignment: .top) { MessageBannerHost { shell.tab = .today; shell.page = .friends } }
        .environment(shell)
        .environment(surface)
        .onGeometryChange(for: CGFloat.self) { $0.size.height + $0.safeAreaInsets.top + $0.safeAreaInsets.bottom } action: { surface.height = $0 }
        .modifier(AthleteShell(tab: shell.tab, showing: $surface.showsFeature) { shell.sheet = .startWorkout() })
        .modifier(SessionScreens(account: account, shell: shell))
        .modifier(ShellSheets(account: account, shell: shell))
        .modifier(StaleSessions())
        .modifier(ReleaseNotes(isBlocked: isBusy))
        .onAppear {
            shell.follow()
            NotificationLinks.connect(shell)
            VitalsMonitor.shared.disableMonitoring()
            NotificationService.shared.scheduleAllIfAuthorized()
        }
        .task(id: account) { await shell.run() }
        .onChange(of: scenePhase) { _, phase in
            ScreenAwake.shared.update()
            if phase == .background { session.updateWidgets() }
            guard phase == .active else { return }
            Task { await shell.becameActive() }
        }
        // The panel would cover the way back to a session that keeps running.
        .onChange(of: isTraining) { _, isOn in if isOn { surface.panel = nil } }
        .onChange(of: links.pendingAction) { _, _ in shell.follow() }
        .onChange(of: history.requestedTab) { _, _ in shell.follow() }
    }

    /// The Atlas button isn't a page. It opens the sheet, and the tab stays where it is.
    private var place: Binding<BarPlace> {
        Binding { .tab(shell.tab) } set: { place in if case .tab(let tab) = place { shell.tab = tab } else { surface.showsAtlas = true } }
    }

    private var isTraining: Bool { workout.isSessionActive || climb.isSessionActive }

    /// Anything that the release notes shouldn't cover.
    private var isBusy: Bool {
        links.pendingAction != nil || links.pendingFeature != nil || surface.isBusy || shell.sheet != nil
            || workout.hasStalePersisted || climb.staleDraft != nil || workout.isWorkoutPresented || climb.isSessionPresented
    }
}

/// What the bar at the bottom holds: the three tabs, and Atlas in a circle of its own.
private enum BarPlace: Hashable { case tab(AppTab), atlas }

private extension TabRole {
    /// Before iOS 27 only the search role stands beside the tabs.
    static var besideTheTabs: TabRole { if #available(iOS 27, *) { .prominent } else { .search } }
}

/// What is open on the first screen. The bar above the tabs steps back for it.
@MainActor @Observable
final class ShellSurface {
    /// The part of the pentagon whose panel is open.
    var panel: DayPart?
    /// The first page of a tab, where the tabs stay large until someone scrolls.
    var isFirstPage = true
    var showsAtlas = false
    var showsFeature = false
    var showsDaySheet = false
    /// The tabs whose first page isn't at its top.
    var scrolled: Set<AppTab> = []
    /// The whole window, with everything that floats over it.
    var height: CGFloat = 0
    var isBusy: Bool { panel != nil || showsFeature || showsDaySheet || showsAtlas }
}

/// The tabs shrink while someone scrolls down and are back at the top of a tab's first page.
/// On their own they can stay small after the way back from another page.
struct TabsAtTop: ViewModifier {
    let tab: AppTab
    @Environment(ShellSurface.self) private var surface: ShellSurface?

    func body(content: Content) -> some View {
        content.onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top < 24 } action: { _, isAtTop in
            if isAtTop { surface?.scrolled.remove(tab) } else { surface?.scrolled.insert(tab) }
        }
    }
}

/// A running session stays above the tabs, on every page.
private struct SessionAccessory: ViewModifier {
    let isShown: Bool

    func body(content: Content) -> some View {
        if #available(iOS 26.1, *) {
            content.tabViewBottomAccessory(isEnabled: isShown) { CurrentSessionBar() }
        } else {
            // iOS 26.0 can't take the bar away again without building the tabs anew, so it floats over them.
            content.overlay(alignment: .bottom) { if isShown { CurrentSessionBar().padding(.horizontal, AtlasDesign.Space.gutter).padding(.bottom, 64) } }
        }
    }
}

// MARK: - Covers and sheets

/// The running workout, stretch or climb over the whole screen.
private struct SessionScreens: ViewModifier {
    let account: UUID
    let shell: AppShell
    @Environment(WorkoutSessionManager.self) private var workout
    @Environment(ClimbingSessionManager.self) private var climb

    func body(content: Content) -> some View {
        content
            .fullScreenCover(isPresented: Bindable(workout).isWorkoutPresented) {
                if let logger = workout.activeLogger {
                    if logger.workoutType == "stretch" {
                        ActiveStretchingView(logger: logger, userId: account, onFinish: end)
                    } else if logger.isPlainRun, let stores = AthleteSession.shared.stores, stores.account == account {
                        RunSession(logger: logger, stores: stores, onFinished: end)
                    } else {
                        ActiveWorkoutView(logger: logger, userId: account, onFinished: end).atlasRoom()
                    }
                }
            }
            .fullScreenCover(isPresented: Bindable(climb).isSessionPresented) {
                if let logger = climb.activeLogger {
                    ActiveBouldingView(logger: logger, userId: account) {
                        climb.endSession()
                        Task { await shell.refresh() }
                    }
                    .atlasRoom()
                }
            }
    }

    /// The page underneath shows the finished workout at once.
    private func end() {
        workout.endSession()
        Task { await shell.refresh() }
    }
}

private struct ShellSheets: ViewModifier {
    let account: UUID
    @Bindable var shell: AppShell

    /// The workout picker covers the screen. The others are sheets.
    private var picker: Binding<AppShell.Sheet?> {
        Binding { if case .startWorkout = shell.sheet { shell.sheet } else { nil } } set: { if $0 == nil { shell.sheet = nil } }
    }
    private var other: Binding<AppShell.Sheet?> {
        Binding { if case .startWorkout = shell.sheet { nil } else { shell.sheet } } set: { if $0 == nil { shell.sheet = nil } }
    }

    func body(content: Content) -> some View {
        content
            .fullScreenCover(item: picker) { sheet in
                if case .startWorkout(let type, let template, let group) = sheet {
                    WorkoutPickerSheet(userId: account, initialWorkoutType: type, initialTemplateId: template, initialTemplateGroupId: group)
                        .presentationBackground { AtlasRoom() }
                }
            }
            .sheet(item: other) { sheet in
                switch sheet {
                case .logMeal: MealEntry(account: account).presentationBackground { AtlasRoom(isCalm: true) }
                case .profile: ProfileSettingsView(userId: account).presentationBackground { AtlasRoom(isCalm: true) }
                case .startWorkout: EmptyView()
                }
            }
    }
}

/// The meal form with what a link, a Shortcut or the pentagon handed over: a photo, the camera, a text or an earlier day.
struct MealEntry: View {
    let account: UUID
    var day: Date?
    @State private var photo: UIImage?
    @State private var usesCamera = false
    @State private var isReady = false

    var body: some View {
        Group {
            if isReady {
                MealLogSheet(userId: account, targetDate: day, initialPhoto: photo, startWithCamera: usesCamera) {
                    Task {
                        await NutritionService.shared.loadToday(userId: account)
                        await AthleteSession.shared.stores?.fuel.load()
                    }
                }
            } else {
                AtlasRoom(isCalm: true)
            }
        }
        .onAppear {
            guard !isReady else { return }
            let links = AppDeepLinkRouter.shared
            if let data = links.pendingMealPhoto {
                photo = UIImage(data: data)
                links.pendingMealPhoto = nil
            } else if links.pendingMealCameraCapture {
                usesCamera = true
                links.pendingMealCameraCapture = false
            }
            isReady = true
        }
    }
}

/// Offers a session that was left open for hours. A climb waits until the workout is decided.
private struct StaleSessions: ViewModifier {
    @Environment(WorkoutSessionManager.self) private var workout
    @Environment(ClimbingSessionManager.self) private var climb
    @State private var asksWorkout = false
    @State private var asksClimb = false

    func body(content: Content) -> some View {
        content
            .onAppear {
                if workout.hasStalePersisted { asksWorkout = true } else if climb.staleDraft != nil { asksClimb = true }
            }
            .alert("Resume \"\(workout.staleName)\"?", isPresented: $asksWorkout) {
                Button("Resume") { workout.resumeStalePersisted() }
                Button("Discard", role: .destructive) {
                    workout.clearPersisted()
                    WorkoutLoggerService.clearSnapshot()
                }
            } message: {
                Text("This workout has been open for more than 4 hours. Resume it, or discard it?")
            }
            .task(id: asksWorkout || workout.isWorkoutPresented) {
                guard !asksWorkout, !workout.isWorkoutPresented, !workout.hasStalePersisted, climb.staleDraft != nil else { return }
                await Task.yield()
                if !Task.isCancelled { asksClimb = true }
            }
            .alert("Resume climbing?", isPresented: $asksClimb, presenting: climb.staleDraft) { _ in
                Button("Resume") { climb.resumeStale() }
                Button("Discard", role: .destructive) { climb.clearPersisted() }
            } message: { draft in
                Text("\(draft.name) started \(draft.startedAt.formatted(date: .abbreviated, time: .shortened)). Climbs logged: \(draft.climbs.count).")
            }
    }
}

/// What changed in this version, once, when nothing else is open.
private struct ReleaseNotes: ViewModifier {
    let isBlocked: Bool
    @State private var release: WhatsNewRelease?
    @State private var tracker = WhatsNewVersionTracker()

    func body(content: Content) -> some View {
        content
            .sheet(item: $release, onDismiss: { tracker.markCurrentVersionShown() }) { item in
                WhatsNewView(release: item) {
                    tracker.markCurrentVersionShown()
                    release = nil
                }
                .presentationBackground { AtlasRoom() }
            }
            .task(id: isBlocked) {
                guard !isBlocked else { return }
                try? await Task.sleep(for: .milliseconds(900))
                guard !Task.isCancelled, let new = LocalWhatsNewProvider.release(for: tracker.currentVersion), tracker.shouldShow() else { return }
                release = new
            }
    }
}

// MARK: - Notifications

/// Where the older notifications lead. The newer ones carry a route.
@MainActor
private enum NotificationLinks {
    static func connect(_ shell: AppShell) {
        let service = NotificationService.shared
        func social(_ link: SocialDeepLink) {
            SocialService.shared.pendingDeepLink = link
            shell.tab = .today
            shell.page = .friends
        }
        service.onMorningTap = { shell.tab = .today }
        service.onEveningTap = {
            shell.tab = .today
            shell.sheet = .logMeal
        }
        service.onPostWorkoutTap = { _ in
            shell.tab = .progress
            shell.page = .history
        }
        service.onFriendWorkoutTap = { social(.friendWorkout(friendId: $0, workoutId: $1)) }
        service.onFriendMealTap = { social(.friendNutrition(friendId: $0)) }
        service.onFriendRequestTap = { social(.friendRequests) }
        service.onCoachMessageTap = { social(.coachMessages) }
    }
}

private struct MessageBannerHost: View {
    let onTap: () -> Void
    private var messages: MessagesService { .shared }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let banner = messages.banner {
            MessageBannerOverlay(banner: banner, onTap: onTap)
                .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: messages.banner)
        }
    }
}
