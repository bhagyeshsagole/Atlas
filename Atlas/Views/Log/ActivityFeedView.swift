import OSLog
import SwiftUI
import Supabase
import AppIntents

// MARK: - ActivityFeedView

struct ActivityFeedView: View {
    let userId: UUID

    /// "all" or a kind of training such as "lift".
    private struct ActivityTypeFilter: Identifiable, Equatable {
        let id: String
        var title: String { WorkoutLook.group(id) }
        static let all = ActivityTypeFilter(id: "all")
        static func from(workoutType: String) -> ActivityTypeFilter { .init(id: WorkoutLook.group(workoutType) == "Other" ? "other" : workoutType) }
    }

    @State private var service = WorkoutFeedService.shared
    private let historyRouter = HistoryRouter.shared
    @State private var selectedWorkout: WorkoutFeedItem? = nil
    @State private var failedDelete: WorkoutFeedItem?
    @State private var deleting = false
    @State private var workoutToDelete: WorkoutFeedItem? = nil
    @State private var showDeleteConfirm = false
    @State private var workoutToShare: WorkoutShareID? = nil

    struct WorkoutShareID: Identifiable { let id: String }
    @State private var mergeAtlasItem: WorkoutFeedItem? = nil
    @State private var dismissedSuggestions: Set<UUID> = []
    @State private var runPromptItem: WorkoutFeedItem? = nil
    @State private var linkedHealth: WorkoutFeedItem?
    @State private var linkedContext: AtlasWorkoutContext?
    @State private var linkedRun: WorkoutFeedService.RunDetailsContext?
    @State private var routeFailed = false
    @State private var workoutMissing = false
    @State private var resolvingLink = false
    private var pendingID: UUID? { deepLinkRouter.pendingWorkoutID }
    private var pendingStart: Date? { deepLinkRouter.pendingWorkoutStart }
    @State private var promptedRunIds: Set<UUID> = []
    @State private var selectedFilter: ActivityTypeFilter = ActivityTypeFilter.all
    @State private var searchText = ""
    @State private var deepLinkRouter = AppDeepLinkRouter.shared
    @Environment(UserPreferences.self) private var prefs

    // Derived from service.feedItems / selectedFilter / dismissedSuggestions only —
    // cached in @State and recomputed via .onChange on those specific inputs, instead
    // of as computed properties that re-run on every body pass (including unrelated
    // @State changes like opening a detail sheet or confirming a delete).
    @State private var mergeSuggestions: [WorkoutFeedItem] = []
    @State private var availableFilters: [ActivityTypeFilter] = [ActivityTypeFilter.all]
    @State private var filteredFeedItems: [WorkoutFeedItem] = []
    /// Sessions that this phone saved and the server doesn't have yet.
    @State private var unsent: [WorkoutFeedItem] = []
    @Environment(AthleteSession.self) private var session

