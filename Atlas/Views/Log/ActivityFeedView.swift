import OSLog
import SwiftUI
import Supabase
import AppIntents

// MARK: - ActivityFeedView

struct ActivityFeedView: View {
    let userId: UUID

    private struct ActivityTypeFilter: Identifiable, Equatable {
        let id: String          // "all" or a workoutType string like "lift", "run", "climb"
        let title: String
        let accentColor: Color
        let icon: String

        static let all = ActivityTypeFilter(id: "all", title: "All", accentColor: Theme.accent, icon: "square.grid.2x2.fill")

        static func from(workoutType: String) -> ActivityTypeFilter {
            switch workoutType {
            case "lift":    return ActivityTypeFilter(id: "lift",    title: "Weights",    accentColor: Theme.accentLifting,   icon: "dumbbell.fill")
            case "run":     return ActivityTypeFilter(id: "run",     title: "Runs",       accentColor: Theme.accentRunning,   icon: "figure.run")
            case "swim":    return ActivityTypeFilter(id: "swim",    title: "Swim",       accentColor: Color(hex: "4EA8C4"),  icon: "figure.pool.swim")
            case "cycle":   return ActivityTypeFilter(id: "cycle",   title: "Cycling",    accentColor: Color(hex: "6EBA7A"),  icon: "figure.outdoor.cycle")
            case "climb":   return ActivityTypeFilter(id: "climb",   title: "Rock Climbing", accentColor: Color(hex: "C8A97E"), icon: "figure.climbing")
            case "stretch": return ActivityTypeFilter(id: "stretch", title: "Stretching", accentColor: Theme.accentStretching, icon: "figure.flexibility")
            case "yoga":    return ActivityTypeFilter(id: "yoga",    title: "Yoga",       accentColor: Color(hex: "A988C9"),  icon: "figure.mind.and.body")
            case "hike":    return ActivityTypeFilter(id: "hike",    title: "Hiking",     accentColor: Color(hex: "7CA36B"),  icon: "figure.hiking")
            case "walk":    return ActivityTypeFilter(id: "walk",    title: "Walks",      accentColor: Theme.textSecondary,   icon: "figure.walk")
            default:        return ActivityTypeFilter(id: "other",   title: "Other",      accentColor: Theme.textSecondary,   icon: "figure.mixed.cardio")
            }
        }
    }

    @State private var service = WorkoutFeedService.shared
    private let historyRouter = HistoryRouter.shared
    @State private var selectedWorkout: WorkoutFeedItem? = nil
    @State private var workoutToDelete: WorkoutFeedItem? = nil
    @State private var showDeleteConfirm = false
    @State private var workoutToShare: WorkoutShareID? = nil

    struct WorkoutShareID: Identifiable { let id: String }
    @State private var mergeAtlasItem: WorkoutFeedItem? = nil
    @State private var dismissedSuggestions: Set<UUID> = []
    @State private var runPromptItem: WorkoutFeedItem? = nil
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

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()

            if service.isLoading && service.feedItems.isEmpty {
                ProgressView()
                    .tint(Theme.accent)
            } else {
                NavigationStack {
                    feedContent
                        .atlasBackground()
                        .navigationTitle("Activity")
                        .navigationBarTitleDisplayMode(.large)
                        .searchable(text: $searchText, prompt: "Search workouts or exercises")
                        .toolbar { toolbarContent }
                        .navigationDestination(item: $selectedWorkout) { item in
                            WorkoutDetailView(item: item, userId: userId) {
                                Task { await service.loadFeed(userId: userId) }
                            }
                        }
                        .alert(
                            "Delete this workout?",
                            isPresented: $showDeleteConfirm
                        ) {
                            Button("Delete", role: .destructive) {
                                guard let target = workoutToDelete else { return }
                                Task {
                                    do {
                                        try await service.deleteWorkout(workoutId: target.id, userId: userId)
                                    } catch {
                                        AppLogger.data.error("[History] delete failed: \(error)")
                                    }
                                }
                                workoutToDelete = nil
                            }
                            Button("Cancel", role: .cancel) { workoutToDelete = nil }
                        } message: {
                            Text("This cannot be undone.")
                        }
                        .refreshable {
                            await service.refresh(userId: userId)
                            evaluateRunPrompt()
                        }
                        .sheet(item: $workoutToShare) { wId in
                            ShareWorkoutSheet(workoutId: wId.id)
                                .presentationBackground(Theme.background)
                        }
                        .sheet(item: $mergeAtlasItem) { atlasItem in
                            let candidates = service.mergeCandidates(for: atlasItem)
                            LinkHealthWorkoutSheet(
                                atlasItem: atlasItem,
                                candidates: candidates,
                                userId: userId
                            ) {
                                mergeAtlasItem = nil
                            }
                            .presentationBackground(Color.black)
                            .presentationDetents([.medium])
                            .presentationDragIndicator(.visible)
                        }
                        .sheet(item: $runPromptItem) { runItem in
                            RunDetailsSheet(
                                item: runItem,
                                initialSubtype: nil,
                                initialNotes: ""
                            ) { subtype, notes in
                                Task {
                                    do {
                                        try await service.saveRunDetails(
                                            for: runItem,
                                            userId: userId,
                                            workoutSubtype: subtype,
                                            notes: notes
                                        )
                                        runPromptItem = nil
                                        await service.refresh(userId: userId)
                                    } catch {
                                        AppLogger.data.error("[RunDetails] auto prompt save failed: \(error)")
                                    }
                                }
                            }
                        }
                }
            }
        }
        .task {
            await service.loadFeedIfNeeded(userId: userId)
            evaluateRunPrompt()
            applyPendingHistoryFilter()
        }
        .onAppear {
            applyPendingHistoryFilter()
            if let term = deepLinkRouter.pendingSearchTerm {
                searchText = term
                deepLinkRouter.pendingSearchTerm = nil
            }
            refreshDerivedFeedState()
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
        withAnimation(.snappy) { selectedFilter = .from(workoutType: type) }
        historyRouter.pendingFilterType = nil
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .navigationBarTrailing) {
            if service.isLoading {
                ProgressView()
                    .tint(Theme.accent)
                    .scaleEffect(0.85)
            }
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

        var seen: [String: Date] = [:]
        for item in service.feedItems {
            let t = item.workoutType
            if seen[t] == nil { seen[t] = item.startedAt }
            else if item.startedAt > seen[t]! { seen[t] = item.startedAt }
        }
        let sorted = seen
            .sorted { $0.value > $1.value }
            .map { ActivityTypeFilter.from(workoutType: $0.key) }
        availableFilters = [ActivityTypeFilter.all] + sorted

        let byType = selectedFilter.id != "all"
            ? service.feedItems.filter { $0.workoutType == selectedFilter.id }
            : service.feedItems
        let term = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        filteredFeedItems = term.isEmpty ? byType : byType.filter { item in
            item.title.localizedCaseInsensitiveContains(term)
                || item.workoutType.localizedCaseInsensitiveContains(term)
        }
    }


    private func evaluateRunPrompt() {
        guard runPromptItem == nil else { return }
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

    @ViewBuilder
    private var feedContent: some View {
        if service.feedItems.isEmpty {
            emptyState
        } else {
            List {
                filterPillsRow
                    .listRowInsets(EdgeInsets(top: 0, leading: Theme.Spacing.md, bottom: Theme.Spacing.xs, trailing: Theme.Spacing.md))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)

                if selectedFilter == .all && !mergeSuggestions.isEmpty {
                    mergeSuggestionBanner
                        .listRowInsets(EdgeInsets(top: 0, leading: Theme.Spacing.md, bottom: 0, trailing: Theme.Spacing.md))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }

                ForEach(filteredFeedItems) { item in
                    feedItemRow(item)
                        .tag(item)
                }

                if service.hasMore {
                    HStack {
                        Spacer()
                        if service.isLoadingMore {
                            ProgressView().tint(Theme.accent)
                        } else {
                            Color.clear.frame(height: 1)
                        }
                        Spacer()
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .onAppear {
                        Task { await service.loadMore(userId: userId) }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .appEntityIdentifier(forSelectionType: WorkoutFeedItem.self) { item in
                EntityIdentifier(for: WorkoutEntity.self, identifier: item.id)
            }
        }
    }

    private var filterPillsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Theme.Spacing.xs) {
                ForEach(availableFilters) { filter in
                    let isSelected = selectedFilter == filter
                    let accent = filter.accentColor

                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            selectedFilter = filter
                        }
                    } label: {
                        Text(filter.title)
                            .font(Theme.Font.rounded(13, weight: .semibold))
                            .foregroundStyle(isSelected ? Theme.textPrimary : Theme.textSecondary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .background(
                                RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                                    .fill(isSelected ? accent.opacity(0.22) : Theme.cardBackgroundElevated)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                                            .stroke(isSelected ? accent.opacity(0.65) : Color.white.opacity(0.08), lineWidth: 0.8)
                                    )
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(filter.title)
                    .accessibilityValue(isSelected ? "Selected" : "")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
    }

    // MARK: - Feed Item Row (shared between flat and grouped modes)

    @ViewBuilder
    private func feedItemRow(_ item: WorkoutFeedItem) -> some View {
        let candidates: [WorkoutFeedItem] = {
            if item.source == .atlas && !item.isMerged {
                return service.mergeCandidates(for: item)
            }
            return []
        }()
        WorkoutFeedCard(
            item: item,
            onTap: { selectedWorkout = item },
            linkCandidates: candidates,
            onLinkTap: (item.source == .atlas && !item.isMerged && !candidates.isEmpty) ? { mergeAtlasItem = item } : nil
        )
        .padding(.vertical, Theme.Spacing.xs)
        .listRowInsets(EdgeInsets(top: 0, leading: Theme.Spacing.md, bottom: 0, trailing: Theme.Spacing.md))
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            if item.source == .atlas {
                Button(role: .destructive) {
                    workoutToDelete = item
                    showDeleteConfirm = true
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .tint(Color(hex: "FF3B30"))
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            if item.source == .atlas {
                Button {
                    workoutToShare = WorkoutShareID(id: item.id.uuidString.lowercased())
                } label: {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .tint(Theme.accent)
            }
        }
    }

    // MARK: - Merge Suggestion Banner

    private var mergeSuggestionBanner: some View {
        HStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "link.circle.fill")
                .font(.system(size: 20))
                .foregroundStyle(Theme.accent)

            VStack(alignment: .leading, spacing: 2) {
                Text("\(mergeSuggestions.count == 1 ? "1 workout" : "\(mergeSuggestions.count) workouts") can be linked to Health")
                    .font(Theme.Font.callout)
                    .foregroundStyle(Theme.textPrimary)
                Text("Tap the link icon on Atlas workouts to merge")
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.textSecondary)
            }

            Spacer()

            Button {
                for item in mergeSuggestions {
                    dismissedSuggestions.insert(item.id)
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss linking suggestions")
        }
        .padding(Theme.Spacing.md)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                .fill(Theme.accent.opacity(0.1))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                        .stroke(Theme.accent.opacity(0.25), lineWidth: 0.5)
                )
        )
        .padding(.vertical, Theme.Spacing.xs)
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: Theme.Spacing.md) {
            Spacer()
            Image(systemName: "figure.run.circle")
                .font(.system(size: 52, weight: .light))
                .foregroundStyle(Theme.textSecondary)
            Text("No workouts yet")
                .font(Theme.Font.title2)
                .foregroundStyle(Theme.textPrimary)
            Text("Your workout history from Apple Health and Atlas will appear here.")
                .font(Theme.Font.callout)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, Theme.Spacing.xl)
            Spacer()
        }
    }
}

