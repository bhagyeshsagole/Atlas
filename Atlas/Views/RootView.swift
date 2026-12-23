import SwiftUI
import Auth
import UserNotifications
import UIKit
import AppIntents

enum MainTabBarMetrics {
    static let expandedHeight: CGFloat = 64
    static let expandedHorizontalPadding: CGFloat = 18
    static let bottomPadding: CGFloat = 10
    static let contentReserve: CGFloat = 96
    static let floatingControlBottomPadding: CGFloat = expandedHeight + bottomPadding + 18
    static let compactScale: CGFloat = 0.83
}

private struct MainTabBarClearanceKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    var mainTabBarClearance: CGFloat {
        get { self[MainTabBarClearanceKey.self] }
        set { self[MainTabBarClearanceKey.self] = newValue }
    }
}

struct RootView: View {

    var body: some View {
        LaunchGate { MainTabView() }
    }
}

// MARK: - SplashView

struct SplashView: View {
    var body: some View {
        Theme.background.ignoresSafeArea()
    }
}

// MARK: - MainTabView

private struct MainTabView: View {

    @Environment(AuthViewModel.self) private var auth
    @Environment(WorkoutSessionManager.self) private var sessionManager
    @Environment(ClimbingSessionManager.self) private var climbingSessionManager
    @Environment(\.scenePhase) private var scenePhase

    @State private var selectedTab: Int = 0
    @State private var showDeepLinkedProfile = false
    @State private var homeVM = HomeViewModel()
    @State private var progressVM = ProgressViewModel()
    @State private var prewarmedUserId: UUID?
    @State private var lastForegroundRefresh: Date?
    // Keep visited tabs alive without introducing a native tab bar behind our custom one.
    @State private var activatedTabs: Set<Int> = [0]
    // Tab index constants
    private static let tabHome      = 0
    private static let tabHistory   = 1
    private static let tabNutrition = 2
    private static let tabSocials   = 3
    private static let tabStats     = 4
    // Deep-link state from notifications
    @State private var showMealLogFromNotif = false
    // Stale session recovery
    @State private var showStaleSessionAlert = false
    @State private var isTabBarCompact = false
    @State private var deepLinkRouter = AppDeepLinkRouter.shared
    @State private var showDeepLinkedWorkoutPicker = false
    @State private var deepLinkedWorkoutType: String?
    @State private var deepLinkedTemplateID: UUID?
    @State private var deepLinkedWorkoutGroupID: UUID?
    @State private var whatsNewRelease: WhatsNewRelease?
    @State private var whatsNewTracker = WhatsNewVersionTracker()

    private var msgService    = MessagesService.shared
    private var socialService = SocialService.shared
    private let historyRouter = HistoryRouter.shared

    private var userId: UUID? {
        guard case .authenticated(let user) = auth.authState else { return nil }
        return user.id
    }

