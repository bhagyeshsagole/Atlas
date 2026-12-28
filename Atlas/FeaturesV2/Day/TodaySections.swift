import SwiftUI

/// What the day still holds, the useful things of this hour first. Everything rarer sits on the page behind the last row.
struct TodaySections: View {
    let stores: AthleteStores
    var isTraining = false
    let open: (DayForm) -> Void
    let unlogged: (UnloggedSession) -> Void
    let start: () -> Void
    @Environment(AppShell.self) private var shell: AppShell?

    var body: some View {
        SectionStack {
            TodayNotices(stores: stores, open: open, unlogged: unlogged)
            if stores.preferences.asksAboutPerson, stores.sharing.scope.canEdit { FactsAboutYou(stores: stores) }
            TodayBoxes(stores: stores, isTraining: isTraining, start: start)
            UpcomingEvent(stores: stores)
            if let shell { PinnedTemplates(account: shell.account) }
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

/// The ways to everything else that belongs to a day, each with what it says right now.
private struct TodayLinks: View {
    let stores: AthleteStores
    let open: (DayForm) -> Void
    @Environment(AppShell.self) private var shell: AppShell?
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let waiting = AppShell.waiting()
        AtlasSection("More") {
            SquareGrid(columns: type.isAccessibilitySize ? 1 : 2, tall: type.isAccessibilitySize ? 0 : 0.6) {
                NavigationLink(value: AppShell.Page.friends) { box("Friends", "person.2", .goalStep, waiting > 0 ? "\(waiting) new" : "Messages and their training") }.accessibilityIdentifier("today.friends")
                NavigationLink { RecoveryPage(stores: stores) } label: { box("Recovery", "waveform.path.ecg", .hrv, readings) }
                NavigationLink { SleepPage(stores: stores) } label: { box("Sleep", "moon", .sleep, stores.today.bedtime.map { "Bedtime \(Words.time($0))" } ?? "Nights and bedtime") }
                Button { open(.journal(.now)) } label: { box("Journal", "book.closed", .sleep, journal) }
                NavigationLink { WeightPage(stores: stores) } label: { box("Weight", "scalemass", .goalStep, stores.fuel.weightTrend.days.last.map { stores.strength.displayMass($0.kg) } ?? "Your trend") }
                if let shell { NavigationLink { HomeView(vm: shell.home, account: shell.account) } label: { box("Your week", "chart.bar", .training, "Health history and media") }.accessibilityIdentifier("today.more") }
            }
            .buttonStyle(PressStyle())
        }
    }

    private func box(_ title: String, _ symbol: String, _ role: DotRole, _ value: String) -> some View {
        SquareBox(title, symbol: symbol, role: role) { Text(value).font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary).lineLimit(3) }
    }

    /// The first reading that is off, or that all of them are normal.
    private var readings: String {
        guard let parts = stores.days.body.value?.parts, !parts.isEmpty else { return "HRV, pulse and breathing" }
        return parts.first { $0.reading != .normal }.map { "\($0.sign.title) \($0.word.lowercased())" } ?? "At your normal"
    }

    private var journal: String {
        let tags = stores.journal.entries(on: .now).map { $0.tag.rawValue.athleteTitle }
        return tags.isEmpty ? "Nothing noted today" : tags.formatted(.list(type: .and))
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
                Button { picks = true } label: { AtlasRow("Pin a group of routines", detail: "They appear here, ready to start.", opens: true) { PartBadge(role: .training, symbol: "folder") } }.buttonStyle(PressStyle())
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
