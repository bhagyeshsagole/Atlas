import SwiftUI

/// The second tab: the leading goal first, then everything else someone works toward.
struct GoalsTab: View {
    @Environment(AthleteSession.self) private var session
    @Environment(ShellSurface.self) private var surface

    var body: some View {
        NavigationStack {
            if let stores = session.stores { GoalsPage(stores: stores) } else { AtlasRoom() }
        }
    }
}

struct GoalsPage: View {
    let stores: AthleteStores
    @State private var chosen: UUID?
    @State private var starting: GoalStart.First?
    @State private var asksRemoval: GoalPlan?
    @State private var asksEnd: GoalPlan?
    @State private var reached: GoalNews?
    private let links = AppDeepLinkRouter.shared
    @Environment(AppShell.self) private var shell: AppShell?
    @Environment(ShellSurface.self) private var surface: ShellSurface?

    private var plans: [GoalPlan] { stores.goals.plans }
    private var plan: GoalPlan? { plans.first { $0.id == chosen } ?? plans.first }

    var body: some View {
        AtlasPage {
            if let plan {
                GoalPage(stores: stores, plan: plan, others: plans, choose: { chosen = $0 }).id(plan.id)
            } else {
                first
            }
            GoalList(stores: stores, plan: plan, choose: { chosen = $0 }, start: { starting = $0 })
        }
        .modifier(TabsAtTop(tab: .goals))
        .navigationTitle(plan.map { GoalWords.name($0, stores) } ?? "Goals")
        .pageSubtitle(plan.map(GoalWords.place) ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { if let plan, stores.sharing.scope.canEdit { ToolbarItem(placement: .topBarTrailing) { menu(plan) } } }
        .onAppear { surface?.isFirstPage = true }
        .onDisappear { surface?.isFirstPage = false }
        .refreshable { await shell?.refresh() }
        .sheet(item: $starting) { GoalStart(stores: stores, first: $0) { chosen = $0 } }
        .fullScreenCover(item: $reached) { news in
            if let plan = (plans + stores.goals.ended).first(where: { $0.id == news.goal }) {
                GoalReached(stores: stores, plan: plan, news: news) {
                    stores.goals.seen(news)
                    reached = nil
                }
            }
        }
        .confirmationDialog("End this goal?", isPresented: Binding { asksEnd != nil } set: { if !$0 { asksEnd = nil } }, titleVisibility: .visible, presenting: asksEnd) { plan in
            Button("End the goal", role: .destructive) { stores.goals.stop(plan.id) }
        } message: { _ in Text("Its weeks stay under past goals. The reminders stop.") }
        .confirmationDialog("Delete this goal?", isPresented: Binding { asksRemoval != nil } set: { if !$0 { asksRemoval = nil } }, titleVisibility: .visible, presenting: asksRemoval) { plan in
            Button("Delete the goal", role: .destructive) { stores.goals.remove(plan.id) }
        } message: { _ in Text("The goal and its ticked days are deleted. Your logs stay.") }
        .onChange(of: links.pendingFeature, initial: true) { _, _ in follow() }
        .onChange(of: stores.goals.news.first { $0.kind == .finished(isReached: true) }?.id, initial: true) { _, _ in
            reached = stores.goals.news.first { $0.kind == .finished(isReached: true) }
        }
    }

    private func follow() {
        switch links.pendingFeature {
        case .goals: links.pendingFeature = nil
        case .goal(let id):
            chosen = id
            links.pendingFeature = nil
        default: break
        }
    }

    /// Before the first goal: what it will look like, and the four ways to begin.
    @ViewBuilder private var first: some View {
        let palette = Look.shared.palette
        EmptyPicture(picture: .pentagon(size: 9, core: 1, parts: [.init(.sleep, 0), .init(.energy, 0), .init(.protein, 0), .init(.training, 0), .init(.goalStep, 0)], body: [], palette: palette),
                     sentence: "Pick one thing to get better at. Atlas plans the weeks and tells you each day what to do.")
    }

    private func menu(_ plan: GoalPlan) -> some View {
        Menu {
            if case .paused = plan.state {
                Button("Continue", systemImage: "play") { stores.goals.resume(plan.id) }
            } else {
                Button("Take a break", systemImage: "pause") { stores.goals.pause(plan.id) }
            }
            if !plan.leads, plans.count > 1 { Button("Show it on Today", systemImage: "pentagon") { stores.goals.lead(plan.id) } }
            Button("End the goal", systemImage: "flag.slash") { asksEnd = plan }
            Button("Delete the goal", systemImage: "trash", role: .destructive) { asksRemoval = plan }
        } label: {
            Label("Goal options", systemImage: "ellipsis")
        }
    }
}

/// Everything else with a target: other goals, weekly targets, races, climbing projects and the goals of before.
private struct GoalList: View {
    let stores: AthleteStores
    let plan: GoalPlan?
    let choose: (UUID) -> Void
    let start: (GoalStart.First) -> Void

