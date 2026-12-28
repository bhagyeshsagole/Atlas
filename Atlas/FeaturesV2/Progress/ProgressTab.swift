import SwiftUI

/// The third tab: what changed over weeks and months.
struct ProgressTab: View {
    @Environment(AthleteSession.self) private var session
    @Environment(AppShell.self) private var shell
    @State private var path: [AppShell.Page] = []

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if let stores = session.stores { ProgressPage(stores: stores) } else { AtlasRoom() }
            }
            .navigationDestination(for: AppShell.Page.self) { ShellPage(page: $0, account: shell.account) }
        }
        .onChange(of: shell.page, initial: true) { _, _ in follow() }
        .onChange(of: shell.tab) { _, _ in follow() }
    }

    private func follow() {
        guard shell.tab == .progress, let page = shell.page else { return }
        shell.page = nil
        if path.last != page { path = [page] }
    }
}

extension MuscleMark {
    var words: String {
        switch state {
        case .learning(let left): "\(left) more \(left == 1 ? "session" : "sessions") and the starting mark is set"
        case .startingMark: "Starting mark set, trend to come"
        case .tooClose: "Too close to call"
        case .stronger: percent.map { "About \(Words.whole($0))% stronger" } ?? "Stronger"
        case .weaker: percent.map { "About \(Words.whole(abs($0)))% weaker" } ?? "Weaker"
        }
    }
}

struct ProgressPage: View {
    let stores: AthleteStores
    @State private var muscle: String?
    @Environment(AppShell.self) private var shell: AppShell?
    @Environment(ShellSurface.self) private var surface: ShellSurface?

    private var marks: [MuscleMark] { stores.strength.marks.value ?? [] }