    var body: some View {
        ZStack(alignment: .top) {
            tabPages
                .background(Color.black.ignoresSafeArea())
                .environment(\.mainTabBarClearance, MainTabBarMetrics.floatingControlBottomPadding)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    Color.clear
                        .frame(height: MainTabBarMetrics.contentReserve)
                        .allowsHitTesting(false)
                }
            .onChange(of: selectedTab) { _, newTab in
                activatedTabs.insert(newTab)
                withAnimation(.smooth(duration: 0.22)) {
                    isTabBarCompact = false
                }
            }
            .onChange(of: historyRouter.requestedTab) { _, tab in
                guard let tab else { return }
                selectedTab = tab
                historyRouter.requestedTab = nil
            }

            MainTabBarOverlay(selectedTab: $selectedTab, isCompact: isTabBarCompact)
                .zIndex(90)

            MessageBannerHost { selectedTab = Self.tabSocials }
                .zIndex(99)

            // ── Floating workout pill ────────────────────────────────────
            if sessionManager.isSessionActive && !sessionManager.isWorkoutPresented {
                WorkoutPill()
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(100)
            }

            if climbingSessionManager.isSessionActive && !climbingSessionManager.isSessionPresented {
                ClimbingPill()
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(101)
            }
        }
        // ── Active workout full-screen cover (at app level) ──────────────
        .fullScreenCover(isPresented: Bindable(sessionManager).isWorkoutPresented) {
            if let logger = sessionManager.activeLogger {
                if logger.workoutType == "stretch" {
                    ActiveStretchingView(
                        logger: logger,
                        userId: userId ?? UUID()
                    ) {
                        sessionManager.endSession()
                    }
                } else {
                    ActiveWorkoutView(
                        logger: logger,
                        userId: userId ?? UUID()
                    ) {
                        sessionManager.endSession()
                    }
                    .background(Color.black.ignoresSafeArea())
                }
            }
        }
        .fullScreenCover(isPresented: Bindable(climbingSessionManager).isSessionPresented) {
            if let logger = climbingSessionManager.activeLogger {
                ActiveBouldingView(
                    logger: logger,
                    userId: userId ?? UUID()
                ) {
                    climbingSessionManager.endSession()
                    if let id = userId {
                        Task {
                            await WorkoutFeedService.shared.refresh(userId: id)
                            await homeVM.refresh(userId: id)
                        }
                    }
                }
                .background(Color.black.ignoresSafeArea())
            }
        }
        .fullScreenCover(isPresented: $showDeepLinkedWorkoutPicker, onDismiss: {
            deepLinkedWorkoutType = nil
            deepLinkedTemplateID = nil
            deepLinkedWorkoutGroupID = nil
        }) {
            if let id = userId {
                WorkoutPickerSheet(
                    userId: id,
                    initialWorkoutType: deepLinkedWorkoutType,
                    initialTemplateId: deepLinkedTemplateID,
                    initialTemplateGroupId: deepLinkedWorkoutGroupID
                )
                .presentationBackground(Theme.background)
            }
        }
        .sheet(isPresented: $showDeepLinkedProfile) {
            if let id = userId {
                ProfileSettingsView(userId: id)
                    .presentationBackground(Theme.background)
            }
        }
        .sheet(item: $whatsNewRelease, onDismiss: {
            whatsNewTracker.markCurrentVersionShown()
        }) { release in
            WhatsNewView(release: release) {
                whatsNewTracker.markCurrentVersionShown()
                whatsNewRelease = nil
            }
            .presentationBackground(Theme.background)
        }
        .animation(.spring(duration: 0.4), value: sessionManager.isSessionActive)
        .animation(.spring(duration: 0.4), value: sessionManager.isWorkoutPresented)
        .animation(.spring(duration: 0.4), value: climbingSessionManager.isSessionActive)
        .animation(.spring(duration: 0.4), value: climbingSessionManager.isSessionPresented)
        .onAppear {
            wireNotificationDeepLinks()
            consumePendingDeepLink()
            VitalsMonitor.shared.disableMonitoring()
            NotificationService.shared.scheduleAllIfAuthorized()
            if sessionManager.hasStalePersisted {
                showStaleSessionAlert = true
            }
        }
        .task {
            guard case .authenticated(let user) = auth.authState else { return }
            let uid = user.id.uuidString.lowercased()
            await msgService.start(userId: uid)
            await socialService.load(userId: uid)
            await SocialNotificationService.shared.start(userId: uid)
        }
        .task(id: userId) {
            guard let id = userId else { return }
            if prewarmedUserId != id {
                prewarmedUserId = id
                await prewarmAppData(userId: id)
            }
            await runForegroundSyncLoop(userId: id)
        }
        .task(id: whatsNewPresentationBlocked) {
            guard !whatsNewPresentationBlocked else { return }
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled, !whatsNewPresentationBlocked else { return }
            guard let release = LocalWhatsNewProvider.release(for: whatsNewTracker.currentVersion) else { return }
            if whatsNewTracker.shouldShow() {
                whatsNewRelease = release
            }
        }
        .onChange(of: scenePhase) { _, phase in
            ScreenAwake.shared.update()
            guard phase == .active, let id = userId else { return }
            AthleteSession.shared.becameActive()
            Task { await refreshForegroundDataIfNeeded(userId: id, minimumInterval: 15) }
        }
        .onChange(of: deepLinkRouter.pendingAction) { _, _ in
            consumePendingDeepLink()
        }
        .background {
            TabBarScrollDirectionInstaller(
                isCompact: $isTabBarCompact,
                rescanToken: selectedTab
            )
            .allowsHitTesting(false)
        }
        // Stale session recovery alert
        .alert(
            "Resume \"\(sessionManager.staleName)\"?",
            isPresented: $showStaleSessionAlert
        ) {
            Button("Resume") {
                sessionManager.resumeStalePersisted()
            }
            Button("Discard", role: .destructive) {
                sessionManager.clearPersisted()
                WorkoutLoggerService.clearSnapshot()
            }
        } message: {
            Text("You have a workout session from over 4 hours ago. Would you like to resume or discard it?")
        }
    }

    private var whatsNewPresentationBlocked: Bool {
        deepLinkRouter.pendingAction != nil
            || showDeepLinkedProfile
            || showDeepLinkedWorkoutPicker
            || showMealLogFromNotif
            || showStaleSessionAlert
            || sessionManager.isWorkoutPresented
            || climbingSessionManager.isSessionPresented
    }

    private var tabPages: some View {
        ZStack {
            if shouldRender(Self.tabHome) {
                tabPage(Self.tabHome) {
                    HomeView(vm: homeVM, showMealLogOnAppear: $showMealLogFromNotif)
                }
            }

            if shouldRender(Self.tabHistory) {
                tabPage(Self.tabHistory) { LogView() }
            }

            if shouldRender(Self.tabNutrition) {
                tabPage(Self.tabNutrition) { NutritionView() }
            }

            if shouldRender(Self.tabSocials) {
                tabPage(Self.tabSocials) { SocialsView() }
            }

            if shouldRender(Self.tabStats) {
                tabPage(Self.tabStats) {
                    NavigationStack { StatsView(vm: progressVM) }
                }
            }
        }
    }

    private func shouldRender(_ tab: Int) -> Bool {
        activatedTabs.contains(tab) || selectedTab == tab
    }

    private func tabPage<Content: View>(_ tab: Int, @ViewBuilder content: () -> Content) -> some View {
        content()
            .background(Color.black.ignoresSafeArea())
            .opacity(selectedTab == tab ? 1 : 0)
            .allowsHitTesting(selectedTab == tab)
            .accessibilityHidden(selectedTab != tab)
            .zIndex(selectedTab == tab ? 1 : 0)
    }

    private func wireNotificationDeepLinks() {
        let svc = NotificationService.shared

        svc.onMorningTap = {
            selectedTab = 0
        }

        svc.onEveningTap = {
            selectedTab = 0
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                showMealLogFromNotif = true
            }
        }

        svc.onPostWorkoutTap = { _ in
            selectedTab = 1
        }

        svc.onFriendWorkoutTap = { friendId, workoutId in
            selectedTab = 3
            socialService.pendingDeepLink = .friendWorkout(friendId: friendId, workoutId: workoutId)
        }

        svc.onFriendMealTap = { friendId in
            selectedTab = 3
            socialService.pendingDeepLink = .friendNutrition(friendId: friendId)
        }

        svc.onFriendRequestTap = {
            selectedTab = 3
            socialService.pendingDeepLink = .friendRequests
        }

        svc.onCoachMessageTap = {
            selectedTab = 3
            socialService.pendingDeepLink = .coachMessages
        }
    }

    private func consumePendingDeepLink() {
        guard let action = deepLinkRouter.pendingAction else { return }
        deepLinkRouter.pendingAction = nil

        switch action {
        case .openTab(let tab):
            selectedTab = tab
        case .startWorkout(let type):
            deepLinkedWorkoutType = type
            deepLinkedTemplateID = nil
            deepLinkedWorkoutGroupID = nil
            showDeepLinkedWorkoutPicker = true
        case .startTemplate(let id):
            deepLinkedWorkoutType = nil
            deepLinkedTemplateID = id
            deepLinkedWorkoutGroupID = nil
            showDeepLinkedWorkoutPicker = true
        case .openWorkoutGroup(let id):
            deepLinkedWorkoutType = nil
            deepLinkedTemplateID = nil
            deepLinkedWorkoutGroupID = id
            showDeepLinkedWorkoutPicker = true
        case .openProfile:
            showDeepLinkedProfile = true
        case .openHistory(let type):
            if let type { historyRouter.openHistory(type: type) }
            selectedTab = 1
        case .search(let term):
            deepLinkRouter.pendingSearchTerm = term
            selectedTab = 1
        case .logMeal, .logMealPhoto:
            // .logMealPhoto carries an attached photo in the router; HomeView reads
            // it when it opens the meal-log sheet and passes it through as the
            // initial photo, so both actions funnel through the same presentation.
            selectedTab = 0
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                showMealLogFromNotif = true
            }
        }
    }

    private func prewarmAppData(userId: UUID) async {
        async let home: () = homeVM.loadAll(userId: userId)
        async let history: () = WorkoutFeedService.shared.loadFeedIfNeeded(userId: userId)
        async let nutrition: () = NutritionService.shared.loadTodayIfNeeded(userId: userId)
        async let stats: () = prewarmStats(userId: userId)
        _ = await (home, history, nutrition, stats)
    }

    private func prewarmStats(userId: UUID) async {
        await progressVM.loadIfNeeded(userId: userId)
        await progressVM.loadHKRunStats()
    }

    private func runForegroundSyncLoop(userId: UUID) async {
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 90_000_000_000)
            guard !Task.isCancelled else { return }
            await refreshForegroundDataIfNeeded(userId: userId, minimumInterval: 60)
        }
    }

    private func refreshForegroundDataIfNeeded(userId: UUID, minimumInterval: TimeInterval) async {
        if let lastForegroundRefresh,
           Date().timeIntervalSince(lastForegroundRefresh) < minimumInterval {
            return
        }
        lastForegroundRefresh = Date()

        async let home: () = homeVM.refresh(userId: userId)
        async let history: () = WorkoutFeedService.shared.refresh(userId: userId)
        _ = await (home, history)
        AtlasShortcuts.updateAppShortcutParameters()
    }
}