    private var canEdit: Bool { stores.sharing.scope.canEdit }

    var body: some View {
        if canEdit, stores.goals.plans.count < Goal.maximum {
            AtlasSection(plan == nil ? "Start with" : "Another goal") {
                VStack(spacing: 0) {
                    ForEach(GoalStart.First.allCases) { item in
                        Button { start(item) } label: { AtlasRow(item.title, detail: item.detail, opens: true) { PartBadge(role: item.role, symbol: item.symbol) } }
                            .buttonStyle(PressStyle())
                            .accessibilityIdentifier("goal.start.\(item.rawValue)")
                    }
                }
            }
        }
        targets
        AtlasSection("Also here") {
            VStack(spacing: 0) {
                let race = stores.endurance.nextRace
                NavigationLink { SeasonPage(stores: stores) } label: {
                    AtlasRow("Races and season", detail: race.map { $0.race.name } ?? "No race planned", value: race.map { $0.days == 0 ? "Today" : $0.days == 1 ? "Tomorrow" : "\($0.days) days" }, opens: true)
                }
                NavigationLink { ProjectShelf(stores: stores) } label: {
                    let count = stores.climbing.projects.count
                    AtlasRow("Climbing projects", detail: count == 0 ? "No project yet" : nil, value: count == 0 ? nil : "\(count)", opens: true)
                }
                if !stores.goals.ended.isEmpty {
                    NavigationLink { PastGoals(stores: stores) } label: { AtlasRow("Past goals", value: "\(stores.goals.ended.count)", opens: true) }
                }
            }
            .buttonStyle(PressStyle())
        }
    }

    @ViewBuilder private var targets: some View {
        let goals = stores.standing.goals.filter { !$0.isPlanned }
        AtlasSection("Weekly targets") {
            VStack(spacing: 0) {
                ForEach(goals) { goal in
                    NavigationLink { StandingGoalPage(stores: stores, goal: goal) } label: {
                        AtlasRow(StandingWords.title(goal, stores), detail: StandingWords.progress(goal, stores), opens: true) {
                            DotPicture.Still(picture: .bar(goal.fraction ?? 0, StandingWords.role(goal), dots: 10, rows: 2, palette: Look.shared.palette), use: DisplayUse.now(false)).frame(width: 74)
                                .accessibilityHidden(true)
                        }
                    }
                }
                if goals.isEmpty { Text("Set how often you want to train or how far you want to run.").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary).frame(maxWidth: .infinity, alignment: .leading) }
                if canEdit { NavigationLink { NewTargetPage(stores: stores) } label: { AtlasRow("Add a target", opens: true) } }
            }
            .buttonStyle(PressStyle())
            if stores.standing.problem != nil { LoadRetry("Couldn’t load every target.") { await stores.standing.load() } }
        }
    }
}

/// Goals that ended, with the pentagon they had.
struct PastGoals: View {
    let stores: AthleteStores

    var body: some View {
        AtlasPage {
            VStack(spacing: 0) {
                ForEach(stores.goals.ended) { plan in
                    NavigationLink {
                        AtlasPage { GoalPage(stores: stores, plan: plan) }
                            .navigationTitle(GoalWords.name(plan, stores)).pageSubtitle(GoalWords.place(plan)).navigationBarTitleDisplayMode(.inline)
                    } label: {
                        AtlasRow(GoalWords.name(plan, stores), detail: "\(GoalWords.place(plan)), \(plan.weeks.filter { $0.result == .reached }.count) of \(plan.weeks.count) weeks", opens: true) {
                            DotPicture.Still(picture: .goal(plan, palette: Look.shared.palette), use: DisplayUse.now(false)).frame(width: 56, height: 56)
                        }
                    }
                    .buttonStyle(PressStyle())
                }
            }
        }
        .navigationTitle("Past goals").navigationBarTitleDisplayMode(.inline)
    }
}
