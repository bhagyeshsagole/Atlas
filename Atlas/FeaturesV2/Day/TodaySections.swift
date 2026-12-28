import SwiftUI

/// What the day still holds, the useful things of this hour first. Everything rarer sits on the page behind the last row.
struct TodaySections: View {
    let stores: AthleteStores
    var isTraining = false
    let open: (DayForm) -> Void
    let unlogged: (UnloggedSession) -> Void
    @Environment(AppShell.self) private var shell: AppShell?

    var body: some View {
        SectionStack {
            TodayNotices(stores: stores, open: open, unlogged: unlogged)
            if stores.preferences.asksAboutPerson, stores.sharing.scope.canEdit { FactsAboutYou(stores: stores) }
            if let shell { PinnedTemplates(account: shell.account) }
            UpcomingEvent(stores: stores)
            if stores.preferences.current.tracksFood { TodayMeals(stores: stores, open: open) }
            TimelineView(.everyMinute) { DayLine(stores: stores, now: $0.date) }
            TodayLinks(stores: stores, open: open)
        }
    }
}

/// For accounts from before Atlas asked. It goes away after the answer.
private struct FactsAboutYou: View {
    let stores: AthleteStores
    @State private var isOpen = false

    var body: some View {
        Button { isOpen = true } label: {
            AtlasRow("Add a few facts about you", detail: "Sex, year of birth and height, for the colors, rankings and safe goals", opens: true) { PartBadge(role: .goalStep, symbol: "person") }
        }
        .buttonStyle(PressStyle()).accessibilityIdentifier("today.about")
        .sheet(isPresented: $isOpen) {
            NavigationStack {
                AboutYouPage(stores: stores).toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { isOpen = false } } }
            }
            .presentationDetents([.medium, .large]).presentationBackground { AtlasRoom(isCalm: true) }
        }
    }
}

/// Things that need an answer: failed reads, waiting changes, modes, and a workout that only a device knows.
private struct TodayNotices: View {
    let stores: AthleteStores
    let open: (DayForm) -> Void
    let unlogged: (UnloggedSession) -> Void
    @Environment(AppShell.self) private var shell: AppShell?

    private var missing: [String] {
        guard let home = shell?.home else { return [] }
        var parts: [String] = []
        if home.failed.contains(.recovery) { parts.append("saved recovery readings") }
        if home.failed.contains(.week) { parts.append("this week’s workouts") }
        if home.failed.contains(.history) { parts.append("workout history") }
        if home.nutritionService.failed.contains(.meals) { parts.append("today’s meals") }
        if home.nutritionService.failed.contains(.goals) { parts.append("nutrition goals") }
        return parts
    }

    var body: some View {
        let sync = stores.sync, hasChanges = sync.waiting > 0 || sync.isOffline || sync.isWaitingForServer || !sync.refused.isEmpty
        VStack(spacing: 0) {
            if let session = stores.sessions.unlogged, stores.sharing.scope.canEdit {
                HStack(spacing: 8) {
                    Button { unlogged(session) } label: {
                        AtlasRow("\(session.sourceName(stores)) saw \(session.minutes) minutes of \(session.discipline.activity)", detail: "Add it to your log?", opens: true) { PartBadge(role: .training, symbol: session.discipline.symbol) }
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityIdentifier("today.unlogged")
                    Button("Not a workout", systemImage: "xmark") { withAnimation(.smooth) { stores.sessions.dismiss(session) } }
                        .labelStyle(TapIcon()).buttonStyle(PressStyle())
                }
            }
            ForEach(stores.recovery.activeModes) { mode in
                Button { open(.modes) } label: {
                    AtlasRow(mode.kind.title, detail: "Since \(mode.start.formatted(.dateTime.month().day()))", opens: true) { PartBadge(role: .hrv, symbol: "bandage") }
                }
                .buttonStyle(PressStyle())
            }
            if !missing.isEmpty {
                LoadRetry("Couldn’t load \(missing.formatted(.list(type: .and))).") {
                    guard let shell else { return }
                    await shell.home.refresh(userId: shell.account)
                    if shell.home.failed.contains(.history) { await shell.home.checkHasWorkoutData(userId: shell.account) }
                }
            }
            if hasChanges {
                NavigationLink { WaitingChanges(sync: sync) } label: { ChangesStatus(sync: sync).font(.subheadline).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading) }.buttonStyle(PressStyle())
            }
        }
    }
}

