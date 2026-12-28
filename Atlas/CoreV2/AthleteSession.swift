import AuthenticationServices
import Foundation
import Observation

/// Holds the stores of the signed-in account for the whole app.
@MainActor @Observable
final class AthleteSession {
    static let shared = AthleteSession()

    /// Nil while nobody is signed in.
    private(set) var stores: AthleteStores?

    private let make: @MainActor (UUID) -> AthleteStores
    private let directory: URL

    init(directory: URL = .applicationSupportDirectory, make: (@MainActor (UUID) -> AthleteStores)? = nil) {
        self.directory = directory
        self.make = make ?? { AthleteStores(account: $0, backend: SupabaseBackend(client: SupabaseService.shared.client), health: AppleHealth(), weather: AppleCragWeather(), directory: directory) }
        for name in [Notification.Name.runGoalsDidUpdate, .liftGoalsDidUpdate] {
            // The older pages write these goals themselves.
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard note.userInfo?["from"] == nil else { return }
                Task { @MainActor in await self?.stores?.standing.load() }
            }
        }
    }

    func open(_ account: UUID) {
        guard stores?.account != account else { return }
        stores?.close()
        stores = make(account)
        stores?.climbing.clockChanged = { TimerAlert.hang($0) }
        stores?.fuel.mealsSaved = { [weak self] meals in self?.follow(meals, of: account) }
        stores?.fuel.targetSaved = { [weak self] in self?.follow([], of: account) }
        stores?.ask.connect(account: account)
        stores?.goals.settled = { AlertScheduler(account: account).cancel($0) }
        stores?.standing.changed = { NotificationCenter.default.post(name: .runGoalsDidUpdate, object: account, userInfo: ["from": "stores"]) }
        // Rows that were saved without a connection go out now.
        stores?.sync.resume()
    }

    /// What a meal changes outside the stores. The evening reminder goes first, because it may be about to fire.
    private func follow(_ meals: [Tables.MealWrite], of account: UUID) {
        meals.map(\.loggedAt).max().map { NotificationService.shared.recordMealLogged(at: $0) }
        Task {
            // The older food pages and the widgets ask the server.
            await stores?.sync.settle()
            guard stores?.account == account else { return }
            await NutritionService.shared.loadToday(userId: account)
            await WidgetSnapshotBuilder.shared.refresh(userId: account)
            for meal in meals { await AtlasSpotlightIndexer.shared.indexMeal(id: meal.id) }
        }
    }

    func close() {
        stores?.close()
        stores = nil
    }

    func erase(_ account: UUID) {
        if stores?.account == account { close() }
        AthleteStores.erase(account, directory: directory)
        AIHealthConsent.forget(account)
        StudioPhotos(account: account, directory: directory).erase()
    }

    /// Loads the day, then renews reminders, Spotlight and widgets from it. Home calls this when it appears and when the app becomes active.
    /// A second call within five minutes doesn't ask the server for the history again.
    func refresh(words: @MainActor (AlertPlan.Item) -> AlertScheduler.Words?) async {
        guard let stores else { return }
        await stores.refresh()
        guard stores.account == self.stores?.account else { return }
        await AlertScheduler(account: stores.account).schedule(stores.today, inSession: WorkoutSessionManager.shared.isSessionActive || ClimbingSessionManager.shared.isSessionActive, words: words)
        await AtlasSpotlightIndexer.shared.index(stores.searchItems)
        await WidgetSnapshotBuilder.shared.refresh(userId: stores.account)
    }

    /// Widgets are only seen outside the app, so leaving it is the moment to hand them what changed: a step, a drink or other colors.
    func updateWidgets() {
        guard let stores, var saved = WidgetSnapshotStore.load(for: stores.account),
              let glance = stores.glance(inSession: WorkoutSessionManager.shared.isSessionActive || ClimbingSessionManager.shared.isSessionActive) else { return }
        saved.athlete?.asOf = glance.asOf
        guard saved.athlete != glance else { return }
        saved.athlete = glance
        guard (try? WidgetSnapshotStore.save(saved)) != nil else { return }
        WidgetSnapshotStore.reloadWidgets()
    }

    /// Sends what is waiting and looks at the clock, because a new day or another time zone can have begun.
    func becameActive() {
        NSTimeZone.resetSystemTimeZone()
        stores?.sync.resume()
        stores?.goals.refresh()
        stores?.days.refresh()
    }
}

/// Whether health numbers may go to the AI provider. It is off until the athlete turns it on, and turning it off works from the next request.
enum AIHealthConsent {
    private static func key(_ account: UUID) -> String { "aiHealthConsent.\(account.uuidString.lowercased())" }

    static func isGiven(by account: UUID?, in defaults: UserDefaults = .standard) -> Bool { account.map { defaults.object(forKey: key($0)) != nil } ?? false }
    /// When the athlete agreed, for the settings screen.
    static func date(for account: UUID, in defaults: UserDefaults = .standard) -> Date? { defaults.object(forKey: key(account)) as? Date }

    static func set(_ isGiven: Bool, for account: UUID, at now: Date = .now, in defaults: UserDefaults = .standard) {
        if isGiven { defaults.set(now, forKey: key(account)) } else { defaults.removeObject(forKey: key(account)) }
    }

    static func forget(_ account: UUID, in defaults: UserDefaults = .standard) { defaults.removeObject(forKey: key(account)) }
}

extension WearableStore {
    /// Opens WHOOP's sign-in page. The athlete's password stays with WHOOP.
    func signIn(from anchor: any ASWebAuthenticationPresentationContextProviding) async {
        guard let url = await startSignIn() else { return }
        let callback: URL? = await withCheckedContinuation { continuation in
            let session = ASWebAuthenticationSession(url: url, callback: .customScheme("atlas")) { url, _ in continuation.resume(returning: url) }
            session.presentationContextProvider = anchor
            session.prefersEphemeralWebBrowserSession = true
            if !session.start() { continuation.resume(returning: nil) }
        }
        if let callback { await finishSignIn(callback) } else { await load() }
    }
}