    var body: some View {
        feedContent
            .atlasRoom()
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    if routeFailed { LoadRetry("Couldn’t open this workout.") { await openWorkoutLink() } }
                    if let target = failedDelete { LoadRetry("Couldn’t delete \(target.title).") { await delete(target) } }
                    if service.loadFailed { LoadRetry("Couldn’t load workouts from Atlas.") { await service.refresh(userId: userId) } }
                }
                .padding(.horizontal, AtlasDesign.Space.gutter)
            }
            .navigationTitle("Workout history")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "Search workouts or exercises")
            .toolbar { toolbarContent }
            .navigationDestination(item: $selectedWorkout) { item in
                WorkoutDetailView(item: item, userId: userId) { Task { await service.loadFeed(userId: userId) } }
            }
            .alert("Delete this workout?", isPresented: $showDeleteConfirm) {
                Button("Delete", role: .destructive) {
                    guard let target = workoutToDelete else { return }
                    Task { await delete(target) }
                    workoutToDelete = nil
                }
                Button("Cancel", role: .cancel) { workoutToDelete = nil }
            } message: { Text("This cannot be undone.") }
            .refreshable {
                await service.refresh(userId: userId)
                evaluateRunPrompt()
            }
            .sheet(item: $workoutToShare) { ShareWorkoutSheet(workoutId: $0.id).presentationBackground { AtlasRoom(isCalm: true) } }
            .sheet(item: $mergeAtlasItem) { atlasItem in
                LinkHealthWorkoutSheet(atlasItem: atlasItem, candidates: service.mergeCandidates(for: atlasItem), userId: userId) { mergeAtlasItem = nil }
                    .presentationBackground { AtlasRoom(isCalm: true) }
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .sheet(item: $linkedHealth) { workout in
                AddContextSheet(hkWorkout: workout, userId: userId, existingContext: linkedContext) {
                    linkedHealth = nil
                    Task { await service.refresh(userId: userId) }
                }
                .presentationBackground { AtlasRoom(isCalm: true) }
            }
            .sheet(item: $runPromptItem, onDismiss: { linkedRun = nil }) { runItem in
                RunDetailsSheet(item: runItem, initialSubtype: linkedRun?.workoutSubtype, initialNotes: linkedRun?.notes ?? "") { subtype, notes in
                    try await service.saveRunDetails(for: runItem, userId: userId, workoutSubtype: subtype, notes: notes)
                    await service.refresh(userId: userId)
                }
                .presentationBackground { AtlasRoom(isCalm: true) }
            }
        .task {
            await service.loadFeedIfNeeded(userId: userId)
            if pendingID != nil || pendingStart != nil { await openWorkoutLink() }
            else { evaluateRunPrompt() }
            applyPendingHistoryFilter()
            await catchUp()
        }
        .onChange(of: session.stores?.sync.waiting) { _, _ in Task { await catchUp() } }
        .onAppear {
            applyPendingHistoryFilter()
            if let term = deepLinkRouter.pendingSearchTerm {
                searchText = term
                deepLinkRouter.pendingSearchTerm = nil
            }
            refreshDerivedFeedState()
        }
        .onChange(of: pendingID) { _, id in if id != nil { Task { await openWorkoutLink() } } }
        .onChange(of: pendingStart) { _, start in if start != nil { Task { await openWorkoutLink() } } }
        .onChange(of: service.isLoading) { _, loading in
            if !loading && (pendingID != nil || pendingStart != nil) { Task { await openWorkoutLink() } }
        }
        .alert("Couldn’t find this workout", isPresented: $workoutMissing) {
            Button("Stay in history", role: .cancel) {}
        }
        .onChange(of: historyRouter.pendingFilterType) { _, _ in applyPendingHistoryFilter() }
        .onChange(of: service.feedItems) { _, _ in refreshDerivedFeedState() }
        .onChange(of: selectedFilter) { _, _ in refreshDerivedFeedState() }
        .onChange(of: dismissedSuggestions) { _, _ in refreshDerivedFeedState() }
        .onChange(of: searchText) { _, _ in refreshDerivedFeedState() }
        .onChange(of: deepLinkRouter.pendingSearchTerm) { _, term in
            guard let term else { return }
            searchText = term
            deepLinkRouter.pendingSearchTerm = nil
        }
    }

    private func applyPendingHistoryFilter() {
        guard let type = historyRouter.pendingFilterType else { return }
        withAnimation(.smooth(duration: 0.25)) { selectedFilter = .from(workoutType: type) }
        historyRouter.pendingFilterType = nil
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if let stores = AthleteSession.shared.stores, stores.account == userId {
            ToolbarItem(placement: .topBarTrailing) { TrainingTools(stores: stores) }
        }
    }

    // MARK: - Merge Suggestions

    /// Recomputes the three feed-derived collections. Call whenever one of their
    /// real inputs (service.feedItems, selectedFilter, dismissedSuggestions) changes.
    private func refreshDerivedFeedState() {
        mergeSuggestions = service.feedItems.filter { item in
            guard item.source == .atlas, !item.isMerged, !dismissedSuggestions.contains(item.id) else { return false }
            return !service.candidateHKMatches(for: item).isEmpty
        }

        let known = Set(service.feedItems.map(\.id)), own = unsent.filter { !known.contains($0.id) }
        let items = own.isEmpty ? service.feedItems : (service.feedItems + own).sorted { $0.startedAt > $1.startedAt }
        var seen: [String: Date] = [:]
        for item in items {
            let t = item.workoutType
            if seen[t] == nil { seen[t] = item.startedAt }
            else if item.startedAt > seen[t]! { seen[t] = item.startedAt }
        }
        let sorted = seen
            .sorted { $0.value > $1.value }
            .map { ActivityTypeFilter.from(workoutType: $0.key) }
        availableFilters = [ActivityTypeFilter.all] + sorted

        let byType = selectedFilter.id != "all"
            ? items.filter { $0.workoutType == selectedFilter.id }
            : items
        let term = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        filteredFeedItems = term.isEmpty ? byType : byType.filter { item in
            item.title.localizedCaseInsensitiveContains(term)
                || item.workoutType.localizedCaseInsensitiveContains(term)
        }
    }

    /// A session goes to the server on its own a moment after it was saved, or when the connection returns.
    /// The feed only knows the server, so until then the list takes the session from this phone.
    private func catchUp() async {
        guard let stores = session.stores, stores.account == userId, !service.isLoading else { return }
        let waiting = await stores.sync.waitingIDs(Tables.workouts.name), known = Set(service.feedItems.map(\.id)), rows = stores.history.current
        let own = rows.workouts.filter { !known.contains($0.id) }
        if own.contains(where: { !waiting.contains("\($0.id)") }) { await service.refresh(userId: userId) }
        unsent = own.filter { waiting.contains("\($0.id)") }.map { WorkoutFeedItem($0, in: rows) }
        refreshDerivedFeedState()
    }

    private func delete(_ target: WorkoutFeedItem) async {
        guard !deleting else { return }
        deleting = true
        defer { deleting = false }
        do {
            try await service.deleteWorkout(workoutId: target.id, userId: userId)
            failedDelete = nil
            unsent.removeAll { $0.id == target.id }
            refreshDerivedFeedState()
            await AthleteSession.shared.stores?.history.load(force: true)
        } catch {
            if !error.isCancellation { failedDelete = target }
        }
    }

    private func openWorkoutLink() async {
        guard !service.isLoading, !resolvingLink, pendingID != nil || pendingStart != nil else { return }
        let id = pendingID, start = pendingStart
        resolvingLink = true
        routeFailed = false
        defer {
            resolvingLink = false
            if !routeFailed && !Task.isCancelled && (pendingID != nil || pendingStart != nil) {
                Task { await openWorkoutLink() }
            }
        }
        let details = WorkoutDetails(account: userId, client: SupabaseService.shared.client)
        do {
            if let id {
                var match = service.feedItems.first { $0.source == .atlas && $0.id == id }
                if match == nil, let saved = try await details.workout(id), let date = saved.startedAt {
                    let blocks = saved.exercises
                    match = WorkoutFeedItem(
                        id: id, workoutType: saved.workout_type, workoutSubtype: saved.workout_subtype,
                        title: saved.title ?? WorkoutFeedService.defaultTitle(type: saved.workout_type, subtype: saved.workout_subtype),
                        startedAt: date, endedAt: saved.ended_at.flatMap { Timestamp.date($0) },
                        durationSeconds: saved.duration_seconds, caloriesBurned: saved.calories_burned,
                        source: .atlas, runStats: saved.run,
                        liftStats: blocks.isEmpty ? nil : LiftStats(exerciseCount: blocks.count,
                                                                     totalSets: blocks.flatMap(\.sets).count),
                        notes: saved.notes, appleHealthId: saved.apple_health_id
                    )
                }
                guard pendingID == id, !Task.isCancelled else { return }
                deepLinkRouter.pendingWorkoutID = nil
                selectedWorkout = match
                workoutMissing = match == nil
            } else if let start {
                let matches: (WorkoutFeedItem) -> Bool = {
                    $0.source == .healthKit && abs($0.startedAt.timeIntervalSince(start)) < 1
                }
                var match = service.feedItems.first(where: matches)
                if match == nil {
                    let workouts = await HealthKitService.shared.fetchWorkouts(inMonth: start)
                    match = workouts.first(where: matches)
                }
                guard pendingStart == start, !Task.isCancelled else { return }
                if let match {
                    let saved = try await details.workout(health: match.id)
                    guard pendingStart == start, !Task.isCancelled else { return }
                    if match.workoutType == "run" {
                        if let saved {
                            guard let context = await service.fetchRunDetailsContext(for: match, userId: userId),
                                  context.workoutId == saved.id else { throw WorkoutDetails.Failure.notFound }
                            linkedRun = context
                        } else { linkedRun = nil }
                        promptedRunIds.insert(match.id)
                        runPromptItem = match
                    } else {
                        linkedContext = saved.map(AtlasWorkoutContext.init(saved:))
                        linkedHealth = match
                    }
                } else { workoutMissing = true }
                deepLinkRouter.pendingWorkoutStart = nil
            }
        } catch {
            if !error.isCancellation { routeFailed = true }
        }
    }

    private func evaluateRunPrompt() {
        guard pendingID == nil, pendingStart == nil, !resolvingLink,
              linkedHealth == nil, runPromptItem == nil, selectedWorkout == nil else { return }
        let cutoff = Calendar.current.date(byAdding: .hour, value: -24, to: Date()) ?? Date.distantPast
        if let candidate = service.feedItems.first(where: { item in
            item.workoutType == "run"
            && item.source == .healthKit
            && item.startedAt >= cutoff
            && !promptedRunIds.contains(item.id)
        }) {
            promptedRunIds.insert(candidate.id)
            runPromptItem = candidate
        }
    }

    // MARK: - Feed Content

    @ViewBuilder private var feedContent: some View {
        if service.feedItems.isEmpty, unsent.isEmpty, service.isLoading || service.loadFailed {
            ScrollView { DotView(picture: .weeks(Array(repeating: 0, count: 12), palette: Look.shared.palette)).padding(AtlasDesign.Space.gutter).accessibilityLabel(service.isLoading ? "Loading workouts" : "Workouts not loaded") }
        } else if service.feedItems.isEmpty, unsent.isEmpty {
            ScrollView {
                EmptyPicture(picture: .weeks(Array(repeating: 0, count: 12), palette: Look.shared.palette), sentence: "Your workouts from Atlas, Apple Health and WHOOP appear here.", action: "Start a workout") {
                    AppDeepLinkRouter.shared.go(to: .open(.startWorkout(type: "lift")))
                }
                .padding(AtlasDesign.Space.gutter)
            }
        } else {
            List {
                Group {
                    if searchText.isEmpty, selectedFilter == .all { HistoryLead().padding(.bottom, AtlasDesign.Space.tight) }
                    filterRow
                    if selectedFilter == .all, !mergeSuggestions.isEmpty { mergeRow }
                }
                .listRowSeparator(.hidden)
                ForEach(months, id: \.month) { group in
                    Section {
                        ForEach(group.items) { item in feedItemRow(item).tag(item) }
                    } header: {
                        Text(group.month.formatted(.dateTime.month(.wide).year())).font(AtlasDesign.TypeStyle.heading).foregroundStyle(AtlasDesign.Ink.primary).textCase(nil)
                    }
                    .listRowSeparator(.hidden)
                }
                if filteredFeedItems.isEmpty { Text(searchText.isEmpty ? "No workouts of this kind yet." : "No workout matches your search.").foregroundStyle(AtlasDesign.Ink.secondary).listRowSeparator(.hidden).listRowBackground(Color.clear) }
                if service.hasMore {
                    Text(service.isLoadingMore ? "Loading older workouts" : " ").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary).frame(maxWidth: .infinity)
                        .listRowSeparator(.hidden).listRowBackground(Color.clear)
                        .onAppear { Task { await service.loadMore(userId: userId) } }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 1)
            .appEntityIdentifier(forSelectionType: WorkoutFeedItem.self) { EntityIdentifier(for: WorkoutEntity.self, identifier: $0.id) }
        }
    }

    private var months: [(month: Date, items: [WorkoutFeedItem])] {
        let calendar = Calendar.current
        return Dictionary(grouping: filteredFeedItems) { calendar.dateInterval(of: .month, for: $0.startedAt)?.start ?? $0.startedAt }.sorted { $0.key > $1.key }.map { ($0.key, $0.value) }
    }

    private var filterRow: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(availableFilters) { filter in
                    Button(filter.title) { withAnimation(.smooth(duration: 0.2)) { selectedFilter = filter } }.buttonStyle(ChipStyle(isOn: selectedFilter == filter))
                }
            }
            .padding(.horizontal, AtlasDesign.Space.gutter)
        }
        .scrollIndicators(.hidden)
        .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
    }

    // MARK: - Rows

    private func feedItemRow(_ item: WorkoutFeedItem) -> some View {
        let candidates = item.source == .atlas && !item.isMerged ? service.mergeCandidates(for: item) : []
        return HStack(spacing: 4) {
            Button { selectedWorkout = item } label: { WorkoutLine(type: item.workoutType, title: item.title, detail: detail(item), value: value(item)) }
                .buttonStyle(PressStyle()).accessibilityHint("Shows workout details")
            if !candidates.isEmpty {
                Button("Link \(item.title) with Apple Health", systemImage: "link") { mergeAtlasItem = item }.labelStyle(TapIcon()).buttonStyle(PressStyle())
            }
        }
        .listRowInsets(EdgeInsets(top: 0, leading: AtlasDesign.Space.gutter, bottom: 0, trailing: AtlasDesign.Space.gutter))
        .listRowBackground(Color.clear)
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            if item.source == .atlas {
                Button("Delete", systemImage: "trash", role: .destructive) {
                    workoutToDelete = item
                    showDeleteConfirm = true
                }
                .tint(AtlasDesign.Ink.warning)
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            if item.source == .atlas {
                Button("Share", systemImage: "square.and.arrow.up") { workoutToShare = WorkoutShareID(id: item.id.uuidString.lowercased()) }.tint(AtlasDesign.Ink.primary)
            }
        }
    }

    private func detail(_ item: WorkoutFeedItem) -> String {
        var parts = ["\(item.startedAt.formatted(.dateTime.weekday(.abbreviated).day())), \(Words.time(item.startedAt))"]
        if value(item) != nil, let length = WorkoutLook.length(item.durationSeconds), length != value(item) { parts.append(length) }
        if let pace = item.runStats?.avgPaceSecPerKm { parts.append(prefs.displayPace(pace)) }
        if item.isMerged { parts.append("with Apple Health") } else if item.source == .healthKit { parts.append("from Apple Health") }
        return parts.joined(separator: ", ")
    }

    /// The one number that says most about this kind of workout.
    private func value(_ item: WorkoutFeedItem) -> String? {
        if let run = item.runStats, run.distanceKm > 0 { return prefs.displayDistance(run.distanceKm) }
        if let lift = item.liftStats, lift.totalSets > 0 { return "\(lift.totalSets) \(lift.totalSets == 1 ? "set" : "sets")" }
        return WorkoutLook.length(item.durationSeconds)
    }

    private var mergeRow: some View {
        HStack(spacing: 4) {
            AtlasRow("\(mergeSuggestions.count == 1 ? "1 workout" : "\(mergeSuggestions.count) workouts") can be linked with Apple Health", detail: "Tap the link beside a workout, and both become one entry.") { Image(systemName: "link").frame(width: 28) }
            Button("Dismiss linking suggestions", systemImage: "xmark") { dismissedSuggestions.formUnion(mergeSuggestions.map(\.id)) }.labelStyle(TapIcon()).buttonStyle(PressStyle())
        }
        .listRowInsets(EdgeInsets(top: 0, leading: AtlasDesign.Space.gutter, bottom: 0, trailing: AtlasDesign.Space.tight)).listRowBackground(Color.clear)
    }
}

