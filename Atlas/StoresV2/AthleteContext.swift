import Foundation

/// What every store of one signed-in account shares.
@MainActor
struct AthleteContext {
    let account: UUID
    let backend: any AthleteBackend
    let health: any HealthSource
    let sync: SyncStore
    let records: AthleteRecords
    let directory: URL
    var defaults = UserDefaults.standard
    /// Asked each time, because the person can land in another time zone while the app stays open.
    var readCalendar: @Sendable () -> Calendar = { .current }
    var now: @Sendable () -> Date = { .now }

    var calendar: Calendar { readCalendar() }
    var mine: RowFilter { .equals("user_id", account) }
    func day(_ date: Date) -> DayStamp { DayStamp(date, calendar: calendar) }
    func daysAgo(_ days: Int) -> Date { calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: now())) ?? now() }

    /// A setting of this account on this device.
    func setting<Value: Codable>(_ name: String, _ fallback: Value) -> Value {
        defaults.data(forKey: key(name)).flatMap { try? JSONDecoder().decode(Value.self, from: $0) } ?? fallback
    }
    func set<Value: Codable>(_ value: Value, _ name: String) { defaults.set(try? JSONEncoder().encode(value), forKey: key(name)) }
    private func key(_ name: String) -> String { "athlete.\(account.uuidString.lowercased()).\(name)" }
}

/// The last answer of the server, so a screen has something to show without a connection.
struct DiskCache<Value: Codable & Sendable>: Sendable {
    private struct Saved: Codable { var date: Date, value: Value }
    private let file: URL

    @MainActor init(_ name: String, _ context: AthleteContext) {
        file = context.directory.appending(path: "AtlasCache/\(context.account.uuidString.lowercased()).\(name).json")
    }

    /// Nil when there is no copy, the phone is locked, or an older version wrote it.
    func read() async -> (value: Value, date: Date)? {
        let file = file
        return await Task.detached { (try? RowCoder.decoder.decode(Saved.self, from: Data(contentsOf: file))).map { ($0.value, $0.date) } }.value
    }

    /// Reads on the calling thread. Only for a file of a few kilobytes that the first frame needs.
    func readNow() -> (value: Value, date: Date)? {
        (try? RowCoder.decoder.decode(Saved.self, from: Data(contentsOf: file))).map { ($0.value, $0.date) }
    }

    func write(_ value: Value, at date: Date) async {
        let file = file
        await Task.detached {
            guard let data = try? RowCoder.encoder.encode(Saved(date: date, value: value)) else { return }
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file, options: [.atomic, .completeFileProtection])
            var target = file, values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? target.setResourceValues(values)
        }.value
    }
}

/// Measurements from Apple Health. Each one names the device that made it.
protocol HealthSource: Sendable {
    /// Health never says whether reading was refused. This is true once Atlas has asked.
    var wasAsked: Bool { get async }
    func readings(in days: DateInterval) async -> [Reading]
    func nights(in days: DateInterval) async -> [Night]
    func weighings(in days: DateInterval) async -> [Weighing]
    /// Heart rate along a workout, with the seconds and meters since its start.
    func effort(during workout: DateInterval) async -> [EffortTrace.Sample]
    /// Steps during a workout, each counted once. Nil when Health has none.
    func steps(during workout: DateInterval) async -> Double?
    /// Writes a meal to Health when the athlete allowed it. The same ID never gives a second entry.
    func save(_ meal: Tables.MealWrite) async
    /// The highest heart rate of the last year and the age, when Health has them.
    func heartLimits() async -> (maximum: Int?, age: Int?)
    /// The sex, the year of birth and the height that Health knows.
    func person() async -> PersonFacts
    /// The pulse while asleep, one value for each night. Only read for people without a resting pulse, because it reads many samples.
    func sleepingPulse(during nights: [Night]) async -> [Reading]
    /// What Health calls the devices and apps that wrote sleep or heart data, by bundle ID.
    func names() async -> [String: String]
    /// Workouts that other apps and devices recorded. Atlas's own are left out.
    func workouts(in period: DateInterval) async -> [RecordedSession]
}

extension HealthSource {
    func sleepingPulse(during nights: [Night]) async -> [Reading] { [] }
    func names() async -> [String: String] { [:] }
    func person() async -> PersonFacts { PersonFacts() }
    func workouts(in period: DateInterval) async -> [RecordedSession] { [] }
}
