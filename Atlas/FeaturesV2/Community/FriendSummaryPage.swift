import SwiftUI

struct FriendSummaryPage: View {
    let stores: AthleteStores
    let person: UUID
    @State private var mine = false
    @State private var active = false
    @State private var failed = false
    @State private var request = UUID()
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var sharing: SharingStore { stores.sharing }
    private var name: String { stores.personName(person) }

    var body: some View {
        AtlasPage {
            Picker("Viewing", selection: Binding(get: { mine }, set: switchPerson)) {
                Text(name).tag(false)
                Text("You").tag(true)
            }.pickerStyle(.segmented)
            if mine {
                AthleteState(state: stores.history.state, name: "your sessions", retry: { await stores.history.load(force: true) }) { history in
                    let date = Calendar.current.date(byAdding: .day, value: -14, to: Date.now) ?? Date.now
                    let rows = history.workouts.filter { $0.startedAt >= date }
                    lead(rows.map(\.startedAt), sentence: "\(TrendWords.count(rows.count, "session", "sessions")) in the last 14 days.")
                    VStack(spacing: 0) { ForEach(rows, id: \.id) { row in session(row) } }
                } empty: { lead([], sentence: "No sessions logged.") }
            } else if stores.crew.blocked.contains(person) {
                Text("You blocked this account.")
            } else if failed {
                LoadRetry("Couldn’t confirm what’s shared.") { await refresh() }
            } else if active && sharing.scope.subject == person, let summary = sharing.friend, summary.person == person {
                if case .shown(let rows) = summary.sessions { lead(rows.map(\.startedAt), sentence: "\(TrendWords.count(rows.count, "session", "sessions")) in the last 14 days.") }
                AtlasSection("Compared with you") {
                    VStack(spacing: 0) {
                        ForEach(summary.delta.rows) { row in
                            if case .shown(let amount) = row.theirs {
                                let isSleep = row.line == .sleep
                                AtlasRow(isSleep ? "Sleep" : row.line.rawValue.athleteTitle, detail: row.difference.map { delta in
                                    delta == 0 ? "The same as you" : "You: \(isSleep ? Words.hours(abs(delta) / 60) : abs(delta).trainingNumber) \(delta > 0 ? "more" : "less")"
                                }, value: isSleep ? Words.hours(amount / 60) : amount.trainingNumber)
                            }
                        }
                    }
                }
                shared(.workouts, summary.sessions) { row in
                    DisclosureGroup {
                        HStack(spacing: AtlasDesign.Space.inset) {
                            ThreadButton(stores: stores, owner: person, anchor: .workout(row.id))
                            ReactionBar(stores: stores, id: row.id, kind: .workout)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    } label: { session(row) }
                }
                shared(.sleepSummary, summary.sleep) { night in AtlasRow(day(night.day), value: Words.hours(night.hours)) }
                shared(.nutritionSummary, summary.food) { food in
                    AtlasRow(day(food.day), detail: TrendWords.count(food.meals, "meal", "meals"), value: [food.calories.map { "\($0) kcal" }, food.proteinG.map { "\(Words.whole($0)) g protein" }].compactMap(\.self).joined(separator: ", "))
                }
                shared(.recoverySummary, summary.recovery) { reading in AtlasRow(day(reading.day), value: reading.readiness.athleteTitle) }
                shared(.journalTags, summary.tags) { note in AtlasRow(day(note.day), value: note.tag.athleteTitle) }
                VStack(spacing: 0) {
                    ForEach([SharedMetric.climbing, .bodyMetrics]) { metric in
                        AtlasRow(metric.accessTitle, value: sharing.scope.allows(metric) ? "Shared" : "Not shared")
                    }
                }
            } else { ProgressView("Loading shared data") }
        }
        .navigationTitle(mine ? "You" : name).navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { SafetyMenu(stores: stores, person: person) } }
        .contentShape(Rectangle())
        .simultaneousGesture(DragGesture(minimumDistance: 48).onEnded { event in
            if abs(event.translation.width) > abs(event.translation.height) { switchPerson(event.translation.width > 0) }
        })
        .task(id: request) { await refresh() }
        .onDisappear { active = false; if sharing.scope.subject == person { sharing.open(.selfAccount(stores.account)) } }
        .refreshable { await refresh() }
    }

    private func lead(_ dates: [Date], sentence: String) -> some View {
        let calendar = Calendar.current, today = calendar.startOfDay(for: .now)
        let counts = (0..<14).map { back in dates.count { calendar.dateComponents([.day], from: calendar.startOfDay(for: $0), to: today).day == 13 - back } }
        return PageLead(picture: .columns(counts.map { .init($0 == 0 ? nil : min(Double($0) / 3, 1), .training) }, rows: 6, thick: 1, gap: 1, palette: Look.shared.palette), meaning: "Sessions on each of the last 14 days", sentence: sentence, tallest: 90)
    }

    private func day(_ day: DayStamp) -> String { day.date().map { $0.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) } ?? day.text }

    private func session(_ row: Tables.WorkoutRow) -> some View {
        AtlasRow(row.title ?? row.workoutType.athleteTitle, detail: WorkoutLook.when(row.startedAt), value: row.seconds.map(Units.clock))
    }

    private func shared<Row, Cell: View>(_ metric: SharedMetric, _ rows: Shown<[Row]>, @ViewBuilder cell: @escaping (Row) -> Cell) -> some View {
        AtlasSection(metric.accessTitle) {
            switch rows {
            case .hiddenByPrivacySetting: Label("\(name) doesn’t share this.", systemImage: "lock").foregroundStyle(AtlasDesign.Ink.secondary)
            case .notRecorded: LoadRetry("Couldn’t get a reading.") { await refresh() }
            case .shown(let values):
                if values.isEmpty { Text("Nothing logged in the last 14 days.").foregroundStyle(AtlasDesign.Ink.secondary) }
                VStack(spacing: 0) { ForEach(values.indices, id: \.self) { cell(values[$0]) } }
            }
        }
    }
    private func switchPerson(_ value: Bool) {
        guard mine != value else { return }
        sharing.open(.selfAccount(stores.account))
        active = false
        withAnimation(reduced ? .linear(duration: 0.15) : .easeOut(duration: 0.3)) { mine = value }
        HapticPlayer.shared.play(.tick)
        AccessibilityNotification.Announcement(value ? "Your sessions" : name).post()
        request = UUID()
    }
    private func refresh() async {
        let key = request
        guard !mine, person != stores.account else { return }
        failed = false
        active = false
        await stores.crew.load()
        await sharing.load()
        guard key == request && !mine && !Task.isCancelled else { return }
        guard case .ready = sharing.state else { failed = true; return }
        let scope = sharing.scope(for: person, as: .friend)
        sharing.open(scope)
        await sharing.loadFriend()
        guard key == request && sharing.scope == scope && !Task.isCancelled else { return }
        active = sharing.friend?.person == person
        failed = !active
    }
}