/// How often someone trained in the last twelve weeks.
private struct HistoryLead: View {
    @Environment(AthleteSession.self) private var session

    var body: some View {
        let calendar = Calendar.current, week = calendar.mondayWeek(of: .now)?.start ?? .now
        let starts = (0..<12).reversed().compactMap { calendar.date(byAdding: .weekOfYear, value: -$0, to: week) }
        let all = session.stores?.history.current.workouts ?? []
        let counts = starts.map { start in all.filter { calendar.mondayWeek(of: $0.startedAt)?.start == start }.count }
        let past = counts.dropLast().filter { $0 > 0 }.sorted(), now = counts.last ?? 0
        PageLead(picture: .weeks(counts, palette: Look.shared.palette), meaning: "Workouts in each of the last twelve weeks: \(counts.map(String.init).joined(separator: ", "))",
                 figure: "\(now)", note: now == 1 ? "workout this week" : "workouts this week",
                 sentence: past.count >= 3 ? "Your usual week has \(past[past.count / 2])." : nil, tallest: 110)
            .padding(.horizontal, AtlasDesign.Space.gutter)
            .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
    }
}

// MARK: - LinkHealthWorkoutSheet

private struct LinkHealthWorkoutSheet: View {
    let atlasItem: WorkoutFeedItem
    let candidates: [WorkoutFeedItem]
    let userId: UUID
    let onDismiss: () -> Void

    @State private var selectedCandidate: WorkoutFeedItem?
    @State private var isMerging = false
    @State private var mergeFailed = false
    @Environment(\.dismiss) private var dismiss

    private let service = WorkoutFeedService.shared

    init(atlasItem: WorkoutFeedItem, candidates: [WorkoutFeedItem], userId: UUID, onDismiss: @escaping () -> Void) {
        self.atlasItem = atlasItem
        self.candidates = candidates
        self.userId = userId
        self.onDismiss = onDismiss
        // Pre-select first HK candidate if available, otherwise first candidate
        let firstHK = candidates.first(where: { $0.source == .healthKit })
        self._selectedCandidate = State(initialValue: firstHK ?? candidates.first)
    }

    private var canMerge: Bool { selectedCandidate?.source == .healthKit && !isMerging }

    var body: some View {
        NavigationStack {
            AtlasPage {
                AtlasSection("In Atlas") { line(atlasItem, isOn: nil) }
                AtlasSection("In Apple Health") {
                    if candidates.isEmpty {
                        Text("No matching workouts in Apple Health within an hour of this one.").foregroundStyle(AtlasDesign.Ink.secondary)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(candidates) { candidate in
                                Button { selectedCandidate = candidate } label: { line(candidate, isOn: selectedCandidate?.id == candidate.id) }.buttonStyle(PressStyle())
                                if candidate.source == .atlas { Text("Two Atlas workouts can’t be linked yet.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary).frame(maxWidth: .infinity, alignment: .leading) }
                            }
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 12) {
                    if mergeFailed { Text("Couldn’t link these workouts. Check your connection and try again.").font(.subheadline) }
                    Button(isMerging ? "Linking" : "Link both workouts") { merge() }.buttonStyle(AtlasActionStyle(emphasis: .primary, showsProgress: isMerging)).disabled(!canMerge)
                    Text("Your sets stay, and heart rate and energy come from Apple Health.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
                }
            }
            .navigationTitle("Link with Apple Health").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                        onDismiss()
                    }
                }
            }
        }
        .tint(AtlasDesign.Ink.primary)
    }

    private func line(_ item: WorkoutFeedItem, isOn: Bool?) -> some View {
        HStack {
            WorkoutLine(type: item.workoutType, title: item.title, detail: [WorkoutLook.when(item.startedAt), WorkoutLook.length(item.durationSeconds)].compactMap(\.self).joined(separator: ", "),
                        value: item.caloriesBurned.flatMap { $0 > 0 ? "\(Int($0)) kcal" : nil }, opens: false)
            if let isOn { Image(systemName: isOn ? "checkmark.circle.fill" : "circle").font(.title3).accessibilityHidden(true) }
        }
        .accessibilityAddTraits(isOn == true ? .isSelected : [])
    }

    private func merge() {
        guard let hkItem = selectedCandidate, hkItem.source == .healthKit, !isMerging else { return }
        isMerging = true
        Task {
            defer { isMerging = false }
            do {
                try await service.mergeAtlasWithHealthKit(atlasId: atlasItem.id, hkItem: hkItem, userId: userId)
                await AthleteSession.shared.stores?.history.load(force: true)
                dismiss()
                onDismiss()
            } catch { mergeFailed = true }
        }
    }
}

// MARK: - WorkoutDetailView

struct WorkoutDetailView: View {
    let item: WorkoutFeedItem
    let userId: UUID
    let onContextSaved: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(UserPreferences.self) private var prefs
    @State private var atlasContext: AtlasWorkoutContext? = nil
    @State private var isLoadingContext = false
    @State private var showAddContext = false
    @State private var showDeleteContextAlert = false
    @State private var isDeletingContext = false

    // Atlas detail state
    @State private var atlasSetRows: [AtlasSetRow] = []
    @State private var climbLogs: [ClimbLogRow] = []
    @State private var linkedAvgHR: Int? = nil
    @State private var isLoadingAtlasSets = false
    @State private var showAtlasDeleteAlert = false
    @State private var showCopiedToast = false
    @State private var runDetailsContext: WorkoutFeedService.RunDetailsContext? = nil
    @State private var isLoadingRunDetails = false
    @State private var showRunDetailsSheet = false
    @State private var didAutoPromptRunDetails = false
    @State private var runStatsOverride: RunStats? = nil
    @State private var runGoals: [RunGoalType: RunGoal] = [:]
    @State private var liftGoalsByExercise: [UUID: LiftGoalSnapshot] = [:]
    @State private var selectedLiftGoalComparison: LiftGoalComparison? = nil
    @State private var selectedExerciseProgressItem: ExerciseProgressItem? = nil
    @State private var progressVM = ProgressViewModel()
    @State private var showWeightProgressSheet = false
    @State private var isOpeningWeightProgress = false
    @State private var displayTitle: String
    @State private var renameDraft: String
    @State private var showRenameAlert = false
    @State private var showShareSheet = false
    @State private var showPaper = false
    @State private var storedScorecard: WorkoutScorecard? = nil