// MARK: - WorkoutFeedCard

private struct WorkoutFeedCard: View {
    let item: WorkoutFeedItem
    let onTap: () -> Void
    var linkCandidates: [WorkoutFeedItem] = []
    var onLinkTap: (() -> Void)? = nil
    @Environment(UserPreferences.self) private var prefs
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var accentColor: Color {
        switch item.workoutType {
        case "lift":    return Theme.accentLifting
        case "run":     return Theme.accentRunning
        case "swim":    return Color(hex: "4EA8C4")
        case "cycle":   return Color(hex: "6EBA7A")
        case "climb":   return Color(hex: "C8A97E")
        case "stretch": return Theme.accentStretching
        case "yoga":    return Color(hex: "A988C9")
        case "hike":    return Color(hex: "7CA36B")
        default:        return Theme.accent
        }
    }

    private var typeIcon: String {
        switch item.workoutType {
        case "lift":    return "dumbbell.fill"
        case "run":     return "figure.run"
        case "swim":    return "figure.pool.swim"
        case "cycle":   return "figure.outdoor.cycle"
        case "climb":   return "figure.climbing"
        case "stretch": return "figure.flexibility"
        case "yoga":    return "figure.mind.and.body"
        case "hike":    return "figure.hiking"
        case "walk":    return "figure.walk"
        default:        return "figure.mixed.cardio"
        }
    }

    private var dateText: String {
        let cal = Calendar.current
        if cal.isDateInToday(item.startedAt) {
            return "Today, \(timeString(item.startedAt))"
        } else if cal.isDateInYesterday(item.startedAt) {
            return "Yesterday, \(timeString(item.startedAt))"
        } else {
            let f = DateFormatter.cached("EEE MMM d, h:mm a")
            return f.string(from: item.startedAt)
        }
    }

    private func timeString(_ date: Date) -> String {
        let f = DateFormatter.cached("h:mm a")
        return f.string(from: date)
    }