    var body: some View {
        AtlasPage {
            map
            lifts
            links
        }
        .modifier(TabsAtTop(tab: .progress))
        .navigationTitle("Progress").navigationBarTitleDisplayMode(.inline)
        .refreshable { await shell?.refresh() }
        .task { await shell?.need(.stats) }
        .onAppear {
            surface?.isFirstPage = true
            Speed.end(.tab)
        }
        .onDisappear { surface?.isFirstPage = false }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { TrainingTools(stores: stores) }
        }
    }

    // MARK: - Muscles

    private var sentence: String {
        let stronger = marks.filter { $0.state == .stronger }.sorted { ($0.percent ?? 0) > ($1.percent ?? 0) }
        if let first = stronger.first { return stronger.count == 1 ? "Your \(first.muscle.lowercased()) got stronger." : "\(stronger.count) muscle groups got stronger, your \(first.muscle.lowercased()) most." }
        if marks.contains(where: { $0.state == .tooClose || $0.state == .startingMark }) { return "Your starting marks are set. Atlas compares every new session with them." }
        return "Log your lifts, and this body fills with what gets stronger."
    }

    @ViewBuilder private var map: some View {
        let palette = Look.shared.palette, chosen = marks.first { $0.muscle == muscle }
        VStack(spacing: AtlasDesign.Space.inset) {
            BodyPicture(picture: .strength(marks, palette: palette), muscle: $muscle) { name in "\(name.athleteTitle), \(marks.first { $0.muscle == name }?.words ?? "no sessions yet")" }
                .frame(maxWidth: .infinity).containerRelativeFrame(.vertical) { height, _ in min(height * 0.5, 420) }
            if let muscle {
                VStack(spacing: 4) {
                    Text(muscle.athleteTitle).font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary)
                    Text(chosen?.words ?? "No sessions yet").font(.title3)
                    if let chosen {
                        Text("\(Words.tenth(chosen.hardSets)) hard sets in seven days, about \(Words.whole(chosen.rested * 100))% rested").font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary)
                    }
                }
                .multilineTextAlignment(.center).frame(maxWidth: .infinity).accessibilityElement(children: .combine)
            } else {
                Text(sentence).font(.title3).multilineTextAlignment(.center).frame(maxWidth: .infinity)
            }
        }
        if let chosen, !chosen.lifts.isEmpty {
            AtlasSection("Lifts for \(chosen.muscle.lowercased())") {
                VStack(spacing: 0) {
                    ForEach(chosen.lifts) { lift in
                        NavigationLink { LiftProgress(stores: stores, id: lift.exercise) } label: {
                            AtlasRow(lift.name, detail: "\(lift.sessions) \(lift.sessions == 1 ? "session" : "sessions")" + (lift.bestKg.map { ", best about \(GoalWords.load($0, stores))" } ?? ""),
                                     value: lift.change.map { ($0 >= 0 ? "+" : "") + $0.formatted(.percent.precision(.fractionLength(0))) }, opens: true)
                        }
                        .buttonStyle(PressStyle())
                    }
                }
                Text("Compared with your own first sessions. Strength in a lift says nothing certain about size.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
            }
        }
    }

    // MARK: - Rankings

    @ViewBuilder private var lifts: some View {
        AtlasSection("Squat, bench press, deadlift") {
            VStack(spacing: 0) { ForEach(BigLift.allCases, id: \.self) { RankRow(stores: stores, lift: $0) } }
        } more: { NavigationLink("All lifts") { StrengthPage(stores: stores) } }
    }

    // MARK: - Everything else

    private var links: some View {
        VStack(alignment: .leading, spacing: AtlasDesign.Space.section) {
            AtlasSection("Training") {
                VStack(spacing: 0) {
                    NavigationLink(value: AppShell.Page.history) { AtlasRow("Workout history", value: count(stores.history.current.workouts.count), opens: true) }.accessibilityIdentifier("progress.history")
                    NavigationLink { TrainingWeek(stores: stores) } label: { AtlasRow("Training load", detail: "This week against your usual", opens: true) }
                    NavigationLink { MuscleWeekPage(stores: stores) } label: { AtlasRow("Muscle week", detail: "Hard sets of the last seven days", opens: true) }
                    if let shell {
                        NavigationLink { StatsView(vm: shell.progress) } label: { AtlasRow("Activity calendar", detail: "Workouts and meals by month", opens: true) }.accessibilityIdentifier("progress.calendar")
                        NavigationLink { LiftingDetailScreen(vm: shell.progress, userId: shell.account) } label: { AtlasRow("Lifting", detail: "Volume, sessions and records", opens: true) }
                        NavigationLink { RunningDetailScreen(vm: shell.progress, userId: shell.account) } label: { AtlasRow("Running", detail: "Distance, pace and goals", opens: true) }
                    }
                    if shows([.bouldering, .ropeClimbing]) { NavigationLink { GradePage(stores: stores) } label: { AtlasRow("Climbing", detail: "Grade pyramid and hands", opens: true) } }
                    EnduranceLinks(stores: stores)
                }
            }
            AtlasSection("Body and food") {
                VStack(spacing: 0) {
                    NavigationLink { RecoveryPage(stores: stores) } label: { AtlasRow("Recovery", detail: "HRV, pulse and breathing against your normal", opens: true) }
                    NavigationLink { SleepPage(stores: stores) } label: { AtlasRow("Sleep", detail: "The last 14 nights", opens: true) }
                    NavigationLink { WeightPage(stores: stores) } label: { AtlasRow("Weight", detail: "Your trend and what you use", opens: true) }
                    if let shell {
                        NavigationLink { NutritionDetailScreen(userId: shell.account, vm: shell.progress) } label: { AtlasRow("Food", detail: "Energy and protein over time", opens: true) }
                        NavigationLink { RecoveryDetailScreen(vm: shell.progress, userId: shell.account) } label: { AtlasRow("Health trends", detail: "Charts from Apple Health", opens: true) }
                    }
                }
            }
            AtlasSection("Looking back") {
                VStack(spacing: 0) {
                    NavigationLink { TrainingReview(stores: stores) } label: { AtlasRow("Month and year in review", opens: true) }
                    if let shell { NavigationLink { StreakDetailScreen(vm: shell.progress) } label: { AtlasRow("Weeks in a row", opens: true) } }
                    NavigationLink { StudioPage(stores: stores) } label: { AtlasRow("Atlas Studio", detail: "Pictures of your training to share", opens: true) }
                }
            }
        }
        .buttonStyle(PressStyle())
    }

    private func shows(_ sports: [Discipline]) -> Bool { sports.contains { stores.today.disciplines.shows($0) } }
    private func count(_ number: Int) -> String? { number > 0 ? number.formatted() : nil }
}

/// One of the three lifts: the next mark up in its crowd, or the person's own past.
struct RankRow: View {
    let stores: AthleteStores
    let lift: BigLift

    var body: some View {
        let state = stores.ranking(lift)
        NavigationLink { RankPage(stores: stores, lift: lift) } label: {
            switch state {
            case .ranked(let rank):
                AtlasRow(lift.title, detail: rank.next.map { "\(GoalWords.load($0.kg, stores)) passes \(Words.whole($0.share * 100))% of your group" } ?? "At the top of the table", value: GoalWords.load(rank.oneRepMaxKg, stores), opens: true) {
                    DotPicture.Still(picture: .bar(rank.ahead.lowerBound, .training, dots: 10, rows: 2, palette: Look.shared.palette), use: DisplayUse.now(false)).frame(width: 74).accessibilityHidden(true)
                }
            case .needs:
                let best = stores.strength.recentBest(lift)
                AtlasRow(lift.title, detail: best.kg == nil ? "No recent sets" : "Best of the last weeks", value: best.kg.map { GoalWords.load($0, stores) }, opens: true)
            }
        }
        .buttonStyle(PressStyle())
    }
}

extension BigLift {
    var title: String { switch self { case .squat: "Squat"; case .bench: "Bench press"; case .deadlift: "Deadlift" } }
}

/// Where a lift stands among people who compete, with the crowd named.
struct RankPage: View {
    let stores: AthleteStores
    let lift: BigLift
    @State private var year = ""
    @State private var logsWeight = false