    private let feedService = WorkoutFeedService.shared
    private var details: WorkoutDetails { WorkoutDetails(account: userId, client: SupabaseService.shared.client) }
    private var goals: Goals { Goals(account: userId, client: SupabaseService.shared.client) }
    @State private var missing = false
    /// The server doesn't have this workout yet.
    @State private var isWaiting = false
    @State private var loadFailed = false
    @State private var goalsFailed = false
    @State private var loadedDetails = false
    @State private var editing = false
    @State private var failedEdit: Edit?

    private enum Edit: String {
        case rename = "Couldn’t rename this workout."
        case delete = "Couldn’t delete this workout."
        case clear = "Couldn’t remove your saved exercises."
    }

    init(item: WorkoutFeedItem, userId: UUID, onContextSaved: @escaping () -> Void) {
        self.item = item
        self.userId = userId
        self.onContextSaved = onContextSaved
        _displayTitle = State(initialValue: item.title)
        _renameDraft = State(initialValue: item.title)
    }

    private var durationText: String { WorkoutLook.length(item.durationSeconds) ?? "--" }

    private var resolvedRunStats: RunStats? {
        runStatsOverride ?? item.runStats
    }

    var body: some View {
        AtlasPage {
            if missing {
                EmptyPicture(picture: .minutes(0, palette: Look.shared.palette), sentence: "This workout was deleted.", action: "Back to history") { dismiss() }
            } else {
                if isWaiting { Label("Saved on this phone. Atlas sends it when it reaches the server.", systemImage: "arrow.triangle.2.circlepath").font(.subheadline) }
                if loadFailed { LoadRetry("Couldn’t load workout details.") { await loadDetails(autoPrompt: false) } }
                if goalsFailed { LoadRetry("Couldn’t load goal progress.") { await loadGoals() } }
                if loadedDetails || !loadFailed {
                    lead
                    if item.source == .atlas {
                        atlasDetailContent
                        if !isWaiting, let stores = AthleteSession.shared.stores, stores.account == userId {
                            if stores.sharing.scope.canEdit { SessionHighlights(stores: stores, workout: item.id) }
                            ThreadButton(stores: stores, owner: userId, anchor: .workout(item.id))
                        }
                    } else {
                        hkDetailContent
                    }
                    if let stores = AthleteSession.shared.stores, stores.account == userId { StrapRecordLink(stores: stores, start: item.startedAt, seconds: Double(item.durationSeconds ?? 0)) }
                    ending
                }
            }
        }
        .overlay(alignment: .bottom) {
            if showCopiedToast {
                Text("Copied").font(.subheadline.weight(.medium)).foregroundStyle(AtlasDesign.Ink.onPrimary)
                    .padding(.horizontal, 18).padding(.vertical, 10).background(AtlasDesign.Ink.primary, in: Capsule())
                    .padding(.bottom, 24).transition(.move(edge: .bottom).combined(with: .opacity)).allowsHitTesting(false)
            }
        }
        .disabled(editing)
        .safeAreaInset(edge: .bottom) {
            if let failedEdit {
                LoadRetry(failedEdit.rawValue) { await apply(failedEdit) }.padding(.horizontal, AtlasDesign.Space.gutter)
            }
        }
        .navigationTitle(displayTitle)
        .pageSubtitle(WorkoutLook.when(item.startedAt))
        .appEntityIdentifier(EntityIdentifier(for: WorkoutEntity.self, identifier: item.id))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if item.source == .atlas {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if !isWaiting { Button("Share workout", systemImage: "square.and.arrow.up") { showShareSheet = true } }
                    Menu {
                        // Both change the server's copy, and it has none yet.
                        if item.workoutType != "run", !isWaiting { Button("Edit workout", systemImage: "square.and.pencil") { showAddContext = true } }
                        if !isWaiting {
                            Button("Rename", systemImage: "pencil") {
                                renameDraft = displayTitle
                                showRenameAlert = true
                            }
                        }
                        if !atlasSetRows.isEmpty { Button("Copy as text", systemImage: "doc.on.doc") { copyForStrava() } }
                        if !climbLogs.isEmpty { Button("Copy as text", systemImage: "doc.on.doc") { copyClimbs() } }
                        if item.workoutType == "lift", !atlasSetRows.isEmpty { Button("Print workout", systemImage: "printer") { showPaper = true } }
                        Button("Delete workout", systemImage: "trash", role: .destructive) { showAtlasDeleteAlert = true }
                    } label: { Label("Workout options", systemImage: "ellipsis") }
                }
            }
        }
        .navigationDestination(isPresented: $showPaper) {
            if let stores = AthleteSession.shared.stores, stores.account == userId { WorkoutPaper(stores: stores, workout: item.id, title: displayTitle) }
        }
        .sheet(isPresented: $showShareSheet) {
            ShareWorkoutSheet(workoutId: item.id.uuidString.lowercased())
                .presentationBackground { AtlasRoom() }
        }
        .task {
            await loadDetails(autoPrompt: item.source == .healthKit)
            // Surface HR for HealthKit / merged workouts.
            let hkId = item.source == .healthKit ? item.id.uuidString : item.appleHealthId
            if let hkId, item.runStats?.avgHeartRate == nil {
                linkedAvgHR = await HealthKitService.shared.avgHeartRate(forWorkoutUUID: hkId)
            }
        }
        .sheet(isPresented: $showAddContext) {
            AddContextSheet(
                hkWorkout: item,
                userId: userId,
                existingContext: atlasContext
            ) {
                Task {
                    await loadDetails(autoPrompt: false)
                    await AthleteSession.shared.stores?.history.load(force: true)
                    onContextSaved()
                }
            }
            .presentationBackground { AtlasRoom() }
        }
        .sheet(isPresented: $showRunDetailsSheet) {
            RunDetailsSheet(
                item: item,
                initialSubtype: runDetailsContext?.workoutSubtype,
                initialNotes: runDetailsContext?.notes ?? "",
                onSave: { subtype, notes in
                    try await feedService.saveRunDetails(for: item, userId: userId,
                                                         workoutSubtype: subtype, notes: notes)
                    await loadDetails(autoPrompt: false)
                    onContextSaved()
                }
            )
            .presentationBackground { AtlasRoom() }
        }
        .sheet(item: $selectedLiftGoalComparison) { comparison in
            LiftGoalDetailSheet(
                comparison: comparison,
                workoutSets: atlasSetRows.filter { $0.exercise_id == comparison.exerciseId }
            )
            .presentationBackground { AtlasRoom() }
        }
        .sheet(isPresented: $showWeightProgressSheet) {
            WeightTrainingDetailView(vm: progressVM)
                .presentationBackground { AtlasRoom() }
        }
        .sheet(item: $selectedExerciseProgressItem) { exercise in
            NavigationStack {
                ExerciseDetailView(
                    vm: progressVM,
                    item: exercise,
                    userId: userId
                )
            }
            .presentationBackground { AtlasRoom() }
        }
        .onChange(of: AthleteSession.shared.stores?.sync.waiting) { _, _ in if isWaiting { Task { await loadDetails(autoPrompt: false) } } }
        .onReceive(NotificationCenter.default.publisher(for: .runGoalsDidUpdate)) { notification in
            guard let changedUserId = notification.object as? UUID, changedUserId == userId else { return }
            guard item.workoutType == "run" else { return }
            Task { await loadGoals() }
        }
        .alert("Delete the saved exercises?", isPresented: $showDeleteContextAlert) {
            Button("Delete", role: .destructive) {
                Task { await apply(.clear) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("All exercises and sets you saved for this workout are removed. The workout itself stays.")
        }
        .alert("Delete this workout?", isPresented: $showAtlasDeleteAlert) {
            Button("Delete", role: .destructive) {
                Task { await apply(.delete) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The workout and all its sets are deleted for good.")
        }
        .alert("Rename workout", isPresented: $showRenameAlert) {
            TextField("Workout name", text: $renameDraft)
            Button("Save") {
                Task { await apply(.rename) }
            }
            Button("Cancel", role: .cancel) {
                renameDraft = displayTitle
            }
        }
    }

    // MARK: - What the page shows

    private var sets: [ExerciseBlock] { ExerciseBlock.all(atlasSetRows) }

    /// The whole session as one picture, with its most important number.
    @ViewBuilder private var lead: some View {
        let palette = Look.shared.palette, minutes = (item.durationSeconds ?? 0) / 60
        if item.workoutType == "run", let run = resolvedRunStats, run.distanceKm > 0 {
            let distance = prefs.displayDistance(run.distanceKm), units = prefs.distanceUnit == "mi" ? Units.miles(km: run.distanceKm) : run.distanceKm
            PageLead(picture: .distance(units, palette: palette), meaning: "Ten dots for each \(prefs.distanceUnit == "mi" ? "mile" : "kilometer"), \(distance) in all", figure: distance, note: WorkoutLook.length(item.durationSeconds).map { "in \($0)" })
        } else if !atlasSetRows.isEmpty {
            PageLead(picture: .lift(sets.map { $0.sets.map { (reps: $0.reps ?? 1, isWarmup: $0.is_warmup ?? false) } }, palette: palette), meaning: "One column for each set, one dot for each rep",
                     figure: "\(atlasSetRows.count)", note: "\(atlasSetRows.count == 1 ? "set" : "sets") in \(sets.count) \(sets.count == 1 ? "exercise" : "exercises")")
        } else if !climbLogs.isEmpty {
            let sent = climbLogs.filter(\.isSent).count
            PageLead(picture: .climbs(climbLogs.map { ($0.attempts, $0.isSent) }, palette: palette), meaning: "One column for each climb, one dot for each try. Sends are full", figure: "\(sent)", note: "of \(climbLogs.count) climbs sent", tallest: 120)
        } else if minutes > 0 {
            PageLead(picture: .minutes(minutes, palette: palette), meaning: "One dot for each minute", figure: Words.minutes(minutes), note: WorkoutLook.group(item.workoutType) == "Other" ? nil : WorkoutLook.group(item.workoutType).lowercased(), tallest: 110)
        } else {
            DotView(picture: .minutes(0, palette: palette)).frame(maxHeight: 110).accessibilityHidden(true)
        }
    }

    private var heartRate: String? { (resolvedRunStats?.avgHeartRate ?? linkedAvgHR).map { "\($0) bpm" } }
    private var energy: String? { item.caloriesBurned.flatMap { $0 > 0 ? "\(Int($0)) kcal" : nil } }

    @ViewBuilder private var atlasDetailContent: some View {
        if item.workoutType == "run" {
            Facts([.init("Average pace", resolvedRunStats?.avgPaceSecPerKm.map(prefs.displayPace)), .init("Time", WorkoutLook.length(item.durationSeconds)), .init("Average pulse", heartRate), .init("Energy", energy)])
            if !isWaiting { runDetailsSection }
            if !goalsFailed || !runGoals.isEmpty { runGoalComparisonSection }
        } else if isLoadingAtlasSets {
            Text("Loading your sets").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
        } else if item.workoutType == "climb" {
            ClimbingBreakdown(climbs: climbLogs, facts: [.init("Time", WorkoutLook.length(item.durationSeconds)), .init("Average pulse", heartRate), .init("Energy", energy)])
        } else {
            AtlasWorkoutBreakdown(blocks: sets, facts: [.init("Time", WorkoutLook.length(item.durationSeconds)), .init("Average pulse", heartRate), .init("Energy", energy)],
                                  goals: liftGoalsByExercise.mapValues(\.targetWeightLb)) { id in Task { await openExerciseProgress(for: id) } }
            if let storedScorecard { WorkoutScorecardCard(card: storedScorecard) }
            liftGoalComparisonSection
            weightProgressShortcutSection
        }
    }

    @ViewBuilder private var hkDetailContent: some View {
        Facts([.init("Average pace", resolvedRunStats?.avgPaceSecPerKm.map(prefs.displayPace)), .init("Time", WorkoutLook.length(item.durationSeconds)), .init("Average pulse", heartRate), .init("Energy", energy),
               .init("Exercises", item.liftStats.flatMap { $0.exerciseCount > 0 ? "\($0.exerciseCount)" : nil }), .init("Sets", item.liftStats.flatMap { $0.totalSets > 0 ? "\($0.totalSets)" : nil })])
        if item.workoutType == "run" {
            if !isWaiting { runDetailsSection }
            if !goalsFailed || !runGoals.isEmpty { runGoalComparisonSection }
        } else if item.canAddContext {
            atlasContextSection
        }
    }

    /// The person's own words, and where the numbers come from.
    @ViewBuilder private var ending: some View {
        if let notes = item.notes, !notes.isEmpty { AtlasSection("Notes") { Text(notes).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) } }
        Text(item.isMerged ? "Logged in Atlas and linked with Apple Health." : item.source == .healthKit ? "From Apple Health." : "Logged in Atlas.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
    }

    private func isUnsent() async -> Bool { await AthleteSession.shared.stores?.sync.waitingIDs(Tables.workouts.name).contains("\(item.id)") ?? false }

    private func loadDetails(autoPrompt: Bool) async {
        isLoadingAtlasSets = !loadedDetails
        isLoadingContext = !loadedDetails
        isLoadingRunDetails = !loadedDetails
        defer {
            isLoadingAtlasSets = false
            isLoadingContext = false
            isLoadingRunDetails = false
        }
        do {
            let saved = item.source == .atlas
                ? try await details.workout(item.id)
                : try await details.workout(health: item.id)
            if saved == nil && item.source == .atlas {
                isWaiting = await isUnsent()
                missing = !isWaiting
                return
            }
            if item.workoutType == "run" {
                runStatsOverride = saved?.run
                if let saved {
                    // The service records which optional fields were seen before it allows clearing them.
                    guard let context = await feedService.fetchRunDetailsContext(for: item, userId: userId),
                          context.workoutId == saved.id else { throw WorkoutDetails.Failure.notFound }
                    runDetailsContext = context
                } else {
                    runDetailsContext = nil
                }
                if autoPrompt && !didAutoPromptRunDetails {
                    didAutoPromptRunDetails = true
                    if (saved?.workout_subtype ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                       (saved?.notes ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        showRunDetailsSheet = true
                    }
                }
            } else if item.source == .atlas, let saved {
                climbLogs = saved.climbs.map {
                    ClimbLogRow(id: $0.id, grade: $0.grade, grade_system: $0.grade_system, attempts: $0.attempts, result: $0.result)
                }
                atlasSetRows = saved.exercises.flatMap { block in
                    let category = ExerciseService.shared.exercises.first { $0.id == block.id }?.category
                    return block.sets.map { row in
                        AtlasSetRow(id: row.id, exercise_id: block.id, set_number: row.set_number, weight_lb: row.weight_lb,
                                    weight_kg: row.weight_kg, reps: row.reps, is_warmup: row.is_warmup,
                                    is_each_hand: row.is_each_hand, created_at: row.created_at,
                                    exercises: .init(name: block.name, muscle_group: block.muscle, category: category))
                    }
                }
            } else {
                atlasContext = saved.map(AtlasWorkoutContext.init(saved:))
            }
            loadFailed = false
            isWaiting = false
            loadedDetails = true
        } catch {
            if !error.isCancellation {
                isWaiting = await isUnsent()
                loadFailed = !isWaiting
            }
            return
        }
        isLoadingAtlasSets = false
        isLoadingContext = false
        isLoadingRunDetails = false
        await loadGoals()
        if item.workoutType == "lift" && item.source == .atlas {
            storedScorecard = await WorkoutScorecardService().fetch(workoutId: item.id)
        }
    }

    private func loadGoals() async {
        do {
            if item.workoutType == "run" {
                let targets = try await goals.running()
                if !targets.isEmpty {
                    await progressVM.loadIfNeeded(userId: userId)
                    guard !progressVM.loadFailed else { goalsFailed = true; return }
                    await progressVM.loadHKRunStats()
                }
                runGoals = targets
            } else if item.workoutType == "lift", !atlasSetRows.isEmpty {
                liftGoalsByExercise = try await goals.lifting().mapValues {
                    LiftGoalSnapshot(exerciseId: $0.exercise_id, targetWeightLb: $0.target_weight_lb,
                                     targetReps: $0.target_reps)
                }
            }
            goalsFailed = false
        } catch {
            if !error.isCancellation { goalsFailed = true }
        }
    }

    private func copyClimbs() {
        var lines = [displayTitle, WorkoutLook.when(item.startedAt), ""]
        for c in climbLogs {
            let color = c.routeColor.map { " (\($0))" } ?? ""
            let plural = c.attempts == 1 ? "" : "s"
            lines.append("\(c.rawGrade)\(color), \(c.attempts) attempt\(plural), \(c.result)")
        }
        UIPasteboard.general.string = lines.joined(separator: "\n")
        withAnimation { showCopiedToast = true }
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            withAnimation { showCopiedToast = false }
        }
    }

    // MARK: - Copy Notes

    private func copyForStrava() {
        // Group rows by exercise, preserving first-appearance order
        var order: [UUID] = []
        var map: [UUID: [AtlasSetRow]] = [:]
        for row in atlasSetRows {
            if map[row.exercise_id] == nil { order.append(row.exercise_id) }
            map[row.exercise_id, default: []].append(row)
        }

        let isoParser = ISO8601DateFormatter()
        isoParser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        let stravaExercises: [StravaExercise] = order.compactMap { exId in
            guard let rows = map[exId], !rows.isEmpty else { return nil }
            let firstRow = rows.first!
            let sortKey = firstRow.created_at.flatMap { isoParser.date(from: $0) } ?? item.startedAt
            let sets: [StravaSet] = rows.map { row in
                StravaSet(
                    setNumber: row.set_number,
                    weightLb: row.weight_lb,
                    reps: row.reps,
                    isWarmup: row.is_warmup ?? false,
                    isEachHand: row.is_each_hand ?? false
                )
            }
            return StravaExercise(name: firstRow.exercises.name, sets: sets, sortKey: sortKey)
        }

        let text = formatWorkoutForStrava(
            title: displayTitle,
            startedAt: item.startedAt,
            exercises: stravaExercises
        )

        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        UIPasteboard.general.string = text

        withAnimation(.easeInOut(duration: 0.2)) { showCopiedToast = true }
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            withAnimation(.easeInOut(duration: 0.3)) { showCopiedToast = false }
        }
    }

    private func contextSetWeightText(_ set: ParsedSet) -> String {
        if set.isBodyweight { return "BW" }
        if let lb = set.weightLb { return prefs.displayWeight(lb) }
        if let kg = set.weightKg { return prefs.displayWeight(kg * WeightConversion.lbPerKg) }
        return "—"
    }

    private var runGoalComparisons: [WorkoutGoalComparison] {
        let log = progressVM.runLog
        return RunGoalType.allCases.compactMap { type in
            guard let goal = runGoals[type], let progress = log.progress(toward: goal) else { return nil }
            let title: String = switch type {
            case .distance: "Weekly distance"
            case .monthlyDistance: "Monthly distance"
            case .yearlyDistance: "Yearly distance"
            case .duration: "Weekly time"
            case .pace: "Pace over 28 days"
            }
            @MainActor func format(_ amount: Double) -> String {
                switch type {
                case .distance, .monthlyDistance, .yearlyDistance: prefs.displayDistance(amount)
                case .duration: durationLabel(seconds: Int(amount))
                case .pace: prefs.displayPace(Int(amount))
                }
            }
            return WorkoutGoalComparison(title: title, goalText: format(progress.target),
                                         actualText: format(progress.current),
                                         statusText: progress.isMet ? "Goal met" : "In progress",
                                         achieved: progress.isMet, progressFraction: progress.fraction)
        }
    }

    private var liftGoalComparisons: [LiftGoalComparison] {
        guard item.workoutType == "lift", !atlasSetRows.isEmpty else { return [] }

        var rowsByExercise: [UUID: [AtlasSetRow]] = [:]
        for row in atlasSetRows {
            rowsByExercise[row.exercise_id, default: []].append(row)
        }

        return rowsByExercise.compactMap { exerciseId, rows in
            guard let goal = liftGoalsByExercise[exerciseId] else { return nil }
            let bestLb = rows.compactMap(bestWeightLb(from:)).max() ?? 0
            guard bestLb > 0 else { return nil }

            let achieved = bestLb >= goal.targetWeightLb
            let remainingLb = max(0, goal.targetWeightLb - bestLb)
            let status = achieved ? "Reached in this workout" : "\(prefs.displayWeight(remainingLb)) to go"
            let name = rows.first?.exercises.name ?? "Exercise"

            return LiftGoalComparison(
                exerciseId: exerciseId,
                exerciseName: name,
                goalText: "\(prefs.displayWeight(goal.targetWeightLb))",
                actualText: "\(prefs.displayWeight(bestLb))",
                statusText: status,
                achieved: achieved,
                goalWeightLb: goal.targetWeightLb,
                currentWeightLb: bestLb
            )
        }
        .sorted { $0.exerciseName < $1.exerciseName }
    }

    private func bestWeightLb(from row: AtlasSetRow) -> Double? {
        if let weightLb = row.weight_lb { return weightLb }
        if let weightKg = row.weight_kg { return weightKg * WeightConversion.lbPerKg }
        return nil
    }

    private func durationLabel(seconds: Int) -> String {
        let minutes = seconds / 60
        if minutes < 60 {
            return "\(minutes) min"
        }
        let hours = minutes / 60
        let mins = minutes % 60
        return mins == 0 ? "\(hours) hr" : "\(hours) hr \(mins) min"
    }

    private func apply(_ edit: Edit) async {
        guard !editing else { return }
        editing = true
        defer { editing = false; isDeletingContext = false }
        do {
            switch edit {
            case .rename:
                let title = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty else { return }
                try await details.rename(item.id, to: title)
                displayTitle = title
            case .delete:
                try await feedService.deleteWorkout(workoutId: item.id, userId: userId)
            case .clear:
                guard let ctx = atlasContext else { return }
                isDeletingContext = true
                try await WorkoutParserService.shared.deleteContext(workoutId: ctx.workoutId, userId: userId)
                atlasContext = nil
            }
            failedEdit = nil
            onContextSaved()
            if edit == .delete { dismiss() }
            await AthleteSession.shared.stores?.history.load(force: true)
        } catch WorkoutDetails.Failure.notFound {
            missing = true
            failedEdit = nil
        } catch {
            if !error.isCancellation { failedEdit = edit }
        }
    }

    private func openWeightProgress() async {
        guard !isOpeningWeightProgress else { return }
        isOpeningWeightProgress = true
        defer { isOpeningWeightProgress = false }
        await progressVM.load(userId: userId)
        showWeightProgressSheet = true
    }

    private func openExerciseProgress(for exerciseId: UUID) async {
        guard !isOpeningWeightProgress else { return }
        isOpeningWeightProgress = true
        defer { isOpeningWeightProgress = false }
        await progressVM.load(userId: userId)
        if let exercise = progressVM.exerciseProgressItem(exerciseId: exerciseId) {
            selectedExerciseProgressItem = exercise
        } else {
            showWeightProgressSheet = true
        }
    }

    // MARK: - Runs

    private var runDetailsSection: some View {
        let tag = runDetailsContext?.workoutSubtype.flatMap(RunWorkoutTag.fromSubtype), notes = runDetailsContext?.notes?.trimmed ?? ""
        return Button { showRunDetailsSheet = true } label: {
            AtlasRow("Kind of run", detail: notes.isEmpty ? "Add a tag and how it felt" : notes, value: isLoadingRunDetails ? "Loading" : tag?.title, opens: true)
        }
        .buttonStyle(PressStyle())
    }

    private var runGoalComparisonSection: some View {
        AtlasSection("Your running goals") {
            if runGoalComparisons.isEmpty {
                Text(runGoals.isEmpty ? "You have no running goal yet. You can set one under Goals." : "Log a run with pace to compare it with your goal.").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(runGoalComparisons) { goal in
                        AtlasRow(goal.title, detail: "\(goal.actualText) of \(goal.goalText)", value: goal.achieved ? "Reached" : nil) { GoalBar(share: goal.progressFraction) }
                    }
                }
            }
        }
    }

    // MARK: - Lifts

    @ViewBuilder private var liftGoalComparisonSection: some View {
        if !liftGoalComparisons.isEmpty {
            AtlasSection("Your lift goals") {
                VStack(spacing: 0) {
                    ForEach(liftGoalComparisons) { goal in
                        Button { selectedLiftGoalComparison = goal } label: {
                            AtlasRow(goal.exerciseName, detail: "\(goal.actualText) of \(goal.goalText), \(goal.statusText.lowercased())", opens: true) { GoalBar(share: goal.currentWeightLb / max(goal.goalWeightLb, 1)) }
                        }
                        .buttonStyle(PressStyle())
                    }
                }
            }
        }
    }

    @ViewBuilder private var weightProgressShortcutSection: some View {
        if item.workoutType == "lift" {
            Button { Task { await openWeightProgress() } } label: { AtlasRow("All lifts over time", value: isOpeningWeightProgress ? "Opening" : nil, opens: true) }.buttonStyle(PressStyle())
        }
    }

    // MARK: - Exercises added to a workout from Apple Health

    private var atlasContextSection: some View {
        AtlasSection("Exercises") {
            if let context = atlasContext {
                ForEach(context.exercises, id: \.id) { exercise in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(exercise.name).font(.headline)
                        ForEach(exercise.sets, id: \.id) { set in
                            HStack(alignment: .firstTextBaseline) {
                                Text("Set \(set.setNumber)").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
                                Spacer()
                                Text([contextSetWeightText(set), set.reps.map { "\($0) reps" }].compactMap(\.self).joined(separator: " × ")).font(.body.monospacedDigit())
                            }
                        }
                    }
                }
                HStack {
                    Button("Edit") { showAddContext = true }.buttonStyle(ChipStyle())
                    Button("Delete", role: .destructive) { showDeleteContextAlert = true }.buttonStyle(ChipStyle()).disabled(isDeletingContext)
                }
            } else if isLoadingContext {
                Text("Loading your exercises").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
            } else {
                Text("Your watch knows the time and your pulse. Add the exercises, and this workout counts for your lifts too.").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
                Button("Add exercises") { showAddContext = true }.buttonStyle(ChipStyle())
            }
        }
    }
}

