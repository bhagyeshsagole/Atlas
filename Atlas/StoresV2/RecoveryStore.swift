import Foundation
import Observation

/// Recovery, sleep and the measurements behind them, from every device the athlete wears.
@MainActor @Observable
final class RecoveryStore {
    private(set) var score = ViewState<RecoveryScore>.loading
    private(set) var sleep = ViewState<SleepBalance>.loading
    private(set) var vitals: [Vital: DailyVital] = [:]
    private(set) var nights: [Night] = []
    /// WHOOP's own number by day. It is shown next to Atlas's, and never mixed into it.
    private(set) var whoopScores: [Date: Double] = [:]
    private(set) var readings: [Reading] = []
    private(set) var lastLoaded: Date?

    var sleepNeed: Double { didSet { context.set(sleepNeed, "sleepNeed"); assess() } }
    /// The device the athlete picked for a measurement. Without a pick Atlas uses the one with the most days.
    private(set) var choices: [Vital: DataSource]

    private let context: AthleteContext
    private let history: HistoryStore

    init(_ context: AthleteContext, history: HistoryStore) {
        self.context = context
        self.history = history
        sleepNeed = context.setting("sleepNeed", 8.0)
        choices = context.setting("vitalSources", [:])
    }

    var modes: [AthleteMode] { context.records.list(.mode) }

    func load() async {
        await history.load()
        let period = DateInterval(start: context.daysAgo(75), end: context.now())
        async let measured = context.health.readings(in: period)
        async let slept = context.health.nights(in: period)
        var strap: [Tables.WearableDayRow] = [], problem: Problem?
        do {
            let backend = context.backend, mine = context.mine
            strap = try await HistoryStore.optional { try await backend.rows(Tables.wearableDays, [mine]) }
        } catch { problem = Problem(error) }
        let fromHealth = await measured
        nights = await slept
        let calendar = context.calendar
        var all = fromHealth
        whoopScores = [:]
        for row in strap where !row.isCalibrating {
            guard let day = row.day.date(calendar: calendar) else { continue }
            func add(_ vital: Vital, _ value: Double?) { if let value { all.append(Reading(vital: vital, source: .whoop, day: day, value: value)) } }
            add(.hrvRMSSD, row.hrvRmssdMs)
            add(.restingHeartRate, row.restingHeartRate)
            add(.sleepHours, row.sleepHours)
            add(.respiratoryRate, row.respiratoryRate)
            whoopScores[day] = row.recoveryScore
        }
        readings = all
        lastLoaded = context.now()
        assess()
        if all.isEmpty {
            // Health doesn't say that reading was refused. Atlas can only tell whether it asked.
            let asked = await context.health.wasAsked
            score = problem == .offline ? .offline(nil) : asked ? .empty : .permissionDenied(.health)
            sleep = score.then { _ in .empty }
        }
    }

    private func assess() {
        let now = context.now(), calendar = context.calendar, today = calendar.startOfDay(for: now)
        vitals = Dictionary(uniqueKeysWithValues: Vital.allCases.map { vital in
            (vital, DailyVital(readings, of: vital, preferring: choices[vital], asOf: now, calendar: calendar))
        })
        guard !readings.isEmpty else { return }
        let modes = modes
        var input = RecoveryScore.Input(vitals: Vital.allCases.compactMap { vitals[$0] }.filter { !$0.days.isEmpty })
        input.sleepNeed = sleepNeed
        input.loadRatio = history.loadRatio
        input.isSick = modes.contains { $0.kind == .sick && $0.covers(now, calendar: calendar) }
        input.excluding = modes.baselineGaps(through: now, calendar: calendar)
        score = RecoveryScore.assess(input, on: today, calendar: calendar)
        sleep = SleepBalance.of(nights.isEmpty ? strapNights : nights, need: sleepNeed, asOf: today, calendar: calendar)
    }

    /// WHOOP gives the hours of a night but Atlas doesn't store its times, so these nights say nothing about bedtimes.
    private var strapNights: [Night] {
        (vitals[.sleepHours]?.days ?? []).map { Night(day: $0.day, asleep: DateInterval(start: $0.day, duration: 0), hours: $0.value) }
    }

    // MARK: - For the screens

    /// The devices that measured this in the last 28 days, with the number of days.
    func sources(of vital: Vital) -> [(source: DataSource, days: Int)] {
        let since = context.daysAgo(28)
        return Dictionary(grouping: readings.filter { $0.vital == vital && $0.day >= since }, by: \.source)
            .map { ($0.key, Set($0.value.map(\.day)).count) }.sorted { $0.1 > $1.1 }
    }

    func choose(_ source: DataSource?, for vital: Vital) {
        choices[vital] = source
        context.set(choices, "vitalSources")
        assess()
    }

    func baseline(_ vital: Vital, window: Int = 28) -> Baseline? {
        vitals[vital].flatMap { Baseline($0, before: context.calendar.startOfDay(for: context.now()), window: window,
                                         excluding: modes.baselineGaps(through: context.now(), calendar: context.calendar), calendar: context.calendar) }
    }

    func chart(_ vital: Vital, _ range: ChartRange) -> ChartSeries {
        ChartSeries((vitals[vital]?.days ?? []).map { ($0.day, $0.value) }, range: range, end: context.now(), calendar: context.calendar)
    }

    /// Nil without enough nights, because a bedtime from one night would be a guess.
    func bedtime(wakingAt wake: Date) -> Date? { sleep.value?.bedtime(wakingAt: wake, need: sleepNeed) }

    // MARK: - Sick, travel, injury and vacation

    var activeModes: [AthleteMode] { modes.filter { $0.covers(context.now(), calendar: context.calendar) } }

