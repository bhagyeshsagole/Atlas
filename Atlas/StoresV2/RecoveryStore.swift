import Foundation
import Observation

/// Recovery, sleep and the measurements behind them, from every device the athlete wears.
@MainActor @Observable
final class RecoveryStore {
    private(set) var score = ViewState<RecoveryScore>.loading
    private(set) var sleep = ViewState<SleepBalance>.loading
    /// The measurements against this person's own normal, for the middle of the day pentagon.
    private(set) var body = ViewState<BodyResponse>.loading
    private(set) var vitals: [Vital: DailyVital] = [:]
    /// Nil for people whose watch writes a resting pulse.
    private(set) var sleepingPulse: DailyVital?
    private(set) var nights: [Night] = []
    /// WHOOP's own number by day. It is shown next to Atlas's, and never mixed into it.
    private(set) var whoopScores: [Date: Double] = [:]
    /// Everything WHOOP shared, the oldest day first.
    private(set) var strapDays: [StrapDay] = []
    private(set) var readings: [Reading] = []
    private(set) var lastLoaded: Date?

    var sleepNeed: Double { didSet { context.set(sleepNeed, "sleepNeed"); assess() } }
    /// The device the athlete picked for a measurement. Without a pick Atlas uses the one with the most days.
    private(set) var choices: [Vital: DataSource]

    /// What each device measured, before typed nights replace anything.
    @ObservationIgnored private var measured: [Reading] = []
    @ObservationIgnored private var measuredNights: [Night] = []
    /// The pulse of each night, for people without a resting pulse.
    private(set) var pulse: [Reading] = []
    @ObservationIgnored private var strap: [Tables.WearableDayRow]?
    @ObservationIgnored private let cache: DiskCache<[Tables.WearableDayRow]>
    private var names: [String: String] = [:]

    private let context: AthleteContext
    private let history: HistoryStore

    init(_ context: AthleteContext, history: HistoryStore) {
        self.context = context
        self.history = history
        cache = DiskCache("strap", context)
        sleepNeed = context.setting("sleepNeed", 8.0)
        choices = context.setting("vitalSources", [:])
    }

    var modes: [AthleteMode] { context.records.list(.mode) }

    /// Shows what the phone knows first. The strap's newest days and the training log come from the server and follow.
    func load() async {
        let period = DateInterval(start: context.daysAgo(75), end: context.now())
        async let training: Void = history.load()
        async let server = strapRows()
        async let readings = context.health.readings(in: period)
        async let slept = context.health.nights(in: period)
        async let devices = context.health.names()
        if strap == nil { strap = await cache.read()?.value }
        (measured, measuredNights) = await (readings, slept)
        await readSleepingPulse()
        combine()
        // An empty answer says nothing before the server has answered too.
        if !self.readings.isEmpty { assess() }

        let problem: Problem?
        switch await server {
        case .success(let rows):
            problem = nil
            strap = rows
            combine()
            await cache.write(rows, at: context.now())
        case .failure(let found): problem = found
        }
        let names = await devices
        if names != self.names { self.names = names }
        await training
        lastLoaded = context.now()
        assess()
        if self.readings.isEmpty {
            // Health doesn't say that reading was refused. Atlas can only tell whether it asked.
            let asked = await context.health.wasAsked
            score = problem == .offline ? .offline(nil) : asked ? .empty : .permissionDenied(.health)
            sleep = score.then { _ in .empty }
            body = score.then { _ in .empty }
        }
    }

    private func strapRows() async -> Result<[Tables.WearableDayRow], Problem> {
        do {
            let backend = context.backend, mine = context.mine
            return .success(try await HistoryStore.optional { try await backend.rows(Tables.wearableDays, [mine]) })
        } catch { return .failure(Problem(error) ?? .tryLater) }
    }

    /// Only for people without a resting pulse in the last week.
    private func readSleepingPulse() async {
        let week = context.daysAgo(7), month = context.daysAgo(35)
        let hasResting = measured.contains { $0.vital == .restingHeartRate && $0.day >= week } || strap?.contains { row in row.restingHeartRate != nil && row.day >= context.day(week) } == true
        let found = hasResting ? [] : await context.health.sleepingPulse(during: measuredNights.filter { $0.day >= month })
        if found != pulse { pulse = found }
    }

