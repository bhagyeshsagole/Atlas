import SwiftUI

struct DigestPage: View {
    let stores: AthleteStores
    @State private var week = Date.now
    @State private var loading = true
    private var store: CoachingStore { stores.coaching }
    var body: some View {
        AtlasPage {
            DatePicker("Week of", selection: $week, in: ...Date.now, displayedComponents: .date).disabled(loading)
            if loading { ProgressView("Loading your week") } else {
                AthleteState(state: store.digest, name: "your week", retry: load) { digest in
                    if digest.athlete == stores.account {
                        VStack(alignment: .leading, spacing: AtlasDesign.Space.hair) {
                            if let minutes = digest.training?.minutes, minutes > 0 { Figure(value: Words.hours(minutes / 60), note: "of training") }
                            if let note = store.notes.first { Text(headline(note)).font(.title3) }
                        }
                        VStack(spacing: 0) { entries(digest) }
                        if let last = store.lastDigest, last.athlete == stores.account {
                            AtlasSection("The week before") {
                                VStack(spacing: 0) {
                                    if last.training?.sessions == 0 { AtlasRow("Training", value: "None logged") }
                                    entries(last)
                                }
                            }
                        }
                    }
                } empty: { EmptyPicture(picture: .weeks(Array(repeating: 0, count: 7), palette: Look.shared.palette), sentence: "Nothing logged this week.") }
            }
            AtlasSection("Details") {
                VStack(spacing: 0) {
                    NavigationLink { TrainingWeek(stores: stores) } label: { AtlasRow("Training load", opens: true) }
                    if [.bouldering, .ropeClimbing].contains(where: stores.today.disciplines.shows) { NavigationLink { GradePage(stores: stores) } label: { AtlasRow("Climbing", opens: true) } }
                    NavigationLink { FoodInsights(stores: stores) } label: { AtlasRow("Food", opens: true) }
                    NavigationLink { SleepPage(stores: stores) } label: { AtlasRow("Sleep", opens: true) }
                }
                .buttonStyle(PressStyle())
            }
        }
        .navigationTitle("Weekly digest").navigationBarTitleDisplayMode(.inline)
        .simultaneousGesture(DragGesture(minimumDistance: 48).onEnded { value in
            guard !loading, abs(value.translation.width) > abs(value.translation.height),
                  let next = Calendar.current.date(byAdding: .day, value: value.translation.width < 0 ? 7 : -7, to: week),
                  next <= .now else { return }
            week = next
            HapticPlayer.shared.play(.tick)
        })
        .task(id: week) { await load() }
    }
    @ViewBuilder private func entries(_ summary: WeeklyDigest) -> some View {
        if let training = summary.training, training.sessions > 0 {
            AtlasRow("Training", detail: training.byType.keys.sorted().compactMap { type in training.byType[type].map { "\(type.athleteTitle) \($0)" } }.joined(separator: ", "), value: "\(TrendWords.count(training.sessions, "session", "sessions")), \(Words.hours(training.minutes / 60))")
        }
        if let climbs = summary.climbing, climbs.tries > 0 { AtlasRow("Climbing", value: "\(TrendWords.count(climbs.sends, "send", "sends")) in \(TrendWords.count(climbs.tries, "try", "tries"))") }
        if let meals = summary.nutrition, meals.daysLogged > 0 {
            if let kcal = meals.calories { AtlasRow("Energy", detail: "Average of \(TrendWords.count(meals.daysLogged, "logged day", "logged days"))", value: "\(Words.whole(kcal)) kcal") }
            if let protein = meals.proteinG { AtlasRow("Protein", detail: "Average", value: "\(Words.whole(protein)) g") }
        }
        if let sleep = summary.sleep, let hours = sleep.hours { AtlasRow("Sleep", detail: "Average of \(TrendWords.count(sleep.nights, "night", "nights"))", value: Words.hours(hours)) }
    }
    private func headline(_ note: WeeklyDigest.Note) -> String {
        switch note {
        case .noTraining: "No training logged this week."
        case .moreMinutes(let fraction): "You trained \(fraction.formatted(.percent.precision(.fractionLength(0)))) longer than last week."
        case .fewerMinutes(let fraction): "You logged \(fraction.formatted(.percent.precision(.fractionLength(0)))) fewer minutes than last week."
        case .shortSleep(let hours): "You slept \(Words.hours(hours)) a night on average."
        case .fewLoggedDays(let count): count == 0 ? "No meals logged this week." : "You logged food on \(count) days."
        case .steady: "Your week in numbers"
        }
    }
    private func load() async {
        loading = true
        await store.loadDigest(of: stores.account, week: week)
        loading = false
    }
}