    private var durationText: String? {
        guard let secs = item.durationSeconds, secs > 0 else { return nil }
        let mins = secs / 60
        if mins < 60 { return "\(mins)m" }
        let h = mins / 60; let m = mins % 60
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {

                // Header
                HStack(alignment: .center, spacing: Theme.Spacing.sm) {
                    ZStack {
                        Circle()
                            .fill(accentColor.opacity(0.18))
                            .frame(width: 40, height: 40)
                        Image(systemName: typeIcon)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(accentColor)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                            .font(Theme.Font.headline)
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(dynamicTypeSize >= .accessibility1 ? nil : 1)
                        Text(dateText)
                            .font(Theme.Font.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }

                    Spacer()

                    // Link button only for Atlas workouts that are NOT yet merged and have candidates
                    if item.source == .atlas && !item.isMerged && !linkCandidates.isEmpty {
                        Button {
                            onLinkTap?()
                        } label: {
                            Image(systemName: "link.circle.fill")
                                .font(.system(size: 22, weight: .medium))
                                .foregroundStyle(Theme.accent)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Link \(item.title) with Apple Health")
                    }

                    // Badge area
                    if item.isMerged {
                        mergedBadgeStack
                    } else {
                        sourceBadge
                    }
                }

                // Stats row
                HStack(spacing: Theme.Spacing.md) {
                    if let dur = durationText {
                        statChip(icon: "clock", value: dur)
                    }

                    if let run = item.runStats {
                        statChip(icon: "map", value: prefs.displayDistance(run.distanceKm))
                        if let pace = run.avgPaceSecPerKm {
                            statChip(icon: "speedometer", value: prefs.displayPace(pace))
                        }
                    }

                    if let lift = item.liftStats {
                        if lift.exerciseCount > 0 {
                            statChip(icon: "list.bullet", value: "\(lift.exerciseCount) ex")
                        }
                        if lift.totalSets > 0 {
                            statChip(icon: "repeat", value: "\(lift.totalSets) sets")
                        }
                    }

                    if let cal = item.caloriesBurned, cal > 0 {
                        statChip(icon: "flame.fill", value: "\(Int(cal)) cal")
                    }
                }
            }
            .padding(Theme.Spacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                    .fill(accentColor.opacity(0.06))
            )
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(workoutAccessibilityLabel)
        .accessibilityHint("Shows workout details")
    }

    private var workoutAccessibilityLabel: String {
        var parts = [item.title, dateText]
        if let durationText { parts.append(durationText) }
        if let run = item.runStats {
            parts.append(prefs.displayDistance(run.distanceKm))
        }
        if let lift = item.liftStats {
            if lift.exerciseCount > 0 { parts.append("\(lift.exerciseCount) exercises") }
            if lift.totalSets > 0 { parts.append("\(lift.totalSets) sets") }
        }
        if let calories = item.caloriesBurned, calories > 0 {
            parts.append("\(Int(calories)) calories")
        }
        parts.append(item.isMerged ? "Atlas and Apple Health" : (item.source == .atlas ? "Atlas" : "Apple Health"))
        return parts.joined(separator: ", ")
    }

    // Two badges stacked vertically for merged workouts
    @ViewBuilder
    private var mergedBadgeStack: some View {
        VStack(spacing: 4) {
            // Top: Health badge
            HStack(spacing: 4) {
                Image(systemName: "heart.fill")
                    .font(.system(size: 9))
                Text("Health")
                    .font(Theme.Font.micro)
            }
            .foregroundStyle(Color(hex: "FF3B30"))
            .frame(width: 80, height: 24)
            .background(Capsule().fill(Color(hex: "FF3B30").opacity(0.12)))

            // Bottom: Atlas badge
            HStack(spacing: 4) {
                Image(systemName: "a.circle.fill")
                    .font(.system(size: 9))
                Text("Atlas")
                    .font(Theme.Font.micro)
            }
            .foregroundStyle(Color.white)
            .frame(width: 80, height: 24)
            .background(
                Capsule()
                    .fill(Color(hex: "2C2C2E"))
                    .overlay(Capsule().stroke(Color.white.opacity(0.2), lineWidth: 0.5))
            )
        }
    }

    @ViewBuilder
    private var sourceBadge: some View {
        switch item.source {
        case .healthKit:
            HStack(spacing: 4) {
                Image(systemName: "heart.fill")
                    .font(.system(size: 9))
                Text("Health")
                    .font(Theme.Font.micro)
            }
            .foregroundStyle(Color(hex: "FF3B30"))
            .frame(width: 80, height: 24)
            .background(Capsule().fill(Color(hex: "FF3B30").opacity(0.12)))

        case .atlas:
            HStack(spacing: 4) {
                Image(systemName: "a.circle.fill")
                    .font(.system(size: 9))
                Text("Atlas")
                    .font(Theme.Font.micro)
            }
            .foregroundStyle(Color.white)
            .frame(width: 80, height: 24)
            .background(
                Capsule()
                    .fill(Theme.cardBackgroundElevated)
                    .overlay(Capsule().stroke(Color.white.opacity(0.2), lineWidth: 0.5))
            )
        }
    }

    @ViewBuilder
    private func statChip(icon: String, value: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
            Text(value)
                .font(Theme.Font.micro)
                .foregroundStyle(Theme.textSecondary)
        }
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

    var body: some View {
        VStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 2)
                .fill(Color.white.opacity(0.3))
                .frame(width: 36, height: 4)
                .padding(.top, Theme.Spacing.md)

            ScrollView {
                VStack(spacing: Theme.Spacing.lg) {
                    VStack(spacing: 4) {
                        Image(systemName: "link.circle.fill")
                            .font(.system(size: 36))
                            .foregroundStyle(Theme.accent)
                        Text("Link with another workout")
                            .font(Theme.Font.title2)
                            .foregroundStyle(Theme.textPrimary)
                        Text("Merging will sync duration and calories from Apple Health into your Atlas workout.")
                            .font(Theme.Font.caption)
                            .foregroundStyle(Theme.textSecondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.top, Theme.Spacing.md)

                    workoutRow(item: atlasItem, isAtlas: true)

                    Image(systemName: "arrow.down")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)

                    if candidates.isEmpty {
                        Text("No nearby workouts found within 2 hours.")
                            .font(Theme.Font.callout)
                            .foregroundStyle(Theme.textSecondary)
                            .multilineTextAlignment(.center)
                            .padding(.vertical, Theme.Spacing.sm)
                    } else if candidates.count > 1 {
                        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                            Text("SELECT WORKOUT TO MERGE")
                                .font(Theme.Font.micro)
                                .foregroundStyle(Theme.textSecondary)
                                .padding(.horizontal, Theme.Spacing.xs)

                            ForEach(candidates) { candidate in
                                Button {
                                    selectedCandidate = candidate
                                } label: {
                                    HStack {
                                        workoutRow(item: candidate, isAtlas: candidate.source == .atlas)
                                        if selectedCandidate?.id == candidate.id {
                                            Image(systemName: "checkmark.circle.fill")
                                                .foregroundStyle(Theme.accent)
                                                .padding(.trailing, Theme.Spacing.sm)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)

                                if candidate.source == .atlas {
                                    Text("Atlas + Atlas merge not yet supported.")
                                        .font(Theme.Font.micro)
                                        .foregroundStyle(Color(hex: "FF3B30"))
                                        .padding(.horizontal, Theme.Spacing.sm)
                                        .padding(.bottom, Theme.Spacing.xs)
                                }
                            }
                        }
                    } else if let candidate = selectedCandidate {
                        workoutRow(item: candidate, isAtlas: candidate.source == .atlas)

                        if candidate.source == .atlas {
                            Text("Atlas + Atlas merge not yet supported.")
                                .font(Theme.Font.caption)
                                .foregroundStyle(Color(hex: "FF3B30"))
                                .multilineTextAlignment(.center)
                        }
                    }

                    // Merge button — only enabled if selected candidate is HK
                    let canMerge: Bool = {
                        guard let c = selectedCandidate else { return false }
                        return c.source == .healthKit && !isMerging
                    }()

                    Button {
                        guard let hkItem = selectedCandidate,
                              hkItem.source == .healthKit,
                              !isMerging else { return }
                        isMerging = true
                        Task {
                            defer { isMerging = false }
                            try? await service.mergeAtlasWithHealthKit(
                                atlasId: atlasItem.id,
                                hkItem: hkItem,
                                userId: userId
                            )
                            dismiss()
                            onDismiss()
                        }
                    } label: {
                        HStack(spacing: Theme.Spacing.xs) {
                            if isMerging {
                                ProgressView().tint(.white).scaleEffect(0.85)
                            } else {
                                Image(systemName: "link")
                                    .font(.system(size: 14, weight: .semibold))
                            }
                            Text(isMerging ? "Merging…" : "Merge Workouts")
                                .font(Theme.Font.rounded(15, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(
                            Capsule().fill(canMerge ? Theme.accent : Theme.accent.opacity(0.4))
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(!canMerge)

                    Button {
                        dismiss()
                        onDismiss()
                    } label: {
                        Text("Cancel")
                            .font(Theme.Font.callout)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.bottom, Theme.Spacing.xxl)
            }
        }
    }

    @ViewBuilder
    private func workoutRow(item: WorkoutFeedItem, isAtlas: Bool) -> some View {
        HStack(spacing: Theme.Spacing.sm) {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(Theme.Font.headline)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)

                let f = DateFormatter.cached("EEE MMM d, h:mm a")
                Text(f.string(from: item.startedAt))
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.textSecondary)

                HStack(spacing: Theme.Spacing.md) {
                    if let secs = item.durationSeconds, secs > 0 {
                        let mins = secs / 60
                        let durStr = mins < 60 ? "\(mins)m" : "\(mins/60)h \(mins%60 == 0 ? "" : "\(mins%60)m")"
                        Label(durStr, systemImage: "clock")
                            .font(Theme.Font.micro)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    if let cal = item.caloriesBurned, cal > 0 {
                        Label("\(Int(cal)) cal", systemImage: "flame.fill")
                            .font(Theme.Font.micro)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
            }

            Spacer()

            HStack(spacing: 4) {
                Image(systemName: isAtlas ? "a.circle.fill" : "heart.fill")
                    .font(.system(size: 9))
                Text(isAtlas ? "Atlas" : "Health")
                    .font(Theme.Font.micro)
            }
            .foregroundStyle(isAtlas ? Color.white : Color(hex: "FF3B30"))
            .padding(.horizontal, Theme.Spacing.xs)
            .padding(.vertical, 3)
            .background(
                Group {
                    if isAtlas {
                        Capsule().fill(Theme.cardBackgroundElevated)
                            .overlay(Capsule().stroke(Color.white.opacity(0.2), lineWidth: 0.5))
                    } else {
                        Capsule().fill(Color(hex: "FF3B30").opacity(0.12))
                    }
                }
            )
        }
        .padding(Theme.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                .fill(Theme.cardBackground)
        )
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
    @State private var storedScorecard: WorkoutScorecard? = nil

    private let feedService = WorkoutFeedService.shared

    init(item: WorkoutFeedItem, userId: UUID, onContextSaved: @escaping () -> Void) {
        self.item = item
        self.userId = userId
        self.onContextSaved = onContextSaved
        _displayTitle = State(initialValue: item.title)
        _renameDraft = State(initialValue: item.title)
    }

    private var accentColor: Color {
        switch item.workoutType {
        case "lift":    return Theme.accentLifting
        case "run":     return Theme.accentRunning
        case "swim":    return Color(hex: "4EA8C4")
        case "cycle":   return Color(hex: "6EBA7A")
        case "climb":   return Color(hex: "C8A97E")
        case "stretch": return Theme.accentStretching
        case "yoga":    return Color(hex: "A988C9")
        case "hike":    return Color(hex: "7CA36B")
        default:        return Theme.accent
        }
    }

    private var typeIcon: String {
        switch item.workoutType {
        case "lift":    return "dumbbell.fill"
        case "run":     return "figure.run"
        case "swim":    return "figure.pool.swim"
        case "cycle":   return "figure.outdoor.cycle"
        case "climb":   return "figure.climbing"
        case "stretch": return "figure.flexibility"
        case "yoga":    return "figure.mind.and.body"
        case "hike":    return "figure.hiking"
        case "walk":    return "figure.walk"
        default:        return "figure.mixed.cardio"
        }
    }

    private var formattedDate: String {
        let f = DateFormatter.cached("EEEE, MMMM d, yyyy")
        return f.string(from: item.startedAt)
    }

    private var formattedTime: String {
        let f = DateFormatter.cached("h:mm a")
        var result = f.string(from: item.startedAt)
        if let end = item.endedAt {
            result += " · " + f.string(from: end)
        }
        return result
    }

    private var durationText: String {
        guard let secs = item.durationSeconds, secs > 0 else { return "--" }
        let mins = secs / 60
        if mins < 60 { return "\(mins) min" }
        let h = mins / 60; let m = mins % 60
        return m == 0 ? "\(h) hr" : "\(h) hr \(m) min"
    }

    private var resolvedRunStats: RunStats? {
        runStatsOverride ?? item.runStats
    }

    var body: some View {
        ZStack {
        ScrollView {
            VStack(spacing: Theme.Spacing.md) {
                Spacer().frame(height: Theme.Spacing.sm)

                if item.source == .atlas {
                    atlasDetailContent
                } else {
                    hkDetailContent
                }

                Spacer().frame(height: Theme.Spacing.xxl)
            }
            .padding(.horizontal, Theme.Spacing.md)
        }
        .atlasBackground()

        // Copied toast
        if showCopiedToast {
            VStack {
                Spacer()
                Text("Copied to clipboard!")
                    .font(Theme.Font.callout)
                    .foregroundStyle(.white)
                    .padding(.horizontal, Theme.Spacing.md)
                    .padding(.vertical, Theme.Spacing.sm)
                    .background(Color(hex: "2C2C2E"), in: Capsule())
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .padding(.bottom, 100)
            }
            .allowsHitTesting(false)
        }
        } // ZStack
        .navigationTitle(displayTitle)
        .appEntityIdentifier(EntityIdentifier(for: WorkoutEntity.self, identifier: item.id))
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            if item.source == .atlas {
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: Theme.Spacing.sm) {
                        if item.workoutType == "lift" && !atlasSetRows.isEmpty {
                            Button { copyForStrava() } label: { Image(systemName: "doc.on.doc") }
                                .tint(accentColor)
                        }
                        Button {
                            showShareSheet = true
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .tint(accentColor)

                        Button {
                            renameDraft = displayTitle
                            showRenameAlert = true
                        } label: {
                            Image(systemName: "pencil")
                        }
                        .tint(accentColor)
                    }
                }
            }
        }
        .sheet(isPresented: $showShareSheet) {
            ShareWorkoutSheet(workoutId: item.id.uuidString.lowercased())
                .presentationBackground(Theme.background)
        }
        .task {
            if item.workoutType == "run" {
                await loadRunDetailsContext(autoPrompt: item.source == .healthKit)
                await loadRunGoals()
                await loadRunStatsIfNeeded()
            } else if item.source == .atlas {
                if item.workoutType == "climb" {
                    await loadClimbLogs()
                } else {
                    await loadAtlasSets()
                    if item.workoutType == "lift" {
                        storedScorecard = await WorkoutScorecardService().fetch(workoutId: item.id)
                    }
                }
            } else if item.canAddContext {
                isLoadingContext = true
                atlasContext = await WorkoutParserService.shared.fetchContext(forHKId: item.id, userId: userId)
                isLoadingContext = false
            }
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
                    atlasContext = await WorkoutParserService.shared.fetchContext(forHKId: item.id, userId: userId)
                    onContextSaved()
                }
            }
            .presentationBackground(Theme.background)
        }
        .sheet(isPresented: $showRunDetailsSheet) {
            RunDetailsSheet(
                item: item,
                initialSubtype: runDetailsContext?.workoutSubtype,
                initialNotes: runDetailsContext?.notes ?? "",
                onSave: { subtype, notes in
                    Task {
                        do {
                            try await feedService.saveRunDetails(
                                for: item,
                                userId: userId,
                                workoutSubtype: subtype,
                                notes: notes
                            )
                            await loadRunDetailsContext(autoPrompt: false)
                            onContextSaved()
                        } catch {
                            AppLogger.data.error("[RunDetails] save failed: \(error)")
                        }
                    }
                }
            )
            .presentationBackground(Theme.background)
        }
        .sheet(item: $selectedLiftGoalComparison) { comparison in
            LiftGoalDetailSheet(
                comparison: comparison,
                workoutSets: atlasSetRows.filter { $0.exercise_id == comparison.exerciseId }
            )
            .presentationBackground(Theme.background)
        }
        .sheet(isPresented: $showWeightProgressSheet) {
            WeightTrainingDetailView(vm: progressVM)
                .presentationBackground(Theme.background)
        }
        .sheet(item: $selectedExerciseProgressItem) { exercise in
            NavigationStack {
                ExerciseDetailView(
                    vm: progressVM,
                    item: exercise,
                    accent: Theme.accentLifting,
                    userId: userId
                )
            }
            .presentationBackground(Theme.background)
        }
        .onReceive(NotificationCenter.default.publisher(for: .runGoalsDidUpdate)) { notification in
            guard let changedUserId = notification.object as? UUID, changedUserId == userId else { return }
            guard item.workoutType == "run" else { return }
            Task { await loadRunGoals() }
        }
        .alert("Delete exercise context?", isPresented: $showDeleteContextAlert) {
            Button("Delete", role: .destructive) {
                guard let ctx = atlasContext else { return }
                Task {
                    isDeletingContext = true
                    try? await WorkoutParserService.shared.deleteContext(workoutId: ctx.workoutId, userId: userId)
                    atlasContext = nil
                    isDeletingContext = false
                    onContextSaved()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This will remove all saved exercises and sets for this workout.")
        }
        .alert("Delete this workout?", isPresented: $showAtlasDeleteAlert) {
            Button("Delete", role: .destructive) {
                Task {
                    do {
                        try await feedService.deleteWorkout(workoutId: item.id, userId: userId)
                        onContextSaved()
                        dismiss()
                    } catch {
                        AppLogger.data.error("[WorkoutDetail] delete failed: \(error)")
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This will permanently delete the workout and all its sets. This cannot be undone.")
        }
        .alert("Rename Workout", isPresented: $showRenameAlert) {
            TextField("Workout name", text: $renameDraft)
            Button("Save") {
                Task { await renameWorkoutTitle() }
            }
            Button("Cancel", role: .cancel) {
                renameDraft = displayTitle
            }
        } message: {
            Text("Choose a clearer title for this workout.")
        }
    }

    // MARK: - Atlas Detail Content

    @ViewBuilder
    private var atlasDetailContent: some View {
        heroHeader

        if item.workoutType == "run" {
            if let run = resolvedRunStats {
                runStatsSection(run)
            }
            runDetailsSection
            runGoalComparisonSection
        } else if item.workoutType == "climb" {
            if isLoadingAtlasSets {
                loadingRow
            } else {
                ClimbingBreakdown(item: item, climbs: climbLogs, durationText: durationText, accent: accentColor, avgHROverride: linkedAvgHR)
                if !climbLogs.isEmpty {
                    copyButton(label: "Copy Session") { copyClimbs() }
                }
            }
        } else {
            if isLoadingAtlasSets {
                loadingRow
            } else {
                AtlasWorkoutBreakdown(
                    item: item,
                    setRows: atlasSetRows,
                    durationText: durationText,
                    accent: accentColor,
                    avgHROverride: linkedAvgHR,
                    liftGoalsByExercise: liftGoalsByExercise,
                    onTapExerciseProgress: { exerciseId in
                        Task { await openExerciseProgress(for: exerciseId) }
                    }
                )
                if let storedScorecard { WorkoutScorecardCard(card: storedScorecard) }
                if (item.workoutType == "stretch") && !atlasSetRows.isEmpty {
                    copyButton(label: "Copy Session") { copyForStrava() }
                }
            }
            liftGoalComparisonSection
            weightProgressShortcutSection
        }

        if let notes = item.notes, !notes.isEmpty {
            notesSection(notes)
        }

        sourceBadgeRow

        if item.workoutType != "run" {
            // Edit Workout button
            Button {
                showAddContext = true
            } label: {
                HStack(spacing: Theme.Spacing.xs) {
                    Image(systemName: "pencil")
                        .font(.system(size: 14, weight: .semibold))
                    Text("Edit Workout")
                        .font(Theme.Font.rounded(15, weight: .semibold))
                }
                .foregroundStyle(Theme.accent)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                        .fill(Theme.accent.opacity(0.12))
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                                .stroke(Theme.accent.opacity(0.3), lineWidth: 0.5)
                        )
                )
            }
            .buttonStyle(.plain)

        }

        // Delete button
        Button {
            showAtlasDeleteAlert = true
        } label: {
            HStack(spacing: Theme.Spacing.xs) {
                Image(systemName: "trash")
                    .font(.system(size: 14, weight: .semibold))
                Text("Delete Workout")
                    .font(Theme.Font.rounded(15, weight: .semibold))
            }
            .foregroundStyle(Color(hex: "FF3B30"))
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                    .fill(Color(hex: "FF3B30").opacity(0.12))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                            .stroke(Color(hex: "FF3B30").opacity(0.3), lineWidth: 0.5)
                    )
            )
        }
        .buttonStyle(.plain)
        .padding(.top, Theme.Spacing.xs)
    }

    // MARK: - HealthKit Detail Content

    @ViewBuilder
    private var hkDetailContent: some View {
        heroHeader

        if let run = resolvedRunStats {
            runStatsSection(run)
        }

        if let lift = item.liftStats {
            liftStatsSection(lift)
        }

        if item.workoutType == "run" {
            runDetailsSection
            runGoalComparisonSection
        } else if item.canAddContext {
            atlasContextSection
        }

        if let notes = item.notes, !notes.isEmpty {
            notesSection(notes)
        }

        sourceBadgeRow
    }

    // MARK: - Load Atlas Sets

    private func loadAtlasSets() async {
        isLoadingAtlasSets = true
        defer { isLoadingAtlasSets = false }
        do {
            let rows: [AtlasSetRow] = try await SupabaseService.shared.client
                .from("workout_sets")
                .select("exercise_id, set_number, weight_lb, weight_kg, reps, is_warmup, is_each_hand, created_at, exercises(name, muscle_group, category)")
                .eq("workout_id", value: item.id.uuidString)
                .order("created_at", ascending: true)
                .order("set_number", ascending: true)
                .execute()
                .value
            // Filter out rows where both weight and reps are null
            atlasSetRows = rows.filter { $0.weight_lb != nil || $0.weight_kg != nil || $0.reps != nil }
            await loadLiftGoalComparisons()
        } catch {
            AppLogger.data.error("[WorkoutDetail] loadAtlasSets failed: \(error)")
            atlasSetRows = []
            liftGoalsByExercise = [:]
        }
    }

    private func loadClimbLogs() async {
        isLoadingAtlasSets = true
        defer { isLoadingAtlasSets = false }
        do {
            let rows: [ClimbLogRow] = try await SupabaseService.shared.client
                .from("climbing_logs")
                .select("id, grade, grade_system, attempts, result, logged_at")
                .eq("workout_id", value: item.id.uuidString)
                .order("logged_at", ascending: true)
                .execute()
                .value
            climbLogs = rows
        } catch {
            AppLogger.data.error("[WorkoutDetail] loadClimbLogs failed: \(error)")
            climbLogs = []
        }
    }

    private var loadingRow: some View {
        HStack { Spacer(); ProgressView().tint(accentColor); Spacer() }
            .padding(.vertical, Theme.Spacing.lg)
    }

    @ViewBuilder
    private func copyButton(label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Theme.Spacing.xs) {
                Image(systemName: "doc.on.doc").font(.system(size: 14, weight: .semibold))
                Text(label).font(Theme.Font.rounded(15, weight: .semibold))
            }
            .foregroundStyle(accentColor)
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                    .fill(accentColor.opacity(0.12))
                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                        .stroke(accentColor.opacity(0.3), lineWidth: 0.5))
            )
        }
        .buttonStyle(.plain)
    }

    private func copyClimbs() {
        var lines = [displayTitle, formattedDate, ""]
        for c in climbLogs {
            let color = c.routeColor.map { " (\($0))" } ?? ""
            let plural = c.attempts == 1 ? "" : "s"
            lines.append("\(c.rawGrade)\(color) · \(c.attempts) attempt\(plural) · \(c.result.capitalized)")
        }
        UIPasteboard.general.string = lines.joined(separator: "\n")
        withAnimation { showCopiedToast = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            withAnimation { showCopiedToast = false }
        }
    }

    private func loadRunDetailsContext(autoPrompt: Bool) async {
        isLoadingRunDetails = true
        defer { isLoadingRunDetails = false }

        let context = await feedService.fetchRunDetailsContext(for: item, userId: userId)
        runDetailsContext = context

        guard autoPrompt, !didAutoPromptRunDetails else { return }
        didAutoPromptRunDetails = true

        let savedSubtype = context?.workoutSubtype?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasSavedTag = !(savedSubtype?.isEmpty ?? true)
        let hasSavedNotes = !(context?.notes?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)

        if !hasSavedTag && !hasSavedNotes {
            showRunDetailsSheet = true
        }
    }

    private func loadRunGoals() async {
        guard item.workoutType == "run" else {
            runGoals = [:]
            return
        }

        func mapModernRows(_ rows: [RunGoalRow]) -> [RunGoalType: RunGoal] {
            var mapped: [RunGoalType: RunGoal] = [:]
            for row in rows {
                guard let type = RunGoalType(dbValue: row.goal_type) else { continue }
                if mapped[type] != nil { continue }
                let basis = row.pace_basis.flatMap(RunPaceBasis.init(dbValue:))
                mapped[type] = RunGoal(
                    id: row.id,
                    type: type,
                    targetDistanceKm: row.target_distance_km,
                    targetDurationSeconds: row.target_duration_seconds,
                    targetPaceSecPerKm: row.target_pace_sec_per_km,
                    paceBasis: basis,
                    paceBasisValue: row.pace_basis_value
                )
            }
            return mapped
        }

        func mapLegacyRows(_ rows: [RunGoalLegacyRow]) -> [RunGoalType: RunGoal] {
            var mapped: [RunGoalType: RunGoal] = [:]
            for row in rows {
                guard let type = RunGoalType(dbValue: row.goal_type) else { continue }
                if mapped[type] != nil { continue }
                mapped[type] = RunGoal(
                    id: row.id,
                    type: type,
                    targetDistanceKm: row.target_distance_km,
                    targetDurationSeconds: row.target_duration_seconds,
                    targetPaceSecPerKm: row.target_pace_sec_per_km,
                    paceBasis: nil,
                    paceBasisValue: nil
                )
            }
            return mapped
        }

        do {
            let userIdValue = userId.atlasId
            SupabaseService.shared.logUserScopedQuery(table: "run_goals", userId: userIdValue)
            let rows: [RunGoalRow] = try await SupabaseService.shared.client
                .from("run_goals")
                .select("id, goal_type, target_distance_km, target_duration_seconds, target_pace_sec_per_km, pace_basis, pace_basis_value")
                .eq("user_id", value: userIdValue)
                .order("updated_at", ascending: false)
                .execute()
                .value
            runGoals = mapModernRows(rows)
        } catch {
            AppLogger.data.error("[WorkoutDetail] loadRunGoals modern fetch failed, trying legacy fallback: \(error)")
            do {
                let userIdValue = userId.atlasId
                let rows: [RunGoalLegacyRow] = try await SupabaseService.shared.client
                    .from("run_goals")
                    .select("id, goal_type, target_distance_km, target_duration_seconds, target_pace_sec_per_km")
                    .eq("user_id", value: userIdValue)
                    .execute()
                    .value
                runGoals = mapLegacyRows(rows)
            } catch {
                AppLogger.data.error("[WorkoutDetail] loadRunGoals failed (legacy fallback): \(error)")
                runGoals = [:]
            }
        }
    }

    private func loadRunStatsIfNeeded() async {
        guard item.workoutType == "run", resolvedRunStats == nil else { return }

        struct RunRow: Decodable {
            let distance_km: Double
            let avg_pace_sec_per_km: Int?
            let avg_heart_rate: Int?
            let elevation_gain_m: Double?
        }

        do {
            let rows: [RunRow] = try await SupabaseService.shared.client
                .from("run_details")
                .select("distance_km, avg_pace_sec_per_km, avg_heart_rate, elevation_gain_m")
                .eq("workout_id", value: item.id.atlasId)
                .limit(1)
                .execute()
                .value
            if let row = rows.first {
                runStatsOverride = RunStats(
                    distanceKm: row.distance_km,
                    avgPaceSecPerKm: row.avg_pace_sec_per_km,
                    avgHeartRate: row.avg_heart_rate,
                    elevationGainM: row.elevation_gain_m
                )
            }
        } catch {
            AppLogger.data.error("[WorkoutDetail] loadRunStatsIfNeeded failed: \(error)")
        }
    }

    private func loadLiftGoalComparisons() async {
        guard item.workoutType == "lift", !atlasSetRows.isEmpty else {
            liftGoalsByExercise = [:]
            return
        }

        let exerciseIds = Array(Set(atlasSetRows.map(\.exercise_id)))
        let idValues = exerciseIds.map { $0.uuidString.lowercased() }

        do {
            let userIdValue = userId.atlasId
            SupabaseService.shared.logUserScopedQuery(table: "pr_goals", userId: userIdValue)
            let rows: [LiftGoalRow] = try await SupabaseService.shared.client
                .from("pr_goals")
                .select("exercise_id, target_weight_lb, target_reps, started_at")
                .eq("user_id", value: userIdValue)
                .in("exercise_id", values: idValues)
                .order("started_at", ascending: false)
                .execute()
                .value

            var latest: [UUID: LiftGoalSnapshot] = [:]
            for row in rows where latest[row.exercise_id] == nil {
                latest[row.exercise_id] = LiftGoalSnapshot(
                    exerciseId: row.exercise_id,
                    targetWeightLb: row.target_weight_lb,
                    targetReps: row.target_reps
                )
            }
            liftGoalsByExercise = latest
        } catch {
            AppLogger.data.error("[WorkoutDetail] loadLiftGoalComparisons failed: \(error)")
            liftGoalsByExercise = [:]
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
        guard item.workoutType == "run", let run = resolvedRunStats else { return [] }
        var comparisons: [WorkoutGoalComparison] = []

        if let distanceGoal = runGoals[.distance]?.targetDistanceKm, distanceGoal > 0 {
            let achieved = run.distanceKm >= distanceGoal
            let remainingKm = max(0, distanceGoal - run.distanceKm)
            let fraction = min(max(run.distanceKm / distanceGoal, 0), 1)
            let status = achieved
                ? "Distance target met in this run."
                : "\(prefs.displayDistance(remainingKm)) left to hit this target."
            comparisons.append(WorkoutGoalComparison(
                title: "Distance",
                goalText: prefs.displayDistance(distanceGoal),
                actualText: prefs.displayDistance(run.distanceKm),
                statusText: status,
                achieved: achieved,
                progressFraction: fraction
            ))
        }

        if let durationGoal = runGoals[.duration]?.targetDurationSeconds, durationGoal > 0,
           let actualDuration = item.durationSeconds, actualDuration > 0 {
            let achieved = actualDuration >= durationGoal
            let remaining = max(0, durationGoal - actualDuration)
            let fraction = min(max(Double(actualDuration) / Double(durationGoal), 0), 1)
            let status = achieved
                ? "Duration target met in this run."
                : "\(durationLabel(seconds: remaining)) left to hit this target."
            comparisons.append(WorkoutGoalComparison(
                title: "Time",
                goalText: durationLabel(seconds: durationGoal),
                actualText: durationLabel(seconds: actualDuration),
                statusText: status,
                achieved: achieved,
                progressFraction: fraction
            ))
        }

        if let paceGoal = runGoals[.pace]?.targetPaceSecPerKm, paceGoal > 0,
           let actualPace = run.avgPaceSecPerKm, actualPace > 0 {
            let achieved = actualPace <= paceGoal
            let gap = max(0, actualPace - paceGoal)
            let fraction = min(max(Double(paceGoal) / Double(actualPace), 0), 1)
            let status = achieved
                ? "Pace target met in this run."
                : "\(paceGapText(seconds: gap)) faster needed."
            comparisons.append(WorkoutGoalComparison(
                title: "Speed",
                goalText: prefs.displayPace(paceGoal),
                actualText: prefs.displayPace(actualPace),
                statusText: status,
                achieved: achieved,
                progressFraction: fraction
            ))
        }

        return comparisons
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
            let status = achieved
                ? "Goal hit in this workout."
                : "\(prefs.displayWeight(remainingLb)) to go."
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

    private func paceGapText(seconds: Int) -> String {
        let mins = seconds / 60
        let secs = seconds % 60
        return String(format: "%d:%02d", mins, secs)
    }

    private func renameWorkoutTitle() async {
        guard item.source == .atlas else { return }
        let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            renameDraft = displayTitle
            return
        }

        struct RenamePatch: Encodable { let title: String }
        do {
            let userIdValue = userId.atlasId
            SupabaseService.shared.logUserScopedQuery(table: "workouts", userId: userIdValue)
            _ = try await SupabaseService.shared.client
                .from("workouts")
                .update(RenamePatch(title: trimmed))
                .eq("id", value: item.id.atlasId)
                .eq("user_id", value: userIdValue)
                .execute()

            displayTitle = trimmed
            renameDraft = trimmed
            onContextSaved()
        } catch {
            AppLogger.data.error("[WorkoutDetail] rename failed: \(error)")
            renameDraft = displayTitle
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

    // MARK: - Run Details Section

    @ViewBuilder
    private var runDetailsSection: some View {
        GlassEffectContainer {
            Button { showRunDetailsSheet = true } label: {
                HStack(spacing: Theme.Spacing.sm) {
                    ZStack {
                        Circle().fill(Theme.accentRunning.opacity(0.15)).frame(width: 34, height: 34)
                        Image(systemName: "figure.run")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.accentRunning)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("Run Details")
                                .font(Theme.Font.rounded(14, weight: .semibold))
                                .foregroundStyle(Theme.textPrimary)
                            if isLoadingRunDetails {
                                ProgressView().scaleEffect(0.6).tint(Theme.accentRunning)
                            } else if let subtype = runDetailsContext?.workoutSubtype,
                                      let tag = RunWorkoutTag.fromSubtype(subtype) {
                                Text(tag.title)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Theme.accentRunning)
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(Capsule().fill(Theme.accentRunning.opacity(0.18)))
                            }
                        }
                        if let notes = runDetailsContext?.notes,
                           !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text(notes)
                                .font(Theme.Font.micro)
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(1)
                        } else {
                            Text("Tap to tag this run")
                                .font(Theme.Font.micro)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary.opacity(0.5))
                }
                .padding(Theme.Spacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                        .fill(Color(hex: "1C1C1E"))
                )
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private var runGoalComparisonSection: some View {
        GlassEffectContainer {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("GOAL CHECK")
                        .font(Theme.Font.micro)
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()
                    if let subtype = runDetailsContext?.workoutSubtype,
                       let tag = RunWorkoutTag.fromSubtype(subtype), tag != .none {
                        Text(tag.title.uppercased())
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Theme.accentRunning.opacity(0.8))
                    }
                }
                .padding(.bottom, Theme.Spacing.sm)

                if runGoalComparisons.isEmpty {
                    HStack(spacing: Theme.Spacing.sm) {
                        Image(systemName: "target")
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.textSecondary)
                        Text("No goals set. Tap Goals in Run Tracking to add targets.")
                            .font(Theme.Font.micro)
                            .foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, Theme.Spacing.xs)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(runGoalComparisons.enumerated()), id: \.element.id) { idx, comparison in
                            runGoalCompactRow(comparison)
                            if idx < runGoalComparisons.count - 1 {
                                Divider().background(Color.white.opacity(0.07))
                            }
                        }
                    }
                }
            }
            .padding(Theme.Spacing.md)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
        }
    }

    @ViewBuilder
    private func runGoalCompactRow(_ comparison: WorkoutGoalComparison) -> some View {
        let fraction = min(max(comparison.progressFraction, 0), 1)
        let accent: Color = comparison.achieved ? Color(hex: "30D158") : Theme.accentRunning
        let icon: String = {
            switch comparison.title {
            case "Distance": return "map"
            case "Time":     return "clock"
            case "Speed":    return "speedometer"
            default:         return "circle"
            }
        }()

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 16)

                Text(comparison.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)

                Spacer()

                HStack(spacing: 4) {
                    Text(comparison.actualText)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(accent)
                    Text("/ \(comparison.goalText)")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                }

                if comparison.achieved {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(Color(hex: "30D158"))
                }
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3).fill(Color.white.opacity(0.08)).frame(height: 4)
                    RoundedRectangle(cornerRadius: 3).fill(accent)
                        .frame(width: max(4, geo.size.width * fraction), height: 4)
                }
            }
            .frame(height: 4)

            Text(comparison.statusText)
                .font(.system(size: 10))
                .foregroundStyle(comparison.achieved ? Color(hex: "30D158") : Theme.textSecondary)
        }
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private func runGoalProgressCard(_ comparison: WorkoutGoalComparison) -> some View {
        runGoalCompactRow(comparison)
    }

    @ViewBuilder
    private var liftGoalComparisonSection: some View {
        if !liftGoalComparisons.isEmpty {
            GlassEffectContainer {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    Text("LIFT GOAL CHECK")
                        .font(Theme.Font.micro)
                        .foregroundStyle(Theme.textSecondary)

                    ForEach(liftGoalComparisons) { comparison in
                        liftGoalProgressCard(comparison)
                    }
                }
                .padding(Theme.Spacing.md)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
            }
        }
    }

    @ViewBuilder
    private var weightProgressShortcutSection: some View {
        if item.workoutType == "lift" {
            GlassEffectContainer {
                Button {
                    Task { await openWeightProgress() }
                } label: {
                    HStack(spacing: Theme.Spacing.sm) {
                        ZStack {
                            Circle()
                                .fill(Theme.accentLifting.opacity(0.18))
                                .frame(width: 38, height: 38)
                            Image(systemName: "chart.line.uptrend.xyaxis")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Theme.accentLifting)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Progress Tracking")
                                .font(Theme.Font.rounded(15, weight: .semibold))
                                .foregroundStyle(Theme.textPrimary)
                            Text("Open the same Weight Training progress UI from Stats.")
                                .font(Theme.Font.micro)
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(2)
                        }

                        Spacer(minLength: Theme.Spacing.xs)

                        if isOpeningWeightProgress {
                            ProgressView()
                                .scaleEffect(0.8)
                                .tint(Theme.accentLifting)
                        } else {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.textSecondary.opacity(0.8))
                        }
                    }
                    .padding(Theme.Spacing.md)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                            .fill(Color(hex: "2C2C2E"))
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private func liftGoalProgressCard(_ comparison: LiftGoalComparison) -> some View {
        let fraction = max(0, min(1, comparison.currentWeightLb / max(comparison.goalWeightLb, 1)))
        let badgeColor: Color = comparison.achieved ? Color(hex: "30D158") : Theme.textSecondary

        Button {
            selectedLiftGoalComparison = comparison
        } label: {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                HStack(spacing: Theme.Spacing.sm) {
                    Text(comparison.exerciseName)
                        .font(Theme.Font.rounded(16, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: Theme.Spacing.xs)
                    HStack(spacing: 4) {
                        Image(systemName: comparison.achieved ? "checkmark.circle.fill" : "arrow.right")
                            .font(.system(size: 10, weight: .bold))
                        Text(comparison.achieved ? "goal hit" : "in progress")
                            .font(Theme.Font.micro)
                    }
                    .foregroundStyle(badgeColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(badgeColor.opacity(0.15), in: Capsule())
                }

                HStack(spacing: Theme.Spacing.lg) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Current")
                            .font(Theme.Font.micro)
                            .foregroundStyle(Theme.textSecondary)
                        Text(comparison.actualText)
                            .font(Theme.Font.rounded(18, weight: .bold))
                            .foregroundStyle(comparison.achieved ? Color(hex: "30D158") : Theme.accentLifting)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Goal")
                            .font(Theme.Font.micro)
                            .foregroundStyle(Theme.textSecondary)
                        Text(comparison.goalText)
                            .font(Theme.Font.rounded(18, weight: .bold))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary.opacity(0.5))
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Color.white.opacity(0.08))
                            .frame(height: 6)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(comparison.achieved ? Color(hex: "30D158") : Theme.accentLifting)
                            .frame(width: max(6, geo.size.width * fraction), height: 6)
                    }
                }
                .frame(height: 6)

                Text(comparison.statusText)
                    .font(Theme.Font.micro)
                    .foregroundStyle(badgeColor)
            }
            .padding(Theme.Spacing.md)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                    .fill(Color(hex: "2C2C2E"))
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func goalCheckRow(
        title: String,
        goal: String,
        actual: String,
        status: String,
        achieved: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs) {
                Text(title)
                    .font(Theme.Font.callout)
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                Text(achieved ? "Hit" : "In Progress")
                    .font(Theme.Font.micro)
                    .foregroundStyle(achieved ? Color(hex: "30D158") : Theme.textSecondary)
            }

            HStack(spacing: Theme.Spacing.xs) {
                Text("Goal \(goal)")
                    .font(Theme.Font.micro)
                    .foregroundStyle(Theme.textSecondary)
                Text("·")
                    .font(Theme.Font.micro)
                    .foregroundStyle(Theme.textSecondary.opacity(0.6))
                Text("This workout \(actual)")
                    .font(Theme.Font.micro)
                    .foregroundStyle(Theme.textSecondary)
            }

            Text(status)
                .font(Theme.Font.micro)
                .foregroundStyle(achieved ? Color(hex: "30D158") : Theme.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Theme.Spacing.sm)
        .padding(.vertical, Theme.Spacing.xs)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                .fill(Theme.cardBackgroundElevated)
        )
    }

    // MARK: - Atlas Context Section (for HK workouts)

    @ViewBuilder
    private var atlasContextSection: some View {
        GlassEffectContainer {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                HStack {
                    Text("EXERCISE CONTEXT")
                        .font(Theme.Font.micro)
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()
                    if isLoadingContext || isDeletingContext {
                        ProgressView().scaleEffect(0.75).tint(Theme.accent)
                    } else if atlasContext != nil {
                        Menu {
                            Button {
                                showAddContext = true
                            } label: {
                                Label("Edit Context", systemImage: "pencil")
                            }
                            Button(role: .destructive) {
                                showDeleteContextAlert = true
                            } label: {
                                Label("Delete Context", systemImage: "trash")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .font(.system(size: 18))
                                .foregroundStyle(Theme.accent)
                        }
                    }
                }

                if let ctx = atlasContext {
                    ForEach(ctx.exercises, id: \.id) { ex in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(ex.name)
                                .font(Theme.Font.callout)
                                .foregroundStyle(Theme.textPrimary)
                            ForEach(ex.sets, id: \.id) { s in
                                HStack(spacing: Theme.Spacing.xs) {
                                    Text("S\(s.setNumber)")
                                        .font(Theme.Font.micro)
                                        .foregroundStyle(Theme.textSecondary)
                                        .frame(width: 22, alignment: .leading)
                                    Text(contextSetWeightText(s))
                                        .font(Theme.Font.micro)
                                        .foregroundStyle(Theme.accentLifting)
                                    if let reps = s.reps {
                                        Text("× \(reps) reps")
                                            .font(Theme.Font.micro)
                                            .foregroundStyle(Theme.textSecondary)
                                    }
                                }
                            }
                        }
                        if ex.id != ctx.exercises.last?.id {
                            Divider().background(Theme.textSecondary.opacity(0.1))
                        }
                    }
                } else if !isLoadingContext {
                    Button {
                        showAddContext = true
                    } label: {
                        Label(item.workoutType == "run" ? "Run Details" : "Add Exercise Details", systemImage: item.workoutType == "run" ? "figure.run" : "plus.circle")
                            .font(Theme.Font.callout)
                            .foregroundStyle(Theme.accentSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, Theme.Spacing.xs)
                    }
                    .buttonStyle(.glass)
                    .tint(Theme.accent)
                }
            }
            .padding(Theme.Spacing.md)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
        }
    }

    // MARK: - Hero Header

    private var heroHeader: some View {
        GlassEffectContainer {
            HStack(alignment: .center, spacing: Theme.Spacing.md) {
                ZStack {
                    Circle()
                        .fill(accentColor.opacity(0.18))
                        .frame(width: 52, height: 52)
                    Image(systemName: typeIcon)
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(accentColor)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(formattedDate)
                        .font(Theme.Font.headline)
                        .foregroundStyle(Theme.textPrimary)
                    Text(formattedTime)
                        .font(Theme.Font.callout)
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
            }
            .padding(Theme.Spacing.md)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
        }
    }

    // MARK: - Run Stats

    @ViewBuilder
    private func runStatsSection(_ run: RunStats) -> some View {
        GlassEffectContainer {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                Text("RUN STATS")
                    .font(Theme.Font.micro)
                    .foregroundStyle(Theme.textSecondary)

                let grid: [(String, String, String)] = [
                    ("map", "Distance", prefs.displayDistance(run.distanceKm)),
                    ("clock", "Duration", durationText),
                    run.avgPaceSecPerKm.map { ("speedometer", "Avg Pace", prefs.displayPace($0)) } ?? ("speedometer", "Avg Pace", "--"),
                    run.avgHeartRate.map { ("heart.fill", "Avg HR", "\($0) bpm") } ?? ("heart.fill", "Avg HR", "--"),
                ]

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: Theme.Spacing.sm) {
                    ForEach(grid, id: \.1) { icon, label, value in
                        statTile(icon: icon, label: label, value: value)
                    }
                }
            }
            .padding(Theme.Spacing.md)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
        }
    }

    // MARK: - Lift Stats

    @ViewBuilder
    private func liftStatsSection(_ lift: LiftStats) -> some View {
        GlassEffectContainer {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                Text("WORKOUT STATS")
                    .font(Theme.Font.micro)
                    .foregroundStyle(Theme.textSecondary)

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: Theme.Spacing.sm) {
                    statTile(icon: "clock", label: "Duration", value: durationText)
                    statTile(icon: "list.bullet", label: "Exercises", value: "\(lift.exerciseCount)")
                    statTile(icon: "repeat", label: "Total Sets", value: "\(lift.totalSets)")
                    if let cal = item.caloriesBurned, cal > 0 {
                        statTile(icon: "flame.fill", label: "Calories", value: "\(Int(cal))")
                    }
                }
            }
            .padding(Theme.Spacing.md)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
        }
    }

    // MARK: - Notes

    @ViewBuilder
    private func notesSection(_ notes: String) -> some View {
        GlassEffectContainer {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text("NOTES")
                    .font(Theme.Font.micro)
                    .foregroundStyle(Theme.textSecondary)
                Text(notes)
                    .font(Theme.Font.callout)
                    .foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.Spacing.md)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
        }
    }

    // MARK: - Source Badge Row

    private var sourceBadgeRow: some View {
        HStack {
            Spacer()
            if item.isMerged {
                HStack(spacing: Theme.Spacing.xs) {
                    Image(systemName: "link").font(.system(size: 12))
                    Text("Atlas + Health")
                        .font(Theme.Font.caption)
                }
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.vertical, Theme.Spacing.xs)
                .background(Capsule().fill(Theme.accent.opacity(0.12)))
            } else {
                switch item.source {
                case .healthKit:
                    HStack(spacing: Theme.Spacing.xs) {
                        Image(systemName: "heart.fill").font(.system(size: 12))
                        Text("From Apple Health")
                            .font(Theme.Font.caption)
                    }
                    .foregroundStyle(Color(hex: "FF3B30"))
                    .padding(.horizontal, Theme.Spacing.md)
                    .padding(.vertical, Theme.Spacing.xs)
                    .background(Capsule().fill(Color(hex: "FF3B30").opacity(0.12)))

                case .atlas:
                    HStack(spacing: Theme.Spacing.xs) {
                        Image(systemName: "a.circle.fill").font(.system(size: 12))
                        Text("Logged in Atlas")
                            .font(Theme.Font.caption)
                    }
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, Theme.Spacing.md)
                    .padding(.vertical, Theme.Spacing.xs)
                    .background(
                        Capsule()
                            .fill(Theme.cardBackgroundElevated)
                            .overlay(Capsule().stroke(Color.white.opacity(0.2), lineWidth: 0.5))
                    )
                }
            }
            Spacer()
        }
    }

    // MARK: - Stat Tile

    @ViewBuilder
    private func statTile(icon: String, label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                Text(label)
                    .font(Theme.Font.micro)
                    .foregroundStyle(Theme.textSecondary)
            }
            Text(value)
                .font(Theme.Font.headline)
                .foregroundStyle(Theme.textPrimary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.Spacing.sm)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                .fill(Theme.textSecondary.opacity(0.06))
        )
    }

}