    /// Puts the devices, the strap and typed nights together.
    private func combine() {
        let calendar = context.calendar
        var all = measured, whoop: [Date: Double] = [:]
        for row in strap ?? [] where !row.isCalibrating {
            guard let day = row.day.date(calendar: calendar) else { continue }
            func add(_ vital: Vital, _ value: Double?) { if let value { all.append(Reading(vital: vital, source: .whoop, day: day, value: value)) } }
            add(.hrvRMSSD, row.hrvRmssdMs)
            add(.restingHeartRate, row.restingHeartRate)
            add(.sleepHours, row.sleepHours)
            add(.respiratoryRate, row.respiratoryRate)
            whoop[day] = row.recoveryScore
        }
        let typed = context.records.list(.night).filter(\.isValid).compactMap { night in night.day.date(calendar: calendar).map { ($0, night) } }
        let days = Set(typed.map(\.0))
        all.removeAll { $0.vital == .sleepHours && days.contains(calendar.startOfDay(for: $0.day)) }
        all += typed.map { Reading(vital: .sleepHours, source: .manual, day: $0, value: $1.hours) }
        // Health and the person come first. The strap fills the nights that nobody else has.
        let known = Set(measuredNights.map { calendar.startOfDay(for: $0.day) }).union(days), found = (strap ?? []).compactMap { row in row.day.date(calendar: calendar).map { StrapDay(day: $0, row: row) } }.sorted { $0.day < $1.day }
        let strapped = found.compactMap { one -> Night? in
            guard !one.row.isCalibrating, !known.contains(one.day), let hours = one.row.sleepHours else { return nil }
            return Night(day: one.day, asleep: one.span ?? DateInterval(start: one.day, duration: 0), hours: hours)
        }
        if found != strapDays { strapDays = found }
        let slept = strapped + measuredNights.filter { !days.contains(calendar.startOfDay(for: $0.day)) } + typed.map { day, night in
            // Without times the night has a length of zero, so it says nothing about bedtimes.
            let times = night.bed.flatMap { bed in night.wake.flatMap { bed < $0 ? DateInterval(start: bed, end: $0) : nil } }
            return Night(day: day, asleep: times ?? DateInterval(start: day, duration: 0), hours: night.hours)
        }
        if all != readings { readings = all }
        if whoop != whoopScores { whoopScores = whoop }
        let sorted = slept.sorted { $0.day < $1.day }
        if sorted != nights { nights = sorted }
    }

    /// True when nights arrive straight from WHOOP, and not through Apple Health.
    var readsStrap: Bool { strap?.isEmpty == false }

    /// The measurements for Ask while the person hasn't allowed WHOOP there. WHOOP's terms for apps (October 6, 2026, section 4) pass its data on
    /// only with that. Another device or a typed night takes its place where there is one.
    func vitalsWithoutStrap() -> [Vital: DailyVital] {
        guard readsStrap else { return vitals }
        let calendar = context.calendar, now = context.now(), typed = readings.filter { $0.source == .manual }, days = Set(typed.map { calendar.startOfDay(for: $0.day) })
        let own = measured.filter { $0.vital != .sleepHours || !days.contains(calendar.startOfDay(for: $0.day)) } + typed
        return Dictionary(uniqueKeysWithValues: Vital.allCases.map { ($0, DailyVital(own, of: $0, preferring: choices[$0], asOf: now, calendar: calendar)) })
    }

    // MARK: - Typed nights

    func typedNight(on day: Date) -> TypedNight? { context.records.list(.night).first { $0.day == context.day(day) } }