struct ChallengeList: View {
    let stores: AthleteStores
    var requested: UUID?
    private var crew: CrewStore { stores.crew }
    var body: some View {
        AtlasPage {
            AthleteState(state: crew.state, name: "challenges", retry: { await crew.load() }) { values in
                if let requested {
                    if let row = values.first(where: { $0.id == requested }) { Board(stores: stores, row: row) }
                    else { Text("This challenge isn’t available.") }
                } else {
                    VStack(spacing: 0) {
                        ForEach(values) { row in
                            NavigationLink {
                                AtlasPage { Board(stores: stores, row: row) }.navigationTitle("Challenge").navigationBarTitleDisplayMode(.inline)
                            } label: { AtlasRow(row.title, detail: row.metric.rawValue.athleteTitle, value: crew.status(in: row.id)?.athleteTitle, opens: true) }
                        }
                    }
                    .buttonStyle(PressStyle())
                }
            } empty: { EmptyPicture(picture: .three([nil, nil, nil], palette: Look.shared.palette), sentence: "Pick something to count, invite friends, and see who’s ahead.") }
            if requested == nil { NavigationLink { ChallengeForm(stores: stores) } label: { Text("Create a challenge") }.buttonStyle(AtlasActionStyle(emphasis: .primary)) }
        }
        .navigationTitle("Challenges").navigationBarTitleDisplayMode(.inline)
        .task { await stores.loadContacts(); await crew.load() }.refreshable { await crew.load() }
    }
}

struct ChallengeForm: View {
    let stores: AthleteStores
    @State private var title = ""
    @State private var metric = Challenge.Metric.sessions
    @State private var goal = ""
    @State private var people = Set<UUID>()
    @State private var start = Date.now
    @State private var end = Calendar.current.date(byAdding: .day, value: 7, to: .now) ?? .now
    @State private var busy = false
    @State private var failed = false
    @State private var id = UUID()
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        AtlasForm {
            TextField("Challenge name", text: $title)
            Picker("Count", selection: $metric) {
                ForEach(Challenge.Metric.allCases, id: \.self) { Text($0.rawValue.athleteTitle) }
            }
            TrainingField("Target, if any", $goal)
            DatePicker("Starts", selection: $start)
            DatePicker("Ends", selection: $end)
            if end <= start { Text("Choose an end time after the start.") }
            Section("Invite friends") {
                ForEach(stores.contacts, id: \.self) { id in
                    Toggle(stores.personName(id), isOn: Binding(get: { people.contains(id) }, set: { on in
                        if on { people.insert(id) } else { people.remove(id) }
                    }))
                }
                if stores.contacts.isEmpty { Text("Add a friend first to invite them.") }
            }
            if failed { Text("Couldn’t confirm the challenge. Check your challenges before trying again.") }
            Button("Create challenge") {
                busy = true
                let value = Challenge(id: id, title: title.trimmed, metric: metric, starts: start, ends: end, goal: goal.trainingValue)
                Task {
                    defer { busy = false }
                    do { try await stores.crew.create(value, inviting: people); HapticPlayer.shared.play(.confirm); dismiss() }
                    catch { failed = true }
                }
            }.disabled(title.trimmed.isEmpty || people.isEmpty || end <= start || (!goal.isEmpty && goal.trainingValue == nil))
        }.disabled(busy).navigationTitle("New challenge").navigationBarTitleDisplayMode(.inline)
    }
}