// MARK: - WorkoutPill
// Floating indicator shown on all tabs when a session is alive but minimised.

private struct MainTabBarOverlay: View {
    @Binding var selectedTab: Int
    let isCompact: Bool
    private var messages = MessagesService.shared
    private var social = SocialService.shared

    var body: some View {
        VStack {
            Spacer()
            ResponsiveMainTabBar(
                selectedTab: $selectedTab,
                badgeCount: social.incomingRequests.count + social.pendingShares.count + messages.unreadCount,
                isCompact: isCompact
            )
            .padding(.horizontal, MainTabBarMetrics.expandedHorizontalPadding)
            .padding(.bottom, MainTabBarMetrics.bottomPadding)
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
    }
}

private struct MessageBannerHost: View {
    let onTap: () -> Void
    private var messages = MessagesService.shared

    var body: some View {
        if let banner = messages.banner {
            MessageBannerOverlay(banner: banner, onTap: onTap)
                .animation(.spring(duration: 0.4), value: messages.banner)
        }
    }
}

private struct WorkoutPill: View {

    @Environment(WorkoutSessionManager.self) private var sessionManager

    // Use a TimelineView for live elapsed-time updates without a stored timer.
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            pillContent
        }
    }

    private var pillContent: some View {
        Button {
            sessionManager.resume()
        } label: {
            HStack(spacing: 10) {
                // Pulsing green dot
                Circle()
                    .fill(Color(hex: "30D158"))
                    .frame(width: 8, height: 8)
                    .shadow(color: Color(hex: "30D158").opacity(0.8), radius: 4)

                VStack(alignment: .leading, spacing: 1) {
                    Text(sessionManager.activeLogger?.sessionName ?? "Workout")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    Text(sessionManager.elapsedFormatted)
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(Color(hex: "30D158"))
                }

                Spacer(minLength: 0)

                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(
                Capsule()
                    .fill(.ultraThinMaterial)
                    .overlay(
                        Capsule()
                            .stroke(Color(hex: "30D158").opacity(0.4), lineWidth: 1)
                    )
            )
            .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 24)
        .padding(.top, 8)
        .frame(maxWidth: 320)
    }
}