    /// Saves the night that ended on this day. With both times the hours follow from them.
    func saveNight(hours: Double? = nil, bed: Date? = nil, wake: Date? = nil, on day: Date) {
        let stamp = context.day(day)
        guard let hours = hours ?? bed.flatMap({ bed in wake.map { $0.timeIntervalSince(bed) / 3_600 } }) else { return }
        let night = TypedNight(id: EnduranceStore.linked(context.account, "night-\(stamp.text)"), day: stamp, hours: hours, bed: bed, wake: wake)
        guard night.isValid else { return }
        Speed.begin(.save)
        context.records.save(night, .night, happenedAt: stamp.date(calendar: context.calendar))
        typedNightsChanged()
    }

    /// The device's own night counts again.
    func removeNight(on day: Date) {
        guard let night = typedNight(on: day) else { return }
        context.records.remove(night.id, .night)
        typedNightsChanged()
    }

    /// Also after another phone sent one.
    func typedNightsChanged() {
        combine()
        assess()
        if readings.isEmpty, score.value != nil { (score, sleep, body) = (.empty, .empty, .empty) }
    }

    // MARK: - Devices

    /// The name Health has for an app or device that Atlas has no word for, such as Garmin Connect. Nil for the known ones.
    func name(of source: DataSource) -> String? {
        guard case .other(let bundle) = source else { return nil }
        return names[bundle]
    }

    private func assess() {
        let now = context.now(), calendar = context.calendar, today = calendar.startOfDay(for: now)
        let found = Dictionary(uniqueKeysWithValues: Vital.allCases.map { vital in
            (vital, DailyVital(readings, of: vital, preferring: choices[vital], asOf: now, calendar: calendar))
        })
        if found != vitals { vitals = found }
        let asleep = pulse.isEmpty ? nil : DailyVital(pulse, of: .restingHeartRate, preferring: choices[.restingHeartRate], asOf: now, calendar: calendar)
        if asleep != sleepingPulse { sleepingPulse = asleep }
        guard !readings.isEmpty else { return }
        let modes = modes
        var input = RecoveryScore.Input(vitals: Vital.allCases.compactMap { vitals[$0] }.filter { !$0.days.isEmpty })
        input.sleepNeed = sleepNeed
        input.loadRatio = history.loadRatio
        input.isSick = modes.contains { $0.kind == .sick && $0.covers(now, calendar: calendar) }
        input.excluding = modes.baselineGaps(through: now, calendar: calendar)
        // The same answer again must not draw the screen again.
        let newScore = RecoveryScore.assess(input, on: today, calendar: calendar)
        if newScore != score { score = newScore }
        let newSleep = SleepBalance.of(nights.contains { $0.asleep.duration > 0 } ? nights : bareNights, need: sleepNeed, asOf: today, calendar: calendar)
        if newSleep != sleep { sleep = newSleep }
        let newBody = BodyResponse.of(Array(vitals.values), sleepingPulse: sleepingPulse, on: today, excluding: input.excluding, isSick: input.isSick, calendar: calendar)
        if newBody != body { body = newBody }
    }

    /// Hours without the times of a night, which say nothing about bedtimes.
    private var bareNights: [Night] {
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

    /// Reads this phone's copy. An entry that is saved before that could replace a note.
    func open() async {
        guard !isOpen else { return }
        isOpen = true
        guard let copy = await cache.read() else { return }
        lastLoaded = copy.date
        await take(copy.value, since: 0)
        state = state.value.map { .stale($0, lastUpdated: copy.date) } ?? state
    }

    func load() async {
        await open()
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

    /// `finishing` says that the person went through the whole day. Without it the other tags of that day stay unknown.
    func set(_ entry: JournalEntry, finishing: Bool = true) {
        let stamp = context.day(entry.day)
        let id = rows.first { $0.day == stamp && $0.tag == entry.tag.rawValue }?.id ?? UUID()
        let row = Tables.JournalRow(id: id, day: stamp, tag: entry.tag.rawValue, level: entry.level, region: entry.region?.rawValue, note: entry.note, editedAt: context.now())
        saved.entries = rows.filter { $0.id != id } + [row]
        context.sync.save(row, in: Tables.journal, id: "\(stamp.text)-\(row.tag)")
        if finishing { finish(entry.day) } else { changed() }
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