extension Discipline {
    /// Inside a sentence: "52 minutes of lifting".
    var activity: String {
        switch self {
        case .lifting: "lifting"
        case .running: "running"
        case .cycling: "cycling"
        case .swimming: "swimming"
        case .bouldering, .ropeClimbing: "climbing"
        case .triathlon: "training"
        }
    }
}

extension UnloggedSession {
    @MainActor func sourceName(_ stores: AthleteStores) -> String {
        source == .whoop ? "Your WHOOP" : source == .appleWatch ? "Your Apple Watch" : stores.recovery.name(of: source) ?? "Your device"
    }
}

/// A workout from a device, with the sets that only the person knows.
struct UnloggedForm: View {
    let stores: AthleteStores
    let session: UnloggedSession
    @State private var title = ""
    @State private var failed = false
    @State private var saved: UUID?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            AtlasForm {
                Section {
                    Figure(value: Words.minutes(session.minutes), note: session.discipline.activity)
                    LabeledContent("Start", value: session.start.formatted(date: .abbreviated, time: .shortened))
                    LabeledContent("End", value: Words.time(session.end))
                    if let km = session.distanceKm, km > 0 { LabeledContent("Distance", value: GoalWords.distance(km * 1_000)) }
                    if let kcal = session.energyKcal, kcal > 0 { LabeledContent("Energy", value: "\(Words.whole(kcal)) kcal") }
                    TextField("Name", text: $title)
                } footer: { Text("Measured by \(session.sourceName(stores).replacingOccurrences(of: "Your", with: "your")).") }
                if failed { Section { Text("Couldn’t save the workout. Your entry is still here.") } }
                Section {
                    Button("Add to my log") { save() }.accessibilityIdentifier("unlogged.save")
                    if session.discipline == .lifting || session.discipline == .bouldering || session.discipline == .ropeClimbing {
                        Text(session.discipline == .lifting ? "You can add the sets on the workout’s page under Progress." : "You can add the climbs on the workout’s page under Progress.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
                    }
                    Button("It wasn’t a workout", role: .destructive) {
                        stores.sessions.dismiss(session)
                        dismiss()
                    }
                }
            }
            .navigationTitle("Add this workout").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .tint(AtlasDesign.Ink.primary)
        .onAppear { if title.isEmpty { title = session.discipline.displayTitle } }
    }

    private func save() {
        do {
            _ = try stores.sessions.add(session, title: title.trimmed.isEmpty ? session.discipline.displayTitle : title.trimmed)
            HapticPlayer.shared.play(.confirm)
            dismiss()
        } catch { failed = true }
    }
}

/// Today's meals in a few rows, with the way to everything about food.
private struct TodayMeals: View {
    let stores: AthleteStores
    let open: (DayForm) -> Void

    var body: some View {
        let meals = stores.fuel.meals.filter { Calendar.current.isDateInToday($0.date) }.sorted { $0.date < $1.date }
        AtlasSection("Meals") {
            VStack(spacing: 0) {
                ForEach(meals.suffix(4)) { meal in
                    AtlasRow(meal.name, detail: meal.mealType.capitalizedFirst, value: meal.kcal.map { "\($0.formatted()) kcal" })
                }
                if meals.isEmpty { Text("Nothing logged yet. Tap the energy corner to add a meal.").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary).frame(maxWidth: .infinity, alignment: .leading) }
                if meals.count > 4 { Text("and \(meals.count - 4) earlier").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8) }
            }
        } more: { NavigationLink("All food", value: AppShell.Page.nutrition).accessibilityIdentifier("today.food") }
    }
}

/// The ways to everything else that belongs to a day.
private struct TodayLinks: View {
    let stores: AthleteStores
    let open: (DayForm) -> Void
    @Environment(AppShell.self) private var shell: AppShell?