// MARK: - AtlasSetRow (Supabase decode)

private struct AtlasSetRow: Decodable {
    let exercise_id: UUID
    let set_number: Int
    let weight_lb: Double?
    let weight_kg: Double?
    let reps: Int?
    let is_warmup: Bool?
    let is_each_hand: Bool?
    let created_at: String?
    let exercises: ExerciseInfo

    struct ExerciseInfo: Decodable {
        let name: String
        let muscle_group: String?
        let category: String?
    }
}

private struct RunGoalRow: Decodable {
    let id: UUID
    let goal_type: String
    let target_distance_km: Double?
    let target_duration_seconds: Int?
    let target_pace_sec_per_km: Int?
    let pace_basis: String?
    let pace_basis_value: Double?
}

private struct RunGoalLegacyRow: Decodable {
    let id: UUID
    let goal_type: String
    let target_distance_km: Double?
    let target_duration_seconds: Int?
    let target_pace_sec_per_km: Int?
}

private struct LiftGoalRow: Decodable {
    let exercise_id: UUID
    let target_weight_lb: Double
    let target_reps: Int
    let started_at: String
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
            } else {
                ZStack {
                    Theme.background.ignoresSafeArea()
                    ProgressView()
                        .tint(Theme.accent)
                }
            }
        }
        .task {
            await resolveAtlasWorkoutId()
        }
    }

    // Find existing Atlas workout linked to this HK id, or create one.
    private func resolveAtlasWorkoutId() async {
        let hkIdStr = hkWorkout.id.uuidString
        AppLogger.data.debug("[ManualContext] Resolving Atlas workout for HK id=\(hkIdStr)")

        struct WorkoutIdRow: Decodable { let id: UUID }
        struct WorkoutInsert: Encodable {
            let id: UUID
            let user_id: String
            let workout_type: String
            let workout_subtype: String?
            let title: String?
            let started_at: Date
            let ended_at: Date
            let duration_seconds: Int
            let apple_health_id: String
            let calories_burned: Double?
        }

        let client = SupabaseService.shared.client
        let userIdStr = userId.atlasId

        // 1. Check for existing Atlas workout with this apple_health_id
        if let existing = try? await client
            .from("workouts")
            .select("id")
            .eq("apple_health_id", value: hkIdStr)
            .eq("user_id", value: userIdStr)
            .limit(1)
            .execute()
            .value as [WorkoutIdRow],
           let first = existing.first {
            AppLogger.data.debug("[ManualContext] Found existing Atlas workout id=\(first.id)")
            let l = WorkoutLoggerService(
                name: hkWorkout.title,
                workoutType: hkWorkout.workoutType,
                workoutSubtype: hkWorkout.workoutSubtype,
                templateId: nil,
                attachToWorkoutId: first.id
            )
            logger = l
            return
        }

        // 2. Create a new Atlas workout linked to this HK workout
        let newId = UUID()
        let endedAt = hkWorkout.endedAt ?? hkWorkout.startedAt.addingTimeInterval(Double(hkWorkout.durationSeconds ?? 0))
        let row = WorkoutInsert(
            id: newId,
            user_id: userIdStr,
            workout_type: hkWorkout.workoutType,
            workout_subtype: hkWorkout.workoutSubtype,
            title: hkWorkout.title as String?,
            started_at: hkWorkout.startedAt,
            ended_at: endedAt,
            duration_seconds: hkWorkout.durationSeconds ?? 0,
            apple_health_id: hkIdStr,
            calories_burned: hkWorkout.caloriesBurned
        )
        do {
            try await client.from("workouts").insert(row).execute()
            AppLogger.data.info("[ManualContext] Created Atlas workout id=\(newId) linked to HK id=\(hkIdStr)")
        } catch {
            AppLogger.data.error("[ManualContext] Failed to create linked workout: \(error). Will create fresh.")
        }

        let l = WorkoutLoggerService(
            name: hkWorkout.title,
            workoutType: hkWorkout.workoutType,
            workoutSubtype: hkWorkout.workoutSubtype,
            templateId: nil,
            attachToWorkoutId: newId
        )
        logger = l
    }
}