private struct Board: View {
    let stores: AthleteStores
    let row: Tables.ChallengeRow
    private var crew: CrewStore { stores.crew }
    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var failed = false
    @State private var removing = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        let ranked = crew.ranking(row.id), joined = crew.status(in: row.id) == "joined", most = max(ranked.map(\.entry.value).max() ?? 1, row.goal ?? 0, 1)
        VStack(alignment: .leading, spacing: AtlasDesign.Space.group) {
            VStack(alignment: .leading, spacing: AtlasDesign.Space.hair) {
                if joined, let own = ranked.first(where: { $0.entry.id == stores.account }) { Figure(value: "\(own.place)", note: "of \(ranked.count) places") }
                Text(row.title).font(.title2)
                Text("\(row.metric.rawValue.athleteTitle), \(row.startsAt.formatted(.dateTime.month(.abbreviated).day())) to \(row.endsAt.formatted(.dateTime.month(.abbreviated).day()))" + (row.goal.map { ", goal \($0.trainingNumber)" } ?? "")).foregroundStyle(AtlasDesign.Ink.secondary)
                if joined, let i = ranked.firstIndex(where: { $0.entry.id == stores.account }), let above = ranked.prefix(i).last(where: { $0.place < ranked[i].place }) {
                    Text("\(stores.personName(above.entry.id)) leads you by \((above.entry.value - ranked[i].entry.value).trainingNumber).").font(.title3)
                }
            }
            if failed { Label("Couldn’t update the challenge. Check your connection and try again.", systemImage: "exclamationmark.triangle").font(.subheadline) }
            if crew.status(in: row.id) == "invited" {
                HStack {
                    Button("Join") { run { try await crew.answer(row.id, join: true) } }.buttonStyle(ChipStyle(isOn: true))
                    Button("Decline") { run { try await crew.answer(row.id, join: false) } }.buttonStyle(ChipStyle())
                }
            }
            if joined {
                VStack(spacing: AtlasDesign.Space.inset) {
                    ForEach(ranked, id: \.entry.id) { line in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("\(line.place). \(stores.personName(line.entry.id))").font(line.entry.id == stores.account ? .headline : .body)
                                Spacer()
                                Text(line.entry.value.trainingNumber).monospacedDigit().foregroundStyle(AtlasDesign.Ink.secondary)
                                SafetyMenu(stores: stores, person: line.entry.id)
                            }
                            DotView(picture: .bar(line.entry.value / most, line.entry.id == stores.account ? .training : .goalStep, dots: 32, rows: 3, usual: nil, palette: Look.shared.palette)).frame(maxWidth: .infinity, maxHeight: 34).accessibilityHidden(true)
                        }
                    }
                }.animation(reduced ? nil : .snappy, value: ranked.map(\.entry.id))
                ForEach(Array(crew.unranked[row.id] ?? []), id: \.self) { id in
                    Text("\(stores.personName(id)) needs more history for a place.").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
                }
                Button("Refresh standings") { run { try await crew.loadBoard(row.id) } }.buttonStyle(ChipStyle())
            }
            if row.creatorId == stores.account {
                Button("Delete challenge", role: .destructive) { removing = true }.buttonStyle(ChipStyle())
                    .confirmationDialog("Delete challenge?", isPresented: $removing) {
                        Button("Delete challenge", role: .destructive) { run { try await crew.delete(row.id); dismiss() } }
                    }
            } else { SafetyMenu(stores: stores, person: row.creatorId, kind: .challenge, item: row.id) }
        }
        .disabled(busy)
        .task(id: crew.status(in: row.id)) {
            if crew.status(in: row.id) == "joined" { run { try await crew.loadBoard(row.id) } }
        }
    }
    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        busy = true
        Task {
            defer { busy = false }
            do { try await work(); failed = false } catch { failed = true }
        }
    }
}