    var body: some View {
        let waiting = AppShell.waiting()
        AtlasSection("More") {
            VStack(spacing: 0) {
                NavigationLink(value: AppShell.Page.friends) { AtlasRow("Friends and messages", value: waiting > 0 ? "\(waiting) new" : nil, opens: true) }.accessibilityIdentifier("today.friends")
                NavigationLink { RecoveryPage(stores: stores) } label: { AtlasRow("Recovery", opens: true) }
                NavigationLink { SleepPage(stores: stores) } label: { AtlasRow("Sleep and bedtime", value: stores.today.bedtime.map(Words.time), opens: true) }
                Button { open(.journal(.now)) } label: { AtlasRow("Journal", detail: journal, opens: true) }
                if let shell { NavigationLink { HomeView(vm: shell.home, account: shell.account) } label: { AtlasRow("This week, health history and media", opens: true) }.accessibilityIdentifier("today.more") }
            }
            .buttonStyle(PressStyle())
        }
    }

    private var journal: String? {
        let tags = stores.journal.entries(on: .now).map { $0.tag.rawValue.athleteTitle }
        return tags.isEmpty ? nil : tags.formatted(.list(type: .and))
    }
}

/// The groups someone pinned, to start a workout in two taps.
struct PinnedTemplates: View {
    let account: UUID
    @State private var ids: [String] = []
    @State private var picks = false
    @State private var edits: WorkoutTemplate?
    @State private var service = ExerciseService.shared
    @Environment(WorkoutSessionManager.self) private var workout: WorkoutSessionManager?
    @Environment(ClimbingSessionManager.self) private var climb: ClimbingSessionManager?
    @Environment(\.atlasPreviewMode) private var isPreview

    private var groups: [TemplateGroup] { ids.compactMap(UUID.init).compactMap { id in service.templateGroups.first { $0.id == id } } }

    var body: some View {
        SectionStack {
            ForEach(groups) { group in
                HomeTemplateGroupSection(group: group, templates: service.templates(in: group), onChange: { picks = true }, onRemove: { pin(ids.filter { UUID(uuidString: $0) != group.id }) }, onStart: start, onEdit: { edits = $0 })
            }
            if groups.isEmpty, !service.templateGroups.isEmpty {
                Button { picks = true } label: { AtlasRow("Pin a workout group", detail: "Its templates appear here.", opens: true) { PartBadge(role: .training, symbol: "folder") } }.buttonStyle(PressStyle())
            }
        }
        .task(id: account) {
            guard !isPreview else { return }
            await service.loadTemplates(userId: account)
            restore()
        }
        .onChange(of: service.templateGroups.map(\.id)) { restore() }
        .task(id: ids) {
            guard !isPreview else { return }
            for template in groups.flatMap({ service.templates(in: $0) }) { _ = await service.loadTemplateDetail(templateId: template.id) }
        }
        .sheet(isPresented: $picks) {
            HomeTemplateGroupPickerSheet(userId: account, selectedGroupIds: Binding { ids } set: { pin($0) }).presentationBackground { AtlasRoom(isCalm: true) }
        }
        .navigationDestination(item: $edits) { TemplateDetailView(templateId: $0.id, userId: account) }
    }

    private func restore() { ids = PinnedTemplateGroups(account: account).pinned(among: service.templateGroups).map(\.id.atlasId) }

    private func pin(_ new: [String]) {
        var seen: Set<UUID> = []
        PinnedTemplateGroups(account: account).pin(new.compactMap(UUID.init).filter { seen.insert($0).inserted }.compactMap { id in service.templateGroups.first { $0.id == id } })
        restore()
    }

    private func start(_ template: WorkoutTemplate) {
        if workout?.isSessionActive == true { workout?.resume(); return }
        if climb?.isSessionActive == true { climb?.resume(); return }
        guard let workout else { return }
        let logger = WorkoutLoggerService(name: template.name, workoutType: template.workout_type, workoutSubtype: template.workout_subtype, templateId: template.id)
        logger.startTimer()
        workout.startSession(logger)
        Task { await logger.loadTemplateExercises(templateId: template.id, userId: account) }
    }
}
