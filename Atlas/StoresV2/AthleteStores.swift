import Foundation
import Observation

/// All stores of the signed-in account. It is made at sign-in and dropped at sign-out, so nothing passes from one person to the next.
@MainActor @Observable
final class AthleteStores {
    let account: UUID
    let sync: SyncStore
    let records: AthleteRecords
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

    private static let folders = ["AtlasPendingWrites", "AtlasRecords", "AtlasCache"]

    init(account: UUID, backend: any AthleteBackend, health: any HealthSource, weather: any CragWeatherSource = NoCragWeather(), directory: URL,
         defaults: UserDefaults = .standard, calendar: Calendar = .current, now: @escaping @Sendable () -> Date = { .now }) {
        self.account = account
        sync = SyncStore(account: account, backend: backend, directory: directory, now: now)
        records = AthleteRecords(backend: backend, sync: sync, directory: directory, now: now)
        let context = AthleteContext(account: account, backend: backend, health: health, sync: sync, records: records, directory: directory, defaults: defaults, calendar: calendar, now: now)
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
        today = TodayStore(context, history: history, recovery: recovery, journal: journal, fuel: fuel, climbing: climbing, endurance: endurance)
    }

    /// The first load after sign-in, and again when the app becomes active. Friends, coaching and WHOOP load with their own screens.
    func refresh() async {
        sync.resume()
        await records.refresh()
        async let training: Void = recovery.load()
        async let food: Void = fuel.load()
        async let tags: Void = journal.load()
        async let limits: Void = endurance.load()
        _ = await (training, food, tags, limits)
        highlights.noteSleep()
    }

    func close() { sync.close() }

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
    }
}
