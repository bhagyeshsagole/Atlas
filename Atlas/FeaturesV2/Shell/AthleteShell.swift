import SwiftUI

struct AthleteShell: ViewModifier {
    let tab: AppTab
    @Binding var showing: Bool
    let chooseWorkout: () -> Void
    @Environment(AthleteSession.self) private var session
    @State private var page: Route.Feature?
    private let router = AppDeepLinkRouter.shared

    func body(content: Content) -> some View {
        content
            .onChange(of: UserPreferences.shared.weightUnit, initial: true) { _, _ in matchUnits() }
            .onChange(of: session.stores?.account, initial: true) { _, _ in matchUnits() }
            .onChange(of: router.pendingFeature, initial: true) { _, _ in consume() }
            .onChange(of: tab) { _, _ in consume() }
            .onChange(of: session.stores?.account) { _, _ in consume() }
            .onChange(of: page) { _, value in showing = value != nil }
            .sheet(item: $page) { current in
                if let stores = session.stores {
                    NavigationStack {
                        feature(current, stores: stores).toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Close") { page = nil }
                            }
                        }
                    }
                    .tint(AtlasDesign.Ink.primary)
                    .presentationDetents(current.isShort ? [.medium, .large] : [.large])
                    .presentationBackground { AtlasRoom(isCalm: true) }
                }
            }
    }

    private func matchUnits() {
        if let strength = session.stores?.strength, let unit = MassUnit(rawValue: UserPreferences.shared.weightUnit),
           strength.unit != unit { strength.unit = unit }
    }

    private func consume() {
        guard let stores = session.stores, let target = router.pendingFeature, target.home == tab else { return }
        switch target {
        case .goals, .goal: return // The Goals tab opens these itself.
        case .projects, .project, .pyramid, .strength, .exercise, .recovery, .timeline, .whoop:
            page = target
        case .sharing, .digest, .challenges, .challenge, .invite, .friend:
            page = target
        case .wrapped, .studio, .season, .race, .checklist, .swimTest, .gear, .shoes, .hangboard, .sports, .log, .logWeight, .journal:
            if stores.sharing.scope.canEdit { page = target }
        default: break
        }
        router.pendingFeature = nil
    }

    @ViewBuilder private func feature(_ route: Route.Feature, stores: AthleteStores) -> some View {
        switch route {
        case .sharing: SharingPage(stores: stores)
        case .digest: DigestPage(stores: stores)
        case .challenges: ChallengeList(stores: stores)
        case .challenge(let id): ChallengeList(stores: stores, requested: id)
        case .invite(let id): CommunityPage(stores: stores, requested: id)
        case .friend(let id): FriendActions(stores: stores, person: id)
        case .wrapped: TrainingReview(stores: stores)
        case .studio(let id): StudioPage(stores: stores, workout: id)
        case .season: SeasonPage(stores: stores)
        case .race(let id): RacePage(stores: stores, id: id)
        case .checklist(let id): RacePage(stores: stores, id: id, checklist: true)
        case .swimTest: SwimPage(stores: stores)
        case .gear: GearPage(stores: stores)
        case .shoes: ShoePage(stores: stores)
        case .hangboard: HangPage(stores: stores)
        case .projects: ProjectShelf(stores: stores)
        case .project(let id): ProjectShelf(stores: stores, requested: id)
        case .pyramid: GradePage(stores: stores)
        case .strength: StrengthPage(stores: stores)
        case .exercise(let id): LiftProgress(stores: stores, id: id)
        case .recovery: RecoveryPage(stores: stores)
        case .timeline: TimelinePage(stores: stores)
        case .sports: SportsSettings(today: stores.today)
        case .log(let kind): IntakeForm(stores: stores, kind: kind)
        case .logWeight: IntakeForm(stores: stores, kind: nil)
        case .journal: DayJournal(stores: stores)
        case .whoop: WhoopPage(stores: stores)
        default: EmptyView()
        }
    }
}

extension Route.Feature: Identifiable {
    var id: Self { self }
    /// Short forms open at half height.
    var isShort: Bool { switch self { case .log, .logWeight: true; default: false } }
}

struct FloatingSurface<S: Shape>: ViewModifier {
    let shape: S
    @Environment(\.accessibilityReduceTransparency) private var opaque
    func body(content: Content) -> some View {
        if opaque {
            content.background(AtlasDesign.Paper.solid, in: shape)
                .overlay { shape.stroke(Color(.separator), lineWidth: 1) }
        } else {
            content.glassEffect(.regular.interactive(), in: shape)
        }
    }
}

struct CurrentSessionBar: View {
    @Environment(WorkoutSessionManager.self) private var workout
    @Environment(ClimbingSessionManager.self) private var climb
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            Button {
                if workout.isSessionActive { workout.resume() } else { climb.resume() }
            } label: {
                let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
                layout {
                    Label(workout.activeLogger?.sessionName ?? climb.activeLogger?.sessionName ?? "Resume",
                          systemImage: "play.fill")
                        .font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                    if !workout.isSessionActive, let logger = climb.activeLogger {
                        Text("\(logger.totalSends) sends, \(logger.totalAttempts) tries").font(.caption)
                    }
                    Text(workout.isSessionActive ? workout.elapsedFormatted : climb.elapsedFormatted)
                        .font(.body.monospacedDigit())
                }
                .padding(.horizontal)
                .frame(minHeight: 60)
                .modifier(FloatingSurface(shape: RoundedRectangle(cornerRadius: Theme.Radius.lg)))
            }
            .buttonStyle(.plain)
            .accessibilityHint("Resume session")
        }
    }
}

enum QuickDestination {
    case workout, url(URL), meal(String), camera
}

extension QuickAction {
    var actionTitle: String {
        switch self {
        case .start(let sport): "Start \(sport.displayTitle.lowercased())"
        case .logMeal: "Log a meal"
        case .logWeight: "Log weight"
        case .logWater: "Log water"
        case .logCaffeine: "Log caffeine"
        case .journal: "Open journal"
        case .checklist: "Race checklist"
        case .resume: "Resume session"
        case .hangTimer: "Start hang timer"
        }
    }
}