/// Ten dots that fill toward a goal.
struct GoalBar: View {
    let share: Double
    var role = DotRole.training
    var body: some View { DotPicture.Still(picture: .bar(min(max(share, 0), 1), role, dots: 10, rows: 2, palette: Look.shared.palette), use: DisplayUse.now(false)).frame(width: 74, height: 16).accessibilityHidden(true) }
}

// MARK: - AtlasSetRow (Supabase decode)

private struct AtlasSetRow: Decodable {
    let id: UUID
    let exercise_id: UUID
    let set_number: Int
    let weight_lb: Double?
    let weight_kg: Double?
    let reps: Int?
    let is_warmup: Bool?
    let is_each_hand: Bool?
    let created_at: String?
    let exercises: ExerciseInfo
    var pounds: Double? { weight_lb ?? weight_kg.map { $0 * WeightConversion.lbPerKg } }

    struct ExerciseInfo: Decodable {
        let name: String
        let muscle_group: String?
        let category: String?
    }
}

/// The sets of one exercise, in the order they were done.
private struct ExerciseBlock: Identifiable {
    let id: UUID, name: String, muscle: String?
    let sets: [AtlasSetRow]

    static func all(_ rows: [AtlasSetRow]) -> [ExerciseBlock] {
        var order: [UUID] = [], map: [UUID: [AtlasSetRow]] = [:]
        for row in rows {
            if map[row.exercise_id] == nil { order.append(row.exercise_id) }
            map[row.exercise_id, default: []].append(row)
        }
        return order.compactMap { id in
            guard let sets = map[id], let first = sets.first else { return nil }
            return ExerciseBlock(id: id, name: first.exercises.name, muscle: first.exercises.muscle_group, sets: sets.sorted { $0.set_number < $1.set_number })
        }
    }