private struct ClimbingPill: View {

    @Environment(ClimbingSessionManager.self) private var climbingSession

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            Button {
                climbingSession.resume()
            } label: {
                HStack(spacing: 10) {
                    Circle()
                        .fill(Theme.accentClimbing)
                        .frame(width: 8, height: 8)
                        .shadow(color: Theme.accentClimbing.opacity(0.8), radius: 4)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(climbingSession.activeLogger?.sessionName ?? "Rock Climbing")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)

                        Text(climbingSession.elapsedFormatted)
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(Theme.accentClimbing)
                    }

                    Spacer(minLength: 0)

                    Text("\(climbingSession.activeLogger?.totalSends ?? 0)S")
                        .font(.system(size: 12, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                    Text("\(climbingSession.activeLogger?.totalAttempts ?? 0)A")
                        .font(.system(size: 12, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.65))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(
                    Capsule()
                        .fill(.ultraThinMaterial)
                        .overlay(
                            Capsule()
                                .stroke(Theme.accentClimbing.opacity(0.45), lineWidth: 1)
                        )
                )
                .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 24)
            .padding(.top, 58)
            .frame(maxWidth: 320)
        }
    }
}

// MARK: - Responsive Main Tab Bar

private struct ResponsiveMainTabBar: View {
    @Binding var selectedTab: Int
    let badgeCount: Int
    let isCompact: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Item: Identifiable {
        let id: Int
        let title: String
        let icon: String
    }