    var body: some View {
        AtlasPage {
            switch stores.ranking(lift) {
            case .ranked(let rank): ranked(rank)
            case .needs(let missing): needs(missing)
            }
            if let id = stores.history.current.exercises.first(where: { BigLift(name: $0.value.name) == lift })?.key {
                NavigationLink { LiftProgress(stores: stores, id: id) } label: { AtlasRow("Your \(lift.title.lowercased()) over time", opens: true) }.buttonStyle(PressStyle())
            }
        }
        .navigationTitle(lift.title).navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $logsWeight) { DayFormSheet(stores: stores, form: .weight(.now)).presentationDetents([.medium]).presentationBackground { AtlasRoom(isCalm: true) } }
    }

    private func percent(_ share: Double) -> String { Words.whole(share * 100) }

    private func crowd(_ crowd: LiftRank.Crowd) -> String {
        let unit = stores.strength.unit
        let weight = crowd.bodyweight.upperBound > 300 ? "over \(Words.whole(unit.from(kg: crowd.bodyweight.lowerBound))) \(unit.rawValue)" : "\(Words.whole(unit.from(kg: crowd.bodyweight.lowerBound))) to \(Words.whole(unit.from(kg: crowd.bodyweight.upperBound))) \(unit.rawValue)"
        let ages = crowd.ages.upperBound >= 99 ? "\(crowd.ages.lowerBound) and older" : "\(crowd.ages.lowerBound) to \(crowd.ages.upperBound)"
        return "Powerlifters who compete, \(crowd.sex == .female ? "women" : "men") \(ages), \(weight)"
    }

    @ViewBuilder private func ranked(_ rank: LiftRank) -> some View {
        PageLead(picture: .bar(rank.ahead.lowerBound, .training, dots: 28, rows: 6, usual: rank.ahead.upperBound, palette: Look.shared.palette), meaning: "Ahead of about \(percent(rank.ahead.lowerBound)) to \(percent(rank.ahead.upperBound)) percent",
                 figure: rank.next.map { GoalWords.load($0.kg, stores) } ?? GoalWords.load(rank.oneRepMaxKg, stores), note: rank.next.map { "passes \(percent($0.share))% of them" } ?? "at the top of the table",
                 sentence: "You’re at about \(GoalWords.load(rank.oneRepMaxKg, stores)) now, ahead of \(percent(rank.ahead.lowerBound)) to \(percent(rank.ahead.upperBound))%.", tallest: 100)
        AtlasSection("Who you’re compared with") {
            Text(crowd(rank.crowd) + ".").font(.body)
            Text("\(rank.crowd.people.formatted()) people, results up to \(rank.crowd.asOf.formatted(.dateTime.month(.wide).year())). Most people never enter a meet, so a low place here is a strong lift anywhere else.").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
            Text("Your maximum is estimated from your sets of the last weeks. The range covers how much one person differs from day to day.").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
            Text("Data from OpenPowerlifting. Only you can see this.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
        }
    }

    @ViewBuilder private func needs(_ missing: [LiftRank.Missing]) -> some View {
        let best = stores.strength.recentBest(lift)
        PageLead(picture: DotPicture.bar(0, .training, dots: 28, rows: 6, palette: Look.shared.palette), meaning: "No comparison yet", figure: best.kg.map { GoalWords.load($0, stores) }, note: best.kg == nil ? nil : "best of the last weeks",
                 sentence: words(missing.first), tallest: 100)
        switch missing.first {
        case .sex:
            HStack(spacing: 8) {
                Button("Men") { stores.preferences.change { $0.sex = .male } }.buttonStyle(ChipStyle())
                Button("Women") { stores.preferences.change { $0.sex = .female } }.buttonStyle(ChipStyle())
            }
            Text("Only you see this. You can change it under Settings, About you.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
        case .birthYear:
            HStack {
                TextField("Year of birth", text: $year).keyboardType(.numberPad).font(.title3)
                Button("Save") { if let value = Int(year), (1_900...Calendar.current.component(.year, from: .now)).contains(value) { stores.preferences.change { $0.birthYear = value } } }.buttonStyle(ChipStyle(isOn: true))
            }
        case .bodyweight: Button("Log your weight") { logsWeight = true }.buttonStyle(AtlasActionStyle(emphasis: .primary))
        default: EmptyView()
        }
    }

    private func words(_ missing: LiftRank.Missing?) -> String {
        switch missing {
        case .sex: "Competition results come in two groups. Which one should Atlas compare you with?"
        case .birthYear: "Results are grouped by age, so Atlas needs the year you were born."
        case .bodyweight: "Results are grouped by body weight, and yours is missing or older than two months."
        case .sessions(let left): "\(left) more \(left == 1 ? "session" : "sessions") with ten reps or fewer, and Atlas can compare this lift."
        case .under18: "The comparison is only for adults. Your own progress is below."
        case .noCrowd, nil: "Fewer than 200 people of your age and weight compete, so there is no fair comparison. Your own progress is below."
        }
    }
}