    var bestLb: Double { sets.compactMap(\.pounds).max() ?? 0 }
    var volumeLb: Double { sets.map { ($0.pounds ?? 0) * Double($0.reps ?? 0) * ($0.is_each_hand == true ? 2 : 1) }.reduce(0, +) }
}

private struct LiftGoalSnapshot {
    let exerciseId: UUID
    let targetWeightLb: Double
    let targetReps: Int
}

private struct WorkoutGoalComparison: Identifiable {
    let id = UUID()
    let title: String
    let goalText: String
    let actualText: String
    let statusText: String
    let achieved: Bool
    let progressFraction: Double
}

private struct LiftGoalComparison: Identifiable {
    let exerciseId: UUID
    let exerciseName: String
    let goalText: String
    let actualText: String
    let statusText: String
    let achieved: Bool
    let goalWeightLb: Double
    let currentWeightLb: Double

    var id: UUID { exerciseId }
}

// MARK: - AtlasWorkoutEditSheet
// Pre-fills WorkoutLoggerService with the existing sets so the user can edit them.

private struct AtlasWorkoutEditSheet: View {
    let item: WorkoutFeedItem
    let setRows: [AtlasSetRow]
    let userId: UUID
    let onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var logger: WorkoutLoggerService

    init(item: WorkoutFeedItem, setRows: [AtlasSetRow], userId: UUID, onSaved: @escaping () -> Void) {
        self.item = item
        self.setRows = setRows
        self.userId = userId
        self.onSaved = onSaved

        let logger = WorkoutLoggerService(
            name: item.title,
            workoutType: item.workoutType,
            workoutSubtype: item.workoutSubtype,
            templateId: nil,
            attachToWorkoutId: item.id
        )
        // Group set rows by exercise and prefill
        var order: [UUID] = []
        var map: [UUID: [AtlasSetRow]] = [:]
        for row in setRows {
            if map[row.exercise_id] == nil { order.append(row.exercise_id) }
            map[row.exercise_id, default: []].append(row)
        }
        for exId in order {
            guard let rows = map[exId], let first = rows.first else { continue }
            let ex = Exercise(
                id: exId,
                name: first.exercises.name,
                muscle_group: first.exercises.muscle_group ?? "",
                category: first.exercises.category ?? "",
                is_default: true,
                created_by: nil
            )
            let prefill = rows.sorted { $0.set_number < $1.set_number }.map { row in
                LoggedSet(
                    id: UUID(),
                    weightText: row.weight_lb.map { "\(Int($0))" } ?? "",
                    repsText: row.reps.map { "\($0)" } ?? "",
                    isWarmup: row.is_warmup ?? false,
                    isEachHand: row.is_each_hand ?? false
                )
            }
            let loggedEx = LoggedExercise(exercise: ex, prefillSets: prefill)
            logger.exercises.append(loggedEx)
        }
        self._logger = State(initialValue: logger)
    }