    private var items: [Item] {
        [
            Item(id: 0, title: "Home", icon: "house.fill"),
            Item(id: 1, title: "History", icon: "clock.fill"),
            Item(id: 2, title: "Nutrition", icon: "fork.knife"),
            Item(id: 3, title: "Socials", icon: badgeCount > 0 ? "person.2.badge.gearshape.fill" : "person.2.fill"),
            Item(id: 4, title: "Stats", icon: "chart.line.uptrend.xyaxis")
        ]
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items) { item in
                Button {
                    guard selectedTab != item.id else { return }
                    Haptics.selection()
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.18)) {
                        selectedTab = item.id
                    }
                } label: {
                    itemView(item)
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .accessibilityLabel(item.title)
                .accessibilityValue(tabAccessibilityValue(item))
                .accessibilityAddTraits(selectedTab == item.id ? .isSelected : [])
                .accessibilityInputLabels([item.title, "\(item.title) tab"])
                .accessibilityShowsLargeContentViewer {
                    Label(item.title, systemImage: item.icon)
                }
            }
        }
        .padding(5)
        .frame(maxWidth: .infinity)
        .frame(height: MainTabBarMetrics.expandedHeight)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(
            Capsule()
                .stroke(Color.white.opacity(0.12), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.36), radius: 16, y: 6)
        .scaleEffect(isCompact ? MainTabBarMetrics.compactScale : 1, anchor: .bottom)
        .animation(reduceMotion ? nil : .smooth(duration: 0.24), value: isCompact)
    }

    private func tabAccessibilityValue(_ item: Item) -> String {
        var parts: [String] = []
        if selectedTab == item.id { parts.append("Selected") }
        if item.id == 3 && badgeCount > 0 {
            parts.append("\(badgeCount) unread \(badgeCount == 1 ? "notification" : "notifications")")
        }
        return parts.joined(separator: ", ")
    }

    private func itemView(_ item: Item) -> some View {
        let isSelected = selectedTab == item.id

        return VStack(spacing: 2) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: item.icon)
                    .font(.system(size: isSelected ? 23 : 22, weight: .semibold))
                    .symbolRenderingMode(.monochrome)

                if item.id == 3 && badgeCount > 0 {
                    Text("\(min(badgeCount, 9))")
                        .font(.system(size: 9, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                        .frame(width: 14, height: 14)
                        .background(Color.red, in: Circle())
                        .offset(x: 9, y: -6)
                        .accessibilityHidden(true)
                }
            }

            Text(item.title)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity)
        .frame(height: 54)
        .background {
            if isSelected {
                Capsule()
                    .fill(Color.white.opacity(0.16))
            }
        }
        .contentShape(Capsule())
    }
}

private struct TabBarScrollDirectionInstaller: UIViewRepresentable {
    @Binding var isCompact: Bool
    let rescanToken: Int

    func makeCoordinator() -> Coordinator {
        Coordinator(isCompact: $isCompact)
    }

    func makeUIView(context: Context) -> UIView {
        let view = ProbeView(frame: .zero)
        view.isUserInteractionEnabled = false
        view.onMoveToWindow = { [weak view, weak coordinator = context.coordinator] in
            guard let view else { return }
            coordinator?.install(from: view, rescanToken: rescanToken)
        }
        DispatchQueue.main.async { [weak view, weak coordinator = context.coordinator] in
            guard let view else { return }
            coordinator?.install(from: view, rescanToken: rescanToken)
        }
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.isCompact = $isCompact
        DispatchQueue.main.async {
            context.coordinator.install(from: uiView, rescanToken: rescanToken)
        }
    }