private struct LiftGoalDetailSheet: View {
    let comparison: LiftGoalComparison
    let workoutSets: [AtlasSetRow]

    @Environment(\.dismiss) private var dismiss
    @Environment(UserPreferences.self) private var prefs

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.Spacing.md) {
                    GlassEffectContainer {
                        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                            Text(comparison.exerciseName)
                                .font(Theme.Font.title2)
                                .foregroundStyle(Theme.textPrimary)

                            HStack(spacing: Theme.Spacing.lg) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Current")
                                        .font(Theme.Font.micro)
                                        .foregroundStyle(Theme.textSecondary)
                                    Text(comparison.actualText)
                                        .font(Theme.Font.rounded(22, weight: .bold))
                                        .foregroundStyle(comparison.achieved ? Color(hex: "30D158") : Theme.accentLifting)
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Goal")
                                        .font(Theme.Font.micro)
                                        .foregroundStyle(Theme.textSecondary)
                                    Text(comparison.goalText)
                                        .font(Theme.Font.rounded(22, weight: .bold))
                                        .foregroundStyle(Theme.textSecondary)
                                }
                            }

                            Text(comparison.statusText)
                                .font(Theme.Font.callout)
                                .foregroundStyle(comparison.achieved ? Color(hex: "30D158") : Theme.textSecondary)
                        }
                        .padding(Theme.Spacing.md)
                        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
                    }

                    GlassEffectContainer {
                        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                            Text("SETS IN THIS WORKOUT")
                                .font(Theme.Font.micro)
                                .foregroundStyle(Theme.textSecondary)

                            if workoutSets.isEmpty {
                                Text("No set details found for this exercise in this workout.")
                                    .font(Theme.Font.callout)
                                    .foregroundStyle(Theme.textSecondary)
                            } else {
                                ForEach(Array(workoutSets.sorted(by: { $0.set_number < $1.set_number }).enumerated()), id: \.offset) { _, row in
                                    HStack(spacing: Theme.Spacing.xs) {
                                        Text("S\(row.set_number)")
                                            .font(Theme.Font.callout)
                                            .foregroundStyle(Theme.textSecondary)
                                            .frame(width: 28, alignment: .leading)

                                        if row.is_warmup == true {
                                            Text("Warmup")
                                                .font(Theme.Font.micro)
                                                .foregroundStyle(Theme.textSecondary)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 3)
                                                .background(
                                                    Capsule().fill(Color.white.opacity(0.08))
                                                )
                                        }

                                        Spacer()

                                        if let lb = row.weight_lb {
                                            Text("\(prefs.displayWeight(lb))\(row.is_each_hand == true ? " each" : "")")
                                                .font(Theme.Font.callout)
                                                .foregroundStyle(Theme.textPrimary)
                                        } else if let kg = row.weight_kg {
                                            Text("\(prefs.displayWeight(kg * WeightConversion.lbPerKg))\(row.is_each_hand == true ? " each" : "")")
                                                .font(Theme.Font.callout)
                                                .foregroundStyle(Theme.textPrimary)
                                        } else {
                                            Text("BW")
                                                .font(Theme.Font.callout)
                                                .foregroundStyle(Theme.textPrimary)
                                        }

                                        if let reps = row.reps {
                                            Text("× \(reps)")
                                                .font(Theme.Font.callout)
                                                .foregroundStyle(Theme.textSecondary)
                                        }
                                    }
                                    .padding(.vertical, 2)
                                }
                            }
                        }
                        .padding(Theme.Spacing.md)
                        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
                    }
                }
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.top, Theme.Spacing.md)
                .padding(.bottom, Theme.Spacing.xxl)
            }
            .atlasBackground()
            .navigationTitle("Goal Check")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .tint(Theme.accent)
                }
            }
        }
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
        case .none: return "No Tag"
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
    let onSave: (String?, String?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedTag: RunWorkoutTag = .none
    @State private var notes: String = ""

    init(
        item: WorkoutFeedItem,
        initialSubtype: String?,
        initialNotes: String,
        onSave: @escaping (String?, String?) -> Void
    ) {
        self.item = item
        self.initialSubtype = initialSubtype
        self.initialNotes = initialNotes
        self.onSave = onSave
        self._selectedTag = State(initialValue: initialSubtype.flatMap { RunWorkoutTag.fromSubtype($0) } ?? .none)
        self._notes = State(initialValue: initialNotes)
    }

    private var runDateText: String {
        let f = DateFormatter.cached("EEEE, MMM d")
        return f.string(from: item.startedAt)
    }

    private var runTimeText: String {
        let f = DateFormatter.cached("h:mm a")
        return f.string(from: item.startedAt)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                    GlassEffectContainer {
                        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                            Text("Run completed")
                                .font(Theme.Font.rounded(22, weight: .bold))
                                .foregroundStyle(Theme.textPrimary)
                            Text("\(runDateText) · \(runTimeText)")
                                .font(Theme.Font.callout)
                                .foregroundStyle(Theme.textSecondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(Theme.Spacing.md)
                        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
                    }

                    GlassEffectContainer {
                        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                            Text("Tag this run")
                                .font(Theme.Font.rounded(16, weight: .semibold))
                                .foregroundStyle(Theme.textPrimary)

                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 8)], spacing: 8) {
                                ForEach(RunWorkoutTag.allCases) { tag in
                                    Button {
                                        selectedTag = tag
                                    } label: {
                                        Text(tag.title)
                                            .font(Theme.Font.caption)
                                            .foregroundStyle(selectedTag == tag ? Theme.textPrimary : Theme.textSecondary)
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 8)
                                            .background(
                                                RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                                                    .fill(selectedTag == tag ? Theme.accentRunning.opacity(0.25) : Theme.cardBackgroundElevated)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .padding(Theme.Spacing.md)
                        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
                    }

                    GlassEffectContainer {
                        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                            Text("Notes (optional)")
                                .font(Theme.Font.rounded(16, weight: .semibold))
                                .foregroundStyle(Theme.textPrimary)

                            TextField("How did this run feel?", text: $notes, axis: .vertical)
                                .lineLimit(4, reservesSpace: true)
                                .font(Theme.Font.callout)
                                .foregroundStyle(Theme.textPrimary)
                                .padding(Theme.Spacing.sm)
                                .background(
                                    RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                                        .fill(Theme.cardBackgroundElevated)
                                )
                        }
                        .padding(Theme.Spacing.md)
                        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
                    }

                    Button {
                        let subtype = selectedTag.rawValue
                        onSave(subtype, notes)
                        dismiss()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 14, weight: .semibold))
                            Text("Save Run Details")
                                .font(Theme.Font.rounded(16, weight: .bold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                    }
                    .buttonStyle(.glass)
                    .tint(Theme.accentRunning)
                }
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.top, Theme.Spacing.md)
                .padding(.bottom, Theme.Spacing.xxl)
            }
            .atlasBackground()
            .navigationTitle("Run Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                        .tint(Theme.accentRunning)
                }
            }
        }
    }
}