    var body: some View {
        ActiveWorkoutView(logger: logger, userId: userId) {
            onSaved()
            dismiss()
        }
    }
}

// MARK: - HKWorkoutManualEntrySheet
// Opens an exercise logging flow attached to a HealthKit workout record.
// Finds or creates an Atlas workout row linked to the HK workout before showing ActiveWorkoutView.

struct HKWorkoutManualEntrySheet: View {
    let hkWorkout: WorkoutFeedItem
    let userId: UUID
    let onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var logger: WorkoutLoggerService? = nil
    @State private var isResolving = true

    var body: some View {
        Group {
            if let logger {
                ActiveWorkoutView(logger: logger, userId: userId) {
                    onSaved()
                    dismiss()
                }
            } else if isResolving {
                ProgressView("Opening workout")
            } else {
                VStack {
                    LoadRetry("Couldn’t open this workout for editing.") { await resolve() }
                    Button("Cancel") { dismiss() }
                }.padding()
            }
        }
        .task { await resolve() }
    }

    private func resolve() async {
        isResolving = true
        defer { isResolving = false }
        do {
            let details = WorkoutDetails(account: userId, client: SupabaseService.shared.client)
            let savedID = try await details.saved(for: hkWorkout)
            logger = WorkoutLoggerService(name: hkWorkout.title, workoutType: hkWorkout.workoutType,
                                          workoutSubtype: hkWorkout.workoutSubtype, templateId: nil,
                                          attachToWorkoutId: savedID)
        } catch {
            logger = nil
        }
    }
}

private extension AtlasWorkoutContext {
    init(saved workout: WorkoutDetails.Workout) {
        let exercises = workout.exercises.map { block in
            ParsedExercise(id: block.id, name: block.name, muscleGroup: block.muscle ?? MuscleGroup.fullBody.rawValue,
                           sets: block.sets.map { row in
                var set = ParsedSet(id: row.id, setNumber: row.set_number,
                                    weightKg: row.weight_kg ?? row.weight_lb.map(WeightConversion.kg(fromLb:)),
                                    weightLb: row.pounds, reps: row.reps, isBodyweight: row.pounds == nil)
                set.isWarmup = row.is_warmup
                set.isEachHand = row.is_each_hand
                return set
            })
        }
        self.init(workoutId: workout.id, title: workout.title ?? "Workout", workoutType: workout.workout_type,
                  workoutSubtype: workout.workout_subtype, exercises: exercises)
    }
}