    final class ProbeView: UIView {
        var onMoveToWindow: (() -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            DispatchQueue.main.async { [weak self] in
                self?.onMoveToWindow?()
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        private final class WeakScrollView {
            weak var value: UIScrollView?

            init(_ value: UIScrollView) {
                self.value = value
            }
        }

        var isCompact: Binding<Bool>

        private var observedScrollViews: [ObjectIdentifier: WeakScrollView] = [:]
        private var lastOffsets: [ObjectIdentifier: CGFloat] = [:]
        private var downwardDistance: [ObjectIdentifier: CGFloat] = [:]
        private var upwardDistance: [ObjectIdentifier: CGFloat] = [:]
        private var lastRescanToken: Int?
        private var scanGeneration = 0

        init(isCompact: Binding<Bool>) {
            self.isCompact = isCompact
        }

        func install(from view: UIView, rescanToken: Int) {
            guard let window = view.window else { return }
            if lastRescanToken != rescanToken {
                lastRescanToken = rescanToken
                resetAccumulation()
            }
            observeScrollViews(in: window)
            scheduleFollowUpScans(window: window)
        }

        @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
            guard let scrollView = recognizer.view as? UIScrollView else { return }

            switch recognizer.state {
            case .began:
                seedOffset(for: scrollView)
            case .changed:
                updateCompactState(from: scrollView, recognizer: recognizer)
            case .ended, .cancelled, .failed:
                resetAccumulation(for: scrollView)
            default:
                break
            }
        }

        private func updateCompactState(from scrollView: UIScrollView, recognizer: UIPanGestureRecognizer) {
            guard isVerticallyScrollable(scrollView) else { return }

            let translation = recognizer.translation(in: scrollView)
            guard abs(translation.y) > abs(translation.x) else { return }

            let id = ObjectIdentifier(scrollView)
            let currentOffset = scrollView.contentOffset.y
            let previousOffset = lastOffsets[id] ?? currentOffset
            lastOffsets[id] = currentOffset

            let topOffset = -scrollView.adjustedContentInset.top
            if currentOffset <= topOffset + 4 {
                resetAccumulation(for: scrollView)
                setCompact(false)
                return
            }

            let delta = currentOffset - previousOffset
            guard abs(delta) > 0.6 else { return }

            if delta > 0 {
                downwardDistance[id, default: 0] += delta
                upwardDistance[id] = 0
                if downwardDistance[id, default: 0] >= 18 {
                    setCompact(true)
                }
            } else {
                upwardDistance[id, default: 0] += abs(delta)
                downwardDistance[id] = 0
                if upwardDistance[id, default: 0] >= 12 {
                    setCompact(false)
                }
            }
        }

        private func setCompact(_ compact: Bool) {
            guard isCompact.wrappedValue != compact else { return }
            withAnimation(.smooth(duration: 0.24)) {
                isCompact.wrappedValue = compact
            }
        }

        private func seedOffset(for scrollView: UIScrollView) {
            let id = ObjectIdentifier(scrollView)
            lastOffsets[id] = scrollView.contentOffset.y
            downwardDistance[id] = 0
            upwardDistance[id] = 0
        }

        private func resetAccumulation(for scrollView: UIScrollView) {
            let id = ObjectIdentifier(scrollView)
            lastOffsets[id] = scrollView.contentOffset.y
            downwardDistance[id] = 0
            upwardDistance[id] = 0
        }

        private func resetAccumulation() {
            for box in observedScrollViews.values {
                guard let scrollView = box.value else { continue }
                resetAccumulation(for: scrollView)
            }
        }

        private func isVerticallyScrollable(_ scrollView: UIScrollView) -> Bool {
            let verticalContent = scrollView.contentSize.height
                + scrollView.adjustedContentInset.top
                + scrollView.adjustedContentInset.bottom
            return verticalContent - scrollView.bounds.height > 24
        }

        private func observeScrollViews(in root: UIView) {
            if let scrollView = root as? UIScrollView {
                observe(scrollView)
            }

            for subview in root.subviews {
                observeScrollViews(in: subview)
            }
        }

        private func observe(_ scrollView: UIScrollView) {
            let id = ObjectIdentifier(scrollView)
            guard observedScrollViews[id]?.value !== scrollView else { return }

            observedScrollViews[id] = WeakScrollView(scrollView)
            lastOffsets[id] = scrollView.contentOffset.y
            scrollView.panGestureRecognizer.addTarget(self, action: #selector(handlePan(_:)))
        }

        private func scheduleFollowUpScans(window: UIWindow) {
            scanGeneration += 1
            let generation = scanGeneration

            for delay in [0.12, 0.45, 1.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak window] in
                    guard let self, let window, self.scanGeneration == generation else { return }
                    self.observeScrollViews(in: window)
                }
            }
        }
    }
}

#Preview {
    RootView()
        .environment(AuthViewModel())
}
