import Foundation
import Observation

/// All stores of the signed-in account. It is made at sign-in and dropped at sign-out, so nothing passes from one person to the next.
@MainActor @Observable
final class AthleteStores {
    let account: UUID
    let sync: SyncStore
    let records: AthleteRecords
    let preferences: PreferenceStore
    let history: HistoryStore
    let recovery: RecoveryStore
    let journal: JournalStore
    let strength: StrengthStore
    let climbing: ClimbingStore
    let fuel: FuelStore
    let endurance: EnduranceStore
    let highlights: HighlightsStore
    let sharing: SharingStore
    let coaching: CoachingStore
    let crew: CrewStore
    let wearable: WearableStore
    let studio: StudioStore
    let today: TodayStore
    let days: DayStore
    let sessions: SessionStore
    let goals: GoalStore
    let standing: StandingGoalStore
    let ask: AskStore
    let assistants: AssistantStore

    private static let folders = ["AtlasPendingWrites", "AtlasRecords", "AtlasCache"]

    init(account: UUID, backend: any AthleteBackend, health: any HealthSource, weather: any CragWeatherSource = NoCragWeather(), directory: URL,
         defaults: UserDefaults = .standard, calendar: @autoclosure @escaping @Sendable () -> Calendar = .current, weeklyTarget: @escaping @MainActor () -> Int = { UserPreferences.shared.trackedWorkoutEntries.map(\.weeklyTarget).reduce(0, +) },
         height: @escaping @MainActor () -> Double? = { ProfileService.shared.profile?.height_cm },
         sessions tracked: StandingGoalStore.Sessions = .saved, miles: @escaping @MainActor () -> Bool = { UserPreferences.shared.distanceUnit == "mi" }, now: @escaping @Sendable () -> Date = { .now }) {
        self.account = account
        sync = SyncStore(account: account, backend: backend, directory: directory, now: now)
        records = AthleteRecords(backend: backend, sync: sync, directory: directory, now: now)
        let context = AthleteContext(account: account, backend: backend, health: health, sync: sync, records: records, directory: directory, defaults: defaults, readCalendar: calendar, now: now)
        preferences = PreferenceStore(context)
        history = HistoryStore(context)
        recovery = RecoveryStore(context, history: history)
        journal = JournalStore(context)
        strength = StrengthStore(context, history: history, recovery: recovery, journal: journal)
        climbing = ClimbingStore(context, history: history, weather: weather)
        fuel = FuelStore(context, history: history)
        endurance = EnduranceStore(context, history: history, recovery: recovery)
        highlights = HighlightsStore(context, history: history, recovery: recovery)
        sharing = SharingStore(context, history: history)
        coaching = CoachingStore(context)
        crew = CrewStore(context)
        wearable = WearableStore(context)
        studio = StudioStore(context, history: history, recovery: recovery)
        goals = GoalStore(context, history: history, recovery: recovery, fuel: fuel, strength: strength, endurance: endurance, preferences: preferences, height: height)
        standing = StandingGoalStore(context, history: history, plans: goals, sessions: tracked)
        today = TodayStore(context, history: history, recovery: recovery, journal: journal, fuel: fuel, climbing: climbing, endurance: endurance, goals: goals)
        sessions = SessionStore(context, history: history, journal: journal)
        days = DayStore(context, history: history, recovery: recovery, fuel: fuel, today: today, goals: goals, preferences: preferences, weeklyTarget: weeklyTarget)
        assistants = AssistantStore(context)
        ask = AskStore(context, .init(history: history, recovery: recovery, journal: journal, fuel: fuel, strength: strength, days: days, goals: goals, standing: standing, strap: wearable, today: today, preferences: preferences), miles: miles)
    }

    /// The first load after sign-in, and again when the app becomes active. Friends and coaching load with their own screens.
    func refresh() async {
        sync.resume()
        // The documents on this phone are open already, so nothing waits for the ones of other phones.
        async let documents: Void = records.refresh()
        async let training: Void = recovery.load()
        async let recorded: Void = sessions.load()
        async let food: Void = fuel.load()
        async let tags: Void = journal.load()
        async let limits: Void = endurance.load()
        async let targets: Void = standing.load()
        _ = await (documents, training, recorded, food, tags, limits, targets)
        // A typed night or a race from another phone can have arrived after the numbers.
        await preferences.fillFromHealth()
        preferences.remember()
        recovery.typedNightsChanged()
        await history.settingsChanged()
        highlights.noteSleep()
        goals.refresh()
        days.refresh()
        // WHOOP's server takes a moment, so nothing waits for it.
        if recovery.readsStrap { Task { await readStrapAgain() } }
    }

    func readStrapAgain() async {
        guard await wearable.keepCurrent() else { return }
        await recovery.load()
        goals.refresh()
        days.refresh()
    }

    /// Taking WHOOP back from Ask also ends the conversation, because the numbers are in it.
    func allow(_ use: WearableStore.Use, _ isAllowed: Bool) async -> Bool {
        if use == .ask, !isAllowed { ask.forgetStrap() }
        return await wearable.allow(use, isAllowed)
    }

    func close() {
        ask.startOver()
        sync.close()
    }

    /// Removes what this device keeps for an account that was deleted.
    static func erase(_ account: UUID, directory: URL, defaults: UserDefaults = .standard) {
        let name = account.uuidString.lowercased(), files = FileManager.default
        for folder in folders {
            for file in (try? files.contentsOfDirectory(at: directory.appending(path: folder), includingPropertiesForKeys: nil)) ?? [] where file.lastPathComponent.lowercased().hasPrefix(name) {
                try? files.removeItem(at: file)
            }
        }
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("athlete.\(name).") { defaults.removeObject(forKey: key) }
        defaults.removeObject(forKey: "disciplines.\(name)")
        PreferenceStore.forget(in: defaults)
    }
}