    func start(_ kind: AthleteMode.Kind, on date: Date? = nil) {
        let mode = AthleteMode(id: UUID(), kind: kind, start: date ?? context.now(), end: nil)
        context.records.save(mode, .mode, happenedAt: mode.start)
        assess()
    }

    func end(_ mode: AthleteMode) {
        var mode = mode
        mode.end = max(context.now(), mode.start)
        context.records.save(mode, .mode)
        assess()
    }

    func change(for plan: SessionPlan) -> ModeChange? { modes.change(for: plan, on: context.now(), calendar: context.calendar) }

    /// Weeks in a row with training. A vacation, an injury or an illness pauses the streak.
    var streak: Int { PausableStreak.weeks(history.current.workouts.map(\.startedAt), modes: modes, now: context.now(), calendar: context.calendar) }
}

/// The evening tags and what usually follows them.
@MainActor @Observable
final class JournalStore {
    private(set) var state = ViewState<[JournalEntry]>.loading
    /// Days the athlete answered. A day outside this list is unknown and not a day without tags.
    private(set) var journaled: Set<Date> = []
    private struct Saved: Codable, Sendable { var entries: [Tables.JournalRow] = [], days: [Tables.JournalDayRow] = [] }
    private var saved = Saved()
    private var rows: [Tables.JournalRow] { saved.entries }
    private var isOpen = false
    private var lastLoaded: Date?
    private let context: AthleteContext
    @ObservationIgnored private let cache: DiskCache<Saved>

    init(_ context: AthleteContext) {
        self.context = context
        cache = DiskCache("journal", context)
    }

    func load() async {
        if !isOpen {
            isOpen = true
            if let copy = await cache.read() {
                lastLoaded = copy.date
                await take(copy.value, since: 0)
                state = state.value.map { .stale($0, lastUpdated: copy.date) } ?? state
            }
        }
        let start = context.sync.mark
        do {
            await context.sync.settle()
            let backend = context.backend, mine = context.mine
            async let entries = HistoryStore.optional { try await backend.rows(Tables.journal, [mine]) }
            async let days = HistoryStore.optional { try await backend.rows(Tables.journalDays, [mine]) }
            await take(try await Saved(entries: entries, days: days), since: start)
            lastLoaded = context.now()
        } catch {
            guard let problem = Problem(error) else { return }
            await take(saved, since: start)
            state = state.failing(with: problem, lastUpdated: lastLoaded)
        }
    }

    /// Shows the rows together with the ones that aren't on the server yet.
    private func take(_ found: Saved, since start: Int) async {
        let entries = await context.sync.merged(found.entries, "journal_entries", since: start) { "\($0.day.text)-\($0.tag)" }
        saved = Saved(entries: entries, days: await context.sync.merged(found.days, "journal_days", since: start) { $0.day })
        publish()
        await cache.write(saved, at: lastLoaded ?? context.now())
    }

    private func publish() {
        journaled = Set(saved.days.compactMap { $0.day.date(calendar: context.calendar) })
        let entries = rows.compactMap { row -> JournalEntry? in
            guard let tag = JournalTag(rawValue: row.tag), let day = row.day.date(calendar: context.calendar) else { return nil }
            return JournalEntry(day: day, tag: tag, level: row.level, region: row.region.flatMap(BodyRegion.init(rawValue:)), note: row.note)
        }
        state = entries.isEmpty && journaled.isEmpty ? .empty : .ready(entries)
    }

    /// After a change on this device. Without a connection the state keeps saying so.
    private func changed() {
        let isOffline = if case .offline = state { true } else { false }
        publish()
        if isOffline { state = .offline(state.value) }
        Task { [cache, saved, date = lastLoaded ?? context.now()] in await cache.write(saved, at: date) }
    }

    func entries(on day: Date) -> [JournalEntry] { (state.value ?? []).filter { context.calendar.isDate($0.day, inSameDayAs: day) } }

    func set(_ entry: JournalEntry) {
        let stamp = context.day(entry.day)
        let id = rows.first { $0.day == stamp && $0.tag == entry.tag.rawValue }?.id ?? UUID()
        let row = Tables.JournalRow(id: id, day: stamp, tag: entry.tag.rawValue, level: entry.level, region: entry.region?.rawValue, note: entry.note, editedAt: context.now())
        saved.entries = rows.filter { $0.id != id } + [row]
        context.sync.save(row, in: Tables.journal, id: "\(stamp.text)-\(row.tag)")
        finish(entry.day)
    }

    func remove(_ tag: JournalTag, on day: Date) async throws {
        let stamp = context.day(day)
        guard rows.contains(where: { $0.day == stamp && $0.tag == tag.rawValue }) else { return }
        try await context.sync.delete(from: Tables.journal, id: "\(stamp.text)-\(tag.rawValue)", [context.mine, .equals("day", stamp.text), .equals("tag", tag.rawValue)])
        saved.entries.removeAll { $0.day == stamp && $0.tag == tag.rawValue }
        changed()
    }

    /// "Nothing to add today" is an answer too, and patterns need it.
    func finish(_ day: Date) {
        let row = Tables.JournalDayRow(day: context.day(day), editedAt: context.now())
        if !saved.days.contains(where: { $0.day == row.day }) {
            saved.days.append(row)
            context.sync.save(row, in: Tables.journalDays, id: row.day.text)
        }
        changed()
    }

    /// Clear differences first. Each says how many days it rests on.
    func patterns(for vital: DailyVital) -> [TagPattern] {
        JournalTag.allCases.compactMap { TagPattern.find($0, in: state.value ?? [], journaled: journaled, against: vital, calendar: context.calendar).value }
            .sorted { ($0.isClear ? 1 : 0, abs($0.difference)) > ($1.isClear ? 1 : 0, abs($1.difference)) }
    }
}