// MARK: - AtlasWorkoutBreakdown

private struct AtlasWorkoutBreakdown: View {
    let item: WorkoutFeedItem
    let setRows: [AtlasSetRow]
    let durationText: String
    var accent: Color = Theme.accent
    var avgHROverride: Int? = nil
    var liftGoalsByExercise: [UUID: LiftGoalSnapshot] = [:]
    var onTapExerciseProgress: ((UUID) -> Void)? = nil
    @Environment(UserPreferences.self) private var prefs

    private var groupedByExercise: [(id: UUID, name: String, muscle: String?, category: String?, sets: [AtlasSetRow])] {
        var order: [UUID] = []
        var map: [UUID: [AtlasSetRow]] = [:]
        for row in setRows {
            if map[row.exercise_id] == nil {
                order.append(row.exercise_id)
            }
            map[row.exercise_id, default: []].append(row)
        }
        return order.compactMap { id in
            guard let sets = map[id], let first = sets.first else { return nil }
            return (
                id: id,
                name: first.exercises.name,
                muscle: first.exercises.muscle_group,
                category: first.exercises.category,
                sets: sets.sorted { $0.set_number < $1.set_number }
            )
        }
    }

    private var totalVolumeLb: Double {
        setRows.reduce(0.0) { acc, row in
            guard let r = row.reps else { return acc }
            let base: Double
            if let lb = row.weight_lb {
                base = lb
            } else if let kg = row.weight_kg {
                base = kg * WeightConversion.lbPerKg
            } else {
                return acc
            }
            let effective = (row.is_each_hand ?? false) ? (base * 2.0) : base
            return acc + effective * Double(r)
        }
    }