private struct LiftGoalDetailSheet: View {
    let comparison: LiftGoalComparison
    let workoutSets: [AtlasSetRow]

    @Environment(\.dismiss) private var dismiss
    @Environment(UserPreferences.self) private var prefs

    private func text(_ row: AtlasSetRow) -> String {
        [row.pounds.flatMap { $0 > 0 ? prefs.displayWeight($0) + (row.is_each_hand == true ? " each" : "") : nil } ?? "Body weight", row.reps.map(String.init)].compactMap(\.self).joined(separator: " × ")
    }

    var body: some View {
        NavigationStack {
            AtlasPage {
                PageLead(picture: .bar(comparison.currentWeightLb / max(comparison.goalWeightLb, 1), .training, dots: 28, rows: 5, palette: Look.shared.palette), meaning: comparison.statusText,
                         figure: comparison.actualText, note: "of \(comparison.goalText)", sentence: comparison.statusText + ".", tallest: 90)
                AtlasSection("Sets in this workout") {
                    if workoutSets.isEmpty { Text("No sets of this exercise were logged in this workout.").foregroundStyle(AtlasDesign.Ink.secondary) }
                    VStack(spacing: 0) {
                        ForEach(Array(workoutSets.sorted { $0.set_number < $1.set_number }.enumerated()), id: \.offset) { _, row in
                            AtlasRow(row.is_warmup == true ? "Warm-up" : "Set \(row.set_number)", value: text(row))
                        }
                    }
                }
            }
            .navigationTitle(comparison.exerciseName).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .tint(AtlasDesign.Ink.primary)
    }
}

private enum RunWorkoutTag: String, CaseIterable, Identifiable {
    case none = "none"
    case longRun = "long_run"
    case speedRun = "speed_run"
    case easyRun = "easy_run"
    case recoveryRun = "recovery_run"
    case tempoRun = "tempo_run"
    case intervalRun = "interval_run"
    case race = "race_run"
    case trail = "trail_run"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return "No tag"
        case .longRun: return "Long"
        case .speedRun: return "Speed"
        case .easyRun: return "Easy"
        case .recoveryRun: return "Recovery"
        case .tempoRun: return "Tempo"
        case .intervalRun: return "Interval"
        case .race: return "Race"
        case .trail: return "Trail"
        }
    }

    static func fromSubtype(_ subtype: String) -> RunWorkoutTag? {
        RunWorkoutTag(rawValue: subtype.lowercased())
    }
}

private struct RunDetailsSheet: View {
    let item: WorkoutFeedItem
    let initialSubtype: String?
    let initialNotes: String
    let onSave: (String?, String?) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var isSaving = false
    @State private var saveFailed = false
    @State private var selectedTag: RunWorkoutTag = .none
    @State private var notes: String = ""

    init(
        item: WorkoutFeedItem,
        initialSubtype: String?,
        initialNotes: String,
        onSave: @escaping (String?, String?) async throws -> Void
    ) {
        self.item = item
        self.initialSubtype = initialSubtype
        self.initialNotes = initialNotes
        self.onSave = onSave
        self._selectedTag = State(initialValue: initialSubtype.flatMap { RunWorkoutTag.fromSubtype($0) } ?? .none)
        self._notes = State(initialValue: initialNotes)
    }

    var body: some View {
        NavigationStack {
            AtlasForm {
                Section {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], alignment: .leading, spacing: 4) {
                        ForEach(RunWorkoutTag.allCases) { tag in
                            Button { selectedTag = tag } label: { Text(tag.title).frame(maxWidth: .infinity) }.buttonStyle(ChipStyle(isOn: selectedTag == tag))
                        }
                    }
                } header: { Text("Kind of run") }
                Section("How it felt") { TextField("Legs, breathing, weather", text: $notes, axis: .vertical).lineLimit(3...8) }
                Section {
                    if saveFailed { Text("Couldn’t save your run details. Your notes are still here.") }
                    Button(isSaving ? "Saving" : saveFailed ? "Try again" : "Save") { save() }.fontWeight(.semibold)
                }
            }
            .disabled(isSaving)
            .interactiveDismissDisabled(isSaving)
            .navigationTitle("Your run").pageSubtitle(WorkoutLook.when(item.startedAt)).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .tint(AtlasDesign.Ink.primary)
    }

    private func save() {
        guard !isSaving else { return }
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                try await onSave(selectedTag.rawValue, notes)
                await AthleteSession.shared.stores?.history.load(force: true)
                dismiss()
            } catch { saveFailed = true }
        }
    }
}

// MARK: - AtlasWorkoutBreakdown

private struct AtlasWorkoutBreakdown: View {
    let blocks: [ExerciseBlock]
    let facts: [Facts.Fact?]
    /// Target weights in pounds.
    let goals: [UUID: Double]
    let openProgress: (UUID) -> Void
    @Environment(UserPreferences.self) private var prefs

    private func volume(_ pounds: Double) -> String? {
        pounds > 0 ? "\(Words.whole(prefs.weightUnit == "kg" ? pounds * WeightConversion.kgPerLb : pounds)) \(prefs.weightUnit)" : nil
    }

    private func text(_ row: AtlasSetRow) -> String {
        let reps = row.reps.map { "\($0) \($0 == 1 ? "rep" : "reps")" }
        guard let pounds = row.pounds, pounds > 0 else { return reps.map { "Body weight × \($0)" } ?? "Not filled in" }
        return [prefs.displayWeight(pounds) + (row.is_each_hand == true ? " each" : ""), reps].compactMap(\.self).joined(separator: " × ")
    }

    var body: some View {
        Facts(facts + [.init("Lifted in all", volume(blocks.map(\.volumeLb).reduce(0, +)))])
        if blocks.isEmpty { Text("No sets were logged.").foregroundStyle(AtlasDesign.Ink.secondary) }
        ForEach(blocks) { block in
            AtlasSection(block.name) {
                VStack(spacing: 0) {
                    ForEach(Array(block.sets.enumerated()), id: \.offset) { _, row in
                        AtlasRow(row.is_warmup == true ? "Warm-up" : "Set \(row.set_number)", value: text(row)).modifier(SetDiscussion(id: row.id))
                    }
                }
                if let lifted = volume(block.volumeLb) { Text("\(lifted) in all").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary) }
            } more: {
                Button { openProgress(block.id) } label: {
                    HStack(spacing: 8) {
                        if let goal = goals[block.id], goal > 0 { GoalBar(share: block.bestLb / goal) }
                        Text("Progress")
                    }
                    .frame(minHeight: 44)
                }
                .buttonStyle(PressStyle()).accessibilityLabel("Open \(block.name) progress")
            }
        }
    }
}

// MARK: - ClimbLogRow

private struct ClimbLogRow: Decodable, Identifiable {
    let id: UUID
    let grade: String
    let grade_system: String
    let attempts: Int
    let result: String

    var isSent: Bool { result != "project" }
    var outcome: String { switch result { case "flash": "Flash"; case "project": "Project"; default: "Send" } }
    var rawGrade: String { grade.components(separatedBy: " · ").first ?? grade }
    var routeColor: String? {
        let parts = grade.components(separatedBy: " · ")
        return parts.count > 1 ? parts[1] : nil
    }
}

// MARK: - ClimbingBreakdown (History detail for rock climbing sessions)

private struct ClimbingBreakdown: View {
    let climbs: [ClimbLogRow]
    let facts: [Facts.Fact?]

    private var topGrade: String? {
        let done = climbs.filter(\.isSent)
        guard let first = done.first else { return nil }
        let grades = (ClimbingGradeSystem(rawValue: first.grade_system) ?? .vScale).grades
        return done.max { (grades.firstIndex(of: $0.rawGrade) ?? -1) < (grades.firstIndex(of: $1.rawGrade) ?? -1) }?.rawGrade
    }

    var body: some View {
        Facts([.init("Hardest send", topGrade)] + facts)
        AtlasSection("Climbs") {
            if climbs.isEmpty { Text("No climbs were logged.").foregroundStyle(AtlasDesign.Ink.secondary) }
            VStack(spacing: 0) {
                ForEach(climbs) { climb in
                    AtlasRow(climb.rawGrade, detail: climb.routeColor.map { "\($0) route" }, value: "\(climb.outcome), \(climb.attempts) \(climb.attempts == 1 ? "try" : "tries")") {
                        Image(systemName: climb.isSent ? "checkmark.circle.fill" : "circle.dotted").font(.title3).frame(width: 28).accessibilityHidden(true)
                    }
                }
            }
        }
    }
}