    private var totalSets: Int { setRows.count }
    private var totalExercises: Int { groupedByExercise.count }

    private var formattedVolume: String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        let converted = prefs.weightUnit == "kg" ? totalVolumeLb * WeightConversion.kgPerLb : totalVolumeLb
        return (formatter.string(from: NSNumber(value: converted)) ?? "\(Int(converted))") + " \(prefs.weightUnit)"
    }

    var body: some View {
        VStack(spacing: Theme.Spacing.md) {
            // Stats row
            statsRow

            // Exercise cards
            if groupedByExercise.isEmpty {
                GlassEffectContainer {
                    VStack(spacing: Theme.Spacing.xs) {
                        Image(systemName: "dumbbell")
                            .font(.system(size: 28, weight: .light))
                            .foregroundStyle(Theme.textSecondary)
                        Text("No sets logged")
                            .font(Theme.Font.callout)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(Theme.Spacing.lg)
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
                }
            } else {
                ForEach(groupedByExercise, id: \.id) { group in
                    exerciseCard(group: group)
                }
            }
        }
    }

    // Only show tiles that actually have data — no broken "--" placeholders.
    private var statTiles: [(icon: String, label: String, value: String)] {
        let out: [(String, String, String?)] = [
            ("clock", "Duration", durationText == "--" ? nil : durationText),
            ("scalemass.fill", "Volume", totalVolumeLb > 0 ? formattedVolume : nil),
            ("repeat", "Sets", totalSets > 0 ? "\(totalSets)" : nil),
            ("list.bullet", "Exercises", totalExercises > 0 ? "\(totalExercises)" : nil),
            ("flame.fill", "Calories", item.caloriesBurned.flatMap { $0 > 0 ? "\(Int($0)) cal" : nil }),
            ("heart.fill", "Avg HR", (item.runStats?.avgHeartRate ?? avgHROverride).map { "\($0) bpm" })
        ]
        return out.compactMap { t in t.2.map { (t.0, t.1, $0) } }
    }

    @ViewBuilder
    private var statsRow: some View {
        GlassEffectContainer {
            LazyVGrid(
                columns: [GridItem(.flexible()), GridItem(.flexible())],
                spacing: 10
            ) {
                ForEach(Array(statTiles.enumerated()), id: \.offset) { _, t in
                    miniStatTile(icon: t.icon, label: t.label, value: t.value)
                }
            }
            .padding(Theme.Spacing.md)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
        }
    }

    @ViewBuilder
    private func miniStatTile(icon: String, label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(Theme.Font.micro)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accent)
                Text(value)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(accent.opacity(0.10))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(accent.opacity(0.18), lineWidth: 0.5))
        )
    }

    @ViewBuilder
    private func exerciseCard(
        group: (id: UUID, name: String, muscle: String?, category: String?, sets: [AtlasSetRow])
    ) -> some View {
        let exerciseVolume = group.sets.reduce(0.0) { acc, row in
            guard let r = row.reps else { return acc }
            let base: Double
            if let lb = row.weight_lb {
                base = lb
            } else if let kg = row.weight_kg {
                base = kg * WeightConversion.lbPerKg
            } else {
                return acc
            }
            let effective = (row.is_each_hand ?? false) ? (base * 2.0) : base
            return acc + effective * Double(r)
        }
        let bestWorkoutWeightLb = group.sets.compactMap { row -> Double? in
            if let lb = row.weight_lb { return lb }
            if let kg = row.weight_kg { return kg * WeightConversion.lbPerKg }
            return nil
        }.max() ?? 0
        let goalSnapshot = liftGoalsByExercise[group.id]
        let progressFraction: Double? = {
            guard let goal = goalSnapshot?.targetWeightLb, goal > 0, bestWorkoutWeightLb > 0 else { return nil }
            return min(max(bestWorkoutWeightLb / goal, 0), 1)
        }()

        GlassEffectContainer {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                // Exercise header
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.name)
                        .font(Theme.Font.headline)
                        .foregroundStyle(Theme.textPrimary)

                    let subtitleParts = [group.muscle, group.category].compactMap { $0 }.filter { !$0.isEmpty }
                    if !subtitleParts.isEmpty {
                        Text(subtitleParts.joined(separator: " · "))
                            .font(Theme.Font.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }

                Divider()
                    .background(Theme.textSecondary.opacity(0.12))

                // Sets
                ForEach(Array(group.sets.enumerated()), id: \.offset) { _, row in
                    let isWarmup = row.is_warmup ?? false
                    HStack(spacing: Theme.Spacing.xs) {
                        Text(isWarmup ? "(W)" : "S\(row.set_number)")
                            .font(Theme.Font.micro)
                            .foregroundStyle(isWarmup ? Theme.textSecondary.opacity(0.6) : Theme.textSecondary)
                            .frame(width: 28, alignment: .leading)

                        if let weightLb = row.weight_lb, let reps = row.reps {
                            Text("\(prefs.displayWeight(weightLb))\(row.is_each_hand == true ? " each" : "") × \(reps) reps")
                                .font(Theme.Font.callout)
                                .foregroundStyle(isWarmup ? Theme.textSecondary.opacity(0.7) : Theme.textPrimary)
                        } else if let reps = row.reps {
                            Text("BW × \(reps) reps")
                                .font(Theme.Font.callout)
                                .foregroundStyle(isWarmup ? Theme.textSecondary.opacity(0.7) : Theme.textPrimary)
                        } else {
                            Text("—")
                                .font(Theme.Font.callout)
                                .foregroundStyle(Theme.textSecondary)
                        }

                        Spacer()
                    }
                }

                // Volume subtotal
                if exerciseVolume > 0 {
                    Divider()
                        .background(Theme.textSecondary.opacity(0.08))

                    let volFormatter: NumberFormatter = {
                        let f = NumberFormatter()
                        f.numberStyle = .decimal
                        f.maximumFractionDigits = 0
                        return f
                    }()
                    let converted = prefs.weightUnit == "kg" ? exerciseVolume * WeightConversion.kgPerLb : exerciseVolume
                    let volStr = (volFormatter.string(from: NSNumber(value: converted)) ?? "\(Int(converted))") + " \(prefs.weightUnit)"

                    HStack(spacing: Theme.Spacing.xs) {
                        Spacer()
                        Text("Vol: \(volStr)")
                            .font(Theme.Font.caption)
                            .foregroundStyle(Theme.accentLifting)
                        let hasGoal = progressFraction != nil
                        let displayFraction = max(0.04, progressFraction ?? 0.04)

                        Button {
                            onTapExerciseProgress?(group.id)
                        } label: {
                            HStack(spacing: 6) {
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(Color.white.opacity(0.12))
                                        .frame(width: 68, height: 6)
                                    Capsule()
                                        .fill(hasGoal ? (displayFraction >= 1 ? Color(hex: "30D158") : Theme.accentLifting) : Theme.textSecondary.opacity(0.45))
                                        .frame(width: max(8, 68 * displayFraction), height: 6)
                                }
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(Theme.textSecondary.opacity(0.8))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color(hex: "2C2C2E"))
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Open \(group.name) progress")
                    }
                }
            }
            .padding(Theme.Spacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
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

    var rawGrade: String { grade.components(separatedBy: " · ").first ?? grade }
    var routeColor: String? {
        let parts = grade.components(separatedBy: " · ")
        return parts.count > 1 ? parts[1] : nil
    }
}

// MARK: - ClimbingBreakdown (History detail for rock climbing sessions)

private struct ClimbingBreakdown: View {
    let item: WorkoutFeedItem
    let climbs: [ClimbLogRow]
    let durationText: String
    var accent: Color = Theme.accent
    var avgHROverride: Int? = nil

    private var sends: Int { climbs.filter { $0.result != "project" }.count }

    private var topGrade: String? {
        let done = climbs.filter { $0.result != "project" }
        guard let first = done.first else { return nil }
        let system = ClimbingGradeSystem(rawValue: first.grade_system) ?? .vScale
        let grades = system.grades
        return done.sorted {
            (grades.firstIndex(of: $0.rawGrade) ?? -1) > (grades.firstIndex(of: $1.rawGrade) ?? -1)
        }.first?.rawGrade
    }

    private var statTiles: [(icon: String, label: String, value: String)] {
        let out: [(String, String, String?)] = [
            ("clock", "Duration", durationText == "--" ? nil : durationText),
            ("figure.climbing", "Climbs", climbs.isEmpty ? nil : "\(climbs.count)"),
            ("checkmark.circle.fill", "Sends", climbs.isEmpty ? nil : "\(sends)"),
            ("crown.fill", "Top Grade", topGrade),
            ("flame.fill", "Calories", item.caloriesBurned.flatMap { $0 > 0 ? "\(Int($0)) cal" : nil }),
            ("heart.fill", "Avg HR", (item.runStats?.avgHeartRate ?? avgHROverride).map { "\($0) bpm" })
        ]
        return out.compactMap { t in t.2.map { (t.0, t.1, $0) } }
    }

    var body: some View {
        VStack(spacing: Theme.Spacing.md) {
            // Stats
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                ForEach(Array(statTiles.enumerated()), id: \.offset) { _, t in
                    statTile(icon: t.icon, label: t.label, value: t.value)
                }
            }
            .padding(Theme.Spacing.md)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))

            // Climbs list
            if climbs.isEmpty {
                VStack(spacing: Theme.Spacing.xs) {
                    Image(systemName: "figure.climbing")
                        .font(.system(size: 28, weight: .light))
                        .foregroundStyle(Theme.textSecondary)
                    Text("No climbs logged")
                        .font(Theme.Font.callout)
                        .foregroundStyle(Theme.textSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(Theme.Spacing.lg)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("ALL CLIMBS (\(climbs.count))")
                        .font(Theme.Font.rounded(12, weight: .bold))
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.horizontal, 4)
                    VStack(spacing: 6) {
                        ForEach(climbs) { climb in climbRow(climb) }
                    }
                }
            }
        }
    }

    private func statTile(icon: String, label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(Theme.Font.micro).foregroundStyle(Theme.textSecondary).lineLimit(1)
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 11, weight: .semibold)).foregroundStyle(accent)
                Text(value).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.textPrimary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(accent.opacity(0.10))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(accent.opacity(0.18), lineWidth: 0.5))
        )
    }

    private func climbRow(_ climb: ClimbLogRow) -> some View {
        HStack(spacing: 12) {
            Image(systemName: resultIcon(climb.result))
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(resultColor(climb.result))
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(climb.rawGrade)
                    .font(Theme.Font.rounded(16, weight: .bold))
                    .foregroundStyle(climb.routeColor.map(climbColor) ?? Theme.textPrimary)
                Text("\(climb.attempts) attempt\(climb.attempts == 1 ? "" : "s") · \(climb.result.capitalized)")
                    .font(Theme.Font.micro)
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            if let rc = climb.routeColor {
                Circle().fill(climbColor(rc)).frame(width: 14, height: 14)
                    .overlay(Circle().stroke(.white.opacity(0.3), lineWidth: 1))
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func resultIcon(_ r: String) -> String {
        switch r {
        case "project": return "xmark.circle"
        case "flash":   return "bolt.circle.fill"
        default:        return "checkmark.circle.fill"
        }
    }
    private func resultColor(_ r: String) -> Color {
        switch r {
        case "project": return Theme.readinessRed
        case "flash":   return accent
        default:        return Theme.readinessGreen
        }
    }
    private func climbColor(_ name: String) -> Color {
        switch name.lowercased() {
        case "white":  return .white
        case "yellow": return .yellow
        case "orange": return .orange
        case "green":  return .green
        case "blue":   return Color(red: 0.2, green: 0.5, blue: 1.0)
        case "red":    return .red
        case "purple": return .purple
        case "brown":  return Color(red: 0.6, green: 0.35, blue: 0.15)
        case "black":  return Color(white: 0.5)
        case "pink":   return .pink
        default:       return Color(white: 0.6)   // neutral, never brown
        }
    }
}
