import SwiftUI
import Supabase
import AppIntents

// MARK: - Session accent colors (Dynamic Island palette)
private let sessionGreen  = Color(hex: "30D158")   // exercise names, weight values, Add Set +
private let sessionYellow = Color(hex: "FFD60A")   // last session values, reps, finish button

// MARK: - ActiveWorkoutView
// Full-screen session. Presented via .fullScreenCover.

struct ActiveWorkoutView: View {

    @Bindable var logger: WorkoutLoggerService
    let userId: UUID
    let onFinished: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(UserPreferences.self) private var prefs
    @Environment(WorkoutSessionManager.self) private var sessionManager

    @State private var currentIndex: Int = 0
    @State private var showExercisePicker = false
    @State private var showSummary = false
    @State private var showDiscardAlert = false
    @State private var showExerciseList = false
    @State private var showAddSet = false
    @State private var showNoteInput = false
    @State private var showMinimizeActionSheet = false

    private var currentExercise: LoggedExercise? {
        guard !logger.exercises.isEmpty, currentIndex < logger.exercises.count else { return nil }
        return logger.exercises[currentIndex]
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                if logger.exercises.isEmpty {
                    emptyState
                } else {
                    VStack(spacing: 0) {
                        // ── Main content (TabView for swipe) ─────────────
                        TabView(selection: $currentIndex) {
                            ForEach(Array(logger.exercises.enumerated()), id: \.element.id) { idx, loggedEx in
                                ExercisePage(
                                    loggedEx: loggedEx,
                                    userId: userId,
                                    logger: logger,
                                    onAddNote: { showNoteInput = true },
                                    onShowExercises: { showExerciseList = true }
                                )
                                .tag(idx)
                            }
                        }
                        .tabViewStyle(.page(indexDisplayMode: .never))
                        .onChange(of: currentIndex) { _, new in logger.currentExerciseIndex = new }

                        // ── Bottom nav: prev | ADD SET | next ─────────────
                        bottomNav
                    }
                }

                // ── Custom header overlay (X | dots | Finish) ────────────
                VStack {
                    sessionHeader
                    Spacer()
                }
            }
            .interactiveDismissDisabled(true)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbarContent }
            // Exercise picker
            .sheet(isPresented: $showExercisePicker) {
                ExercisePicker(
                    userId: userId,
                    alreadyAddedIds: Set(logger.exercises.map(\.exercise.id))
                ) { exercise in
                    Task {
                        await logger.addExercise(exercise, userId: userId)
                        currentIndex = logger.exercises.count - 1
                    }
                }
                .presentationBackground(Color.black)
            }
            // Exercise list overview
            .sheet(isPresented: $showExerciseList) {
                ExerciseListSheet(
                    logger: logger,
                    currentIndex: $currentIndex,
                    userId: userId,
                    onDismiss: { showExerciseList = false }
                )
                .presentationDetents([.medium, .large])
                .presentationBackground(Theme.background)
            }
            // Add set sheet
            .sheet(isPresented: $showAddSet) {
                if let ex = currentExercise {
                    AddSetSheet(loggedEx: ex, userId: userId, logger: logger)
                        .presentationDetents([.height(520), .large])
                        .presentationDragIndicator(.visible)
                        .presentationBackground(Color(hex: "1C1C1E"))
                }
            }
            // Note input sheet
            .sheet(isPresented: $showNoteInput) {
                if let ex = currentExercise {
                    NoteInputSheet(
                        loggedEx: ex,
                        userId: userId,
                        logger: logger
                    )
                    .presentationDetents([.height(300)])
                    .presentationDragIndicator(.visible)
                    .presentationBackground(Color(hex: "1C1C1E"))
                }
            }
            // Summary
            .fullScreenCover(isPresented: $showSummary) {
                WorkoutSummaryView(logger: logger, userId: userId) {
                    showSummary = false
                    onFinished()
                }
                .presentationBackground(Theme.background)
            }
            .alert("Discard Workout?", isPresented: $showDiscardAlert) {
                Button("Discard", role: .destructive) {
                    onFinished()
                }
                Button("Keep Going", role: .cancel) {}
            } message: {
                Text("Your workout progress will be lost.")
            }
        }
        // Custom top-left anchored popup (replaces confirmationDialog)
        .overlay(alignment: .topLeading) {
            if showMinimizeActionSheet {
                minimizePopup
                    .padding(.leading, 12)
                    .padding(.top, 56) // clears custom header overlay
                    .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .topLeading)))
            }
        }
        .animation(.spring(duration: 0.22), value: showMinimizeActionSheet)
        .templateExerciseUpdatePrompt(logger: logger, userId: userId)
        .userActivity("com.bhagyesh.Atlas.activeWorkout", isActive: true) { activity in
            activity.appEntityIdentifier = EntityIdentifier(
                for: WorkoutEntity.self,
                identifier: logger.entityIdentifier
            )
        }
    }

    // MARK: - Toolbar (cleared — header is custom overlay)

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .principal) { EmptyView() }
    }

    // MARK: - Session Header (X | dots | Finish)

    private var sessionHeader: some View {
        ZStack {
            // Pagination dots — absolutely centred
            HStack(spacing: 6) {
                ForEach(0..<logger.exercises.count, id: \.self) { idx in
                    Circle()
                        .fill(idx == currentIndex ? sessionGreen : Theme.textSecondary.opacity(0.3))
                        .frame(width: idx == currentIndex ? 8 : 6, height: idx == currentIndex ? 8 : 6)
                        .animation(.easeInOut(duration: 0.2), value: currentIndex)
                        .accessibilityHidden(true)
                }
            }

            // X (left) and Finish (right) pinned to edges
            HStack {
                Button {
                    showMinimizeActionSheet = true
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                        .padding(10)
                        .background(Color.white.opacity(0.1), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Minimize workout")
                .accessibilityHint("Shows options to continue in the background or discard")

                Spacer()

                Button {
                    Haptics.medium()
                    Task {
                        if let workoutId = try? await logger.saveWorkout(userId: userId) {
                            Task { await logger.scorecardService.calculate(for: logger, workoutId: workoutId, userId: userId) }
                            Task { await logger.scorecardService.fetchCoachingInsights(for: logger, userId: userId) }
                        }
                        showSummary = true
                    }
                } label: {
                    Text("Finish")
                        .font(Theme.Font.rounded(15, weight: .semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(sessionYellow))
                }
                .buttonStyle(.plain)
                .accessibilityHint("Saves the workout and shows its summary")
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .background(
            LinearGradient(colors: [Color.black, Color.black.opacity(0)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        )
    }

    // MARK: - Minimize Popup (top-left anchored)

    private var minimizePopup: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Workout in Progress")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.55))
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 8)

            Divider().background(.white.opacity(0.12))

            Button {
                showMinimizeActionSheet = false
                sessionManager.minimise()
            } label: {
                Text("Continue in Background")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Divider().background(.white.opacity(0.12))

            Button {
                showMinimizeActionSheet = false
                showDiscardAlert = true
            } label: {
                Text("Discard Workout")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color(hex: "FF453A"))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(.white.opacity(0.08), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.45), radius: 16, y: 4)
        .frame(width: 230)
        // Tap outside to dismiss
        .background(
            Color.clear
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { showMinimizeActionSheet = false }
                .allowsHitTesting(showMinimizeActionSheet)
        )
    }

    // MARK: - Bottom Nav — prev | ADD SET (large) | next

    private let navDarkGray = Color(hex: "2C2C2E")

    private var bottomNav: some View {
        VStack(spacing: 0) {
            // ── Large Add Set button ──────────────────────────────────────
            Button {
                showAddSet = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "plus")
                        .font(.system(size: 16, weight: .bold))
                    Text("Add Set")
                        .font(.system(size: 17, weight: .semibold))
                }
                .foregroundStyle(.black)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(sessionGreen, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.top, Theme.Spacing.sm)

            // ── Prev / Next arrows ────────────────────────────────────────
            HStack(spacing: Theme.Spacing.md) {
                Button {
                    withAnimation { currentIndex = max(0, currentIndex - 1) }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(currentIndex > 0 ? Color.white : Theme.textSecondary.opacity(0.3))
                        .frame(width: 44, height: 44)
                        .background(navDarkGray, in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(currentIndex <= 0)
                .accessibilityLabel("Previous exercise")

                Spacer()

                // Exercise counter label
                if logger.exercises.count > 1 {
                    Text("\(currentIndex + 1) of \(logger.exercises.count)")
                        .font(.system(size: 13, weight: .medium).monospacedDigit())
                        .foregroundStyle(Theme.textSecondary)
                }

                Spacer()

                Button {
                    withAnimation { currentIndex = min(logger.exercises.count - 1, currentIndex + 1) }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(currentIndex < logger.exercises.count - 1 ? Color.white : Theme.textSecondary.opacity(0.3))
                        .frame(width: 44, height: 44)
                        .background(navDarkGray, in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(currentIndex >= logger.exercises.count - 1)
                .accessibilityLabel("Next exercise")
            }
            .padding(.horizontal, Theme.Spacing.xl)
            .padding(.vertical, Theme.Spacing.sm)
            .padding(.bottom, Theme.Spacing.xs)
        }
        .background(Color.black)
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: Theme.Spacing.md) {
            Spacer()
            Image(systemName: "dumbbell")
                .font(.system(size: 48, weight: .light))
                .foregroundStyle(Theme.textSecondary)
            Text("No exercises yet")
                .font(Theme.Font.title2)
                .foregroundStyle(Theme.textPrimary)
            Text("Tap \"Add\" below to add your first exercise.")
                .font(Theme.Font.callout)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
            Button {
                showExercisePicker = true
            } label: {
                Label("Add Exercise", systemImage: "plus.circle")
                    .font(Theme.Font.headline)
                    .foregroundStyle(sessionGreen)
                    .padding(.horizontal, Theme.Spacing.lg)
                    .padding(.vertical, Theme.Spacing.sm)
            }
            .buttonStyle(.glass)
            .tint(sessionGreen)
            .padding(.top, Theme.Spacing.sm)
            Spacer()
        }
        .padding(.horizontal, Theme.Spacing.xl)
    }
}

// MARK: - ExerciseListSheet

private struct ExerciseListSheet: View {
    @Bindable var logger: WorkoutLoggerService
    @Binding var currentIndex: Int
    let userId: UUID
    let onDismiss: () -> Void

    @State private var exerciseToDelete: LoggedExercise? = nil
    @State private var showTemplateRemoveAlert = false
    @State private var showExercisePicker = false

    var body: some View {
        NavigationStack {
            List {
                ForEach(Array(logger.exercises.enumerated()), id: \.element.id) { idx, ex in
                    Button {
                        currentIndex = min(idx, logger.exercises.count - 1)
                        onDismiss()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(ex.exercise.name)
                                    .font(Theme.Font.headline)
                                    .foregroundStyle(idx == currentIndex ? sessionGreen : Theme.textPrimary)
                                Text(ex.exercise.muscleGroupDisplay)
                                    .font(Theme.Font.caption)
                                    .foregroundStyle(Theme.textSecondary)
                                Text("\(ex.sets.filter(\.hasData).count) set\(ex.sets.filter(\.hasData).count == 1 ? "" : "s") logged")
                                    .font(Theme.Font.micro)
                                    .foregroundStyle(Theme.textSecondary.opacity(0.7))
                            }
                            Spacer()
                            if idx == currentIndex {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(sessionGreen)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.clear)
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) {
                            exerciseToDelete = ex
                            if logger.templateId != nil {
                                showTemplateRemoveAlert = true
                            } else {
                                deleteFromSession(ex)
                            }
                        } label: {
                            Label("Remove", systemImage: "minus.circle")
                        }
                        .tint(Color(hex: "FF3B30"))
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .atlasBackground()
            .navigationTitle("Exercises")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { onDismiss() }.tint(sessionGreen)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showExercisePicker = true
                    } label: {
                        Label("Add", systemImage: "plus")
                    }
                    .tint(sessionGreen)
                }
            }
            .sheet(isPresented: $showExercisePicker) {
                ExercisePicker(
                    userId: userId,
                    alreadyAddedIds: Set(logger.exercises.map(\.exercise.id))
                ) { exercise in
                    Task {
                        await logger.addExercise(exercise, userId: userId)
                        currentIndex = logger.exercises.count - 1
                    }
                }
                .presentationBackground(Color.black)
            }
            .alert("Remove from template too?", isPresented: $showTemplateRemoveAlert) {
                Button("Session only", role: .cancel) {
                    if let ex = exerciseToDelete { deleteFromSession(ex) }
                    exerciseToDelete = nil
                }
                Button("Session & Template", role: .destructive) {
                    if let ex = exerciseToDelete {
                        deleteFromSession(ex)
                        if let tid = logger.templateId {
                            Task { await removeFromTemplate(exerciseId: ex.exercise.id, templateId: tid) }
                        }
                    }
                    exerciseToDelete = nil
                }
            } message: {
                Text("Do you want to also remove \"\(exerciseToDelete?.exercise.name ?? "this exercise")\" from the template?")
            }
        }
        .templateExerciseUpdatePrompt(logger: logger, userId: userId)
    }

    private func deleteFromSession(_ ex: LoggedExercise) {
        let wasCurrentOrLater = logger.exercises.firstIndex(where: { $0.id == ex.id }).map { $0 <= currentIndex } ?? false
        logger.removeExercise(id: ex.id)
        if wasCurrentOrLater && currentIndex > 0 { currentIndex -= 1 }
        currentIndex = min(currentIndex, max(0, logger.exercises.count - 1))
    }

    private func removeFromTemplate(exerciseId: UUID, templateId: UUID) async {
        _ = try? await SupabaseService.shared.client
            .from("template_exercises")
            .delete()
            .eq("template_id", value: templateId.uuidString)
            .eq("exercise_id", value: exerciseId.uuidString)
            .execute()
    }
}

// MARK: - ExercisePage
// Fix 2: Exercise name is TOP, then Last Session, then Notes (only if exists), then Sets.

private struct ExercisePage: View {

    @Environment(UserPreferences.self) private var prefs
    @Bindable var loggedEx: LoggedExercise
    let userId: UUID
    let logger: WorkoutLoggerService
    let onAddNote: () -> Void
    let onShowExercises: () -> Void

    @State private var savedNote: String? = nil
    @State private var noteLoaded = false
    // On-demand AI insight
    @State private var aiInsight: String? = nil
    @State private var aiInsightDate: Date? = nil
    @State private var isLoadingInsight = false

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.Spacing.md) {
                Spacer().frame(height: 56) // clear custom header overlay

                // ── Exercise name — very top, large and prominent ────────
                VStack(spacing: 6) {
                    Text(loggedEx.exercise.name)
                        .font(Theme.Font.body(26, weight: .bold))
                        .foregroundStyle(sessionGreen)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)

                    HStack(spacing: 6) {
                        Text(loggedEx.exercise.muscleGroupDisplay)
                            .font(Theme.Font.caption)
                            .foregroundStyle(Theme.textSecondary)
                        Text("·")
                            .foregroundStyle(Theme.textSecondary.opacity(0.5))
                        Text(loggedEx.exercise.categoryDisplay)
                            .font(Theme.Font.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.bottom, 2)

                // ── Action pill buttons ───────────────────────────────────
                HStack(spacing: Theme.Spacing.sm) {
                    actionPill(icon: "play.circle", label: "Form") {
                        let query = "how to \(loggedEx.exercise.name) proper form"
                            .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                        if let url = URL(string: "https://www.youtube.com/results?search_query=\(query)") {
                            UIApplication.shared.open(url)
                        }
                    }
                    actionPill(icon: "list.bullet", label: "Exercises") {
                        onShowExercises()
                    }
                    actionPill(icon: "note.text", label: "Notes") {
                        onAddNote()
                    }
                }
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.bottom, Theme.Spacing.xs)

                // ── Last Session ──────────────────────────────────────────
                GlassEffectContainer {
                    VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                        Label("Last Session", systemImage: "clock.arrow.circlepath")
                            .font(Theme.Font.micro)
                            .foregroundStyle(Theme.textSecondary)

                        Text(logger.loadedHistoryExerciseIds.contains(loggedEx.exercise.id)
                             ? (logger.lastSessionCache[loggedEx.exercise.id] ?? "No previous sets logged.")
                             : "Loading…")
                            .font(Theme.Font.callout)
                            .foregroundStyle(Theme.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Theme.Spacing.md)
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
                }
                .padding(.horizontal, Theme.Spacing.md)

                // ── Atlas Insight (on-demand AI) ──────────────────────────
                GlassEffectContainer {
                    VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(sessionGreen)
                            Text("ATLAS INSIGHT")
                                .font(Theme.Font.micro)
                                .foregroundStyle(Theme.textSecondary)
                            Spacer()
                            if aiInsight != nil {
                                Button {
                                    Task { await generateSessionInsight() }
                                } label: {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 11))
                                        .foregroundStyle(Theme.textSecondary)
                                }
                                .buttonStyle(.plain)
                                .disabled(isLoadingInsight)
                                .accessibilityLabel("Refresh Atlas insight")
                            }
                        }
                        if isLoadingInsight {
                            HStack(spacing: 6) {
                                ProgressView().tint(sessionGreen).scaleEffect(0.75)
                                Text("Analyzing…")
                                    .font(Theme.Font.caption)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        } else if let insight = aiInsight {
                            Text(insight)
                                .font(Theme.Font.caption)
                                .foregroundStyle(Theme.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                            if let date = aiInsightDate {
                                Text("Updated \(date.formatted(.relative(presentation: .named)))")
                                    .font(Theme.Font.micro)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        } else {
                            Button {
                                Task { await generateSessionInsight() }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "sparkles")
                                        .font(.system(size: 12))
                                    Text("Get Insight")
                                        .font(Theme.Font.caption)
                                }
                                .foregroundStyle(sessionGreen)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Theme.Spacing.md)
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
                }
                .padding(.horizontal, Theme.Spacing.md)

                // ── Session tip (rule-based, no API call) ─────────────────
                if let tip = logger.sessionTipCache[loggedEx.exercise.id] {
                    HStack(spacing: 6) {
                        Image(systemName: tip.isPositive ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(tip.isPositive ? Color.green : Theme.readinessYellow)
                        Text(tip.text)
                            .font(Theme.Font.micro)
                            .foregroundStyle(tip.isPositive ? Color.green : Theme.readinessYellow)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, Theme.Spacing.md)
                }

                // ── Notes (only if exists) ────────────────────────────────
                if let note = savedNote, !note.isEmpty {
                    GlassEffectContainer {
                        HStack(alignment: .top, spacing: Theme.Spacing.sm) {
                            Image(systemName: "note.text")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Theme.textSecondary)
                            Text(note)
                                .font(Theme.Font.caption)
                                .italic()
                                .foregroundStyle(Theme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer()
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(Theme.Spacing.md)
                        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
                    }
                    .padding(.horizontal, Theme.Spacing.md)
                }

                // ── Logged sets ───────────────────────────────────────────
                GlassEffectContainer {
                    VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                        HStack {
                            Text("SETS")
                                .font(Theme.Font.micro)
                                .foregroundStyle(Theme.textSecondary)
                            Spacer()
                            Text("\(loggedEx.sets.filter { $0.hasData }.count) logged")
                                .font(Theme.Font.micro)
                                .foregroundStyle(sessionYellow)
                        }

                        if !loggedEx.sets.contains(where: { $0.hasData }) {
                            Text("No sets yet. Tap Add Set below.")
                                .font(Theme.Font.callout)
                                .foregroundStyle(Theme.textSecondary)
                                .padding(.vertical, Theme.Spacing.xs)
                        } else {
                            ForEach(Array(loggedEx.sets.filter(\.hasData).enumerated()), id: \.element.id) { idx, set in
                                SessionSetRow(index: idx, set: set) {
                                    logger.removeSet(from: loggedEx.id, setId: set.id)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Theme.Spacing.md)
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
                }
                .padding(.horizontal, Theme.Spacing.md)

                Spacer().frame(height: 16)
            }
        }
        .task {
            if !logger.loadedHistoryExerciseIds.contains(loggedEx.exercise.id) {
                await logger.prefetchExerciseHistory(userId: userId, exerciseIds: [loggedEx.exercise.id])
            }
            // Load cached insight (no API call on appear)
            let cached = await AIService.shared.fetchCachedExerciseInsight(
                exerciseId: loggedEx.exercise.id, userId: userId)
            if let cached {
                aiInsight = AIService.stripMarkdown(cached.content)
                aiInsightDate = cached.date
            }
        }
        .task {
            guard !noteLoaded else { return }
            noteLoaded = true
            savedNote = await logger.fetchNote(for: loggedEx.exercise.id, userId: userId)
        }
        .onChange(of: loggedEx.exercise.id) { _, newId in
            aiInsight = nil; aiInsightDate = nil
            Task {
                savedNote = await logger.fetchNote(for: newId, userId: userId)
                if !logger.loadedHistoryExerciseIds.contains(newId) {
                    await logger.prefetchExerciseHistory(userId: userId, exerciseIds: [newId])
                }
                let cached = await AIService.shared.fetchCachedExerciseInsight(
                    exerciseId: newId, userId: userId)
                if let cached {
                    aiInsight = AIService.stripMarkdown(cached.content)
                    aiInsightDate = cached.date
                }
            }
        }
        // Fix 4: Refresh note display when NoteInputSheet saves
        .onReceive(NotificationCenter.default.publisher(for: .exerciseNoteDidSave)) { note in
            if let exerciseId = note.userInfo?["exerciseId"] as? UUID,
               exerciseId == loggedEx.exercise.id,
               let text = note.userInfo?["text"] as? String {
                savedNote = text.isEmpty ? nil : text
            }
        }
    }

    @ViewBuilder
    private func actionPill(icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
                Text(label)
                    .font(Theme.Font.caption)
            }
            .foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color.white.opacity(0.08), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    // On-demand AI insight for the current exercise during session
    private func generateSessionInsight() async {
        isLoadingInsight = true
        defer { isLoadingInsight = false }

        // Build session history from recent workouts (reuse same DB query as loadLastSession)
        struct SetRow: Decodable {
            let set_number: Int; let weight_lb: Double?; let weight_kg: Double?; let reps: Int?
        }
        struct WRow: Decodable { let id: UUID; let started_at: String }
        let userIdValue = userId.atlasId
        guard let workouts = try? await SupabaseService.shared.client
            .from("workouts")
            .select("id, started_at")
            .eq("user_id", value: userIdValue)
            .order("started_at", ascending: false)
            .limit(50)
            .execute()
            .value as [WRow] else { return }

        var sessions: [(date: Date, sets: [(weightLb: Double, reps: Int)])] = []
        let isoFmt = ISO8601DateFormatter()
        for w in workouts {
            let sets: [SetRow] = (try? await SupabaseService.shared.client
                .from("workout_sets")
                .select("set_number, weight_lb, weight_kg, reps")
                .eq("workout_id", value: w.id.uuidString)
                .eq("exercise_id", value: loggedEx.exercise.id.uuidString)
                .order("set_number", ascending: true)
                .execute()
                .value) ?? []
            guard !sets.isEmpty else { continue }
            let pairs = sets.compactMap { s -> (weightLb: Double, reps: Int)? in
                let lb: Double = s.weight_lb ?? WeightConversion.lb(fromKg: s.weight_kg ?? 0)
                guard let reps = s.reps else { return nil }
                return (lb, reps)
            }
            guard !pairs.isEmpty else { continue }
            let date = isoFmt.date(from: w.started_at) ?? Date()
            sessions.append((date, pairs))
            if sessions.count == 5 { break }
        }
        guard sessions.count >= 3 else { return }

        let raw = await AIService.shared.exerciseAnalysis(
            userId: userId,
            exerciseId: loggedEx.exercise.id,
            exerciseName: loggedEx.exercise.name,
            sessions: sessions,
            lastSetDate: sessions.first?.date
        )
        if let raw {
            aiInsight = AIService.stripMarkdown(raw)
            aiInsightDate = Date()
        }
    }

    // Rule-based tip: looks at last 3 sessions, no API call
    private func loadSessionTip() async -> (text: String, isPositive: Bool)? {
        struct SetRow: Decodable {
            let weight_lb: Double?
            let weight_kg: Double?
            let reps: Int?
        }
        struct WRow: Decodable { let id: UUID }
        let userIdValue = userId.atlasId
        do {
            let workouts: [WRow] = try await SupabaseService.shared.client
                .from("workouts")
                .select("id")
                .eq("user_id", value: userIdValue)
                .order("started_at", ascending: false)
                .limit(50)
                .execute()
                .value

            // Collect max weight per session (up to 3 sessions that have sets for this exercise)
            var sessionMaxWeights: [Double] = []
            var sessionMaxRepsAtTop: [Int] = []
            for w in workouts {
                let sets: [SetRow] = (try? await SupabaseService.shared.client
                    .from("workout_sets")
                    .select("weight_lb, weight_kg, reps")
                    .eq("workout_id", value: w.id.uuidString)
                    .eq("exercise_id", value: loggedEx.exercise.id.uuidString)
                    .execute()
                    .value) ?? []
                guard !sets.isEmpty else { continue }

                let pairs = sets.compactMap { s -> (weightLb: Double, reps: Int)? in
                    let lb: Double
                    if let w = s.weight_lb { lb = w }
                    else if let kg = s.weight_kg { lb = WeightConversion.lb(fromKg: kg) }
                    else { return nil }
                    guard let reps = s.reps else { return nil }
                    return (lb, reps)
                }
                guard let maxW = pairs.map(\.weightLb).max() else { continue }
                let repsAtMax = pairs.filter { $0.weightLb == maxW }.map(\.reps).max() ?? 0
                sessionMaxWeights.append(maxW)
                sessionMaxRepsAtTop.append(repsAtMax)

                if sessionMaxWeights.count == 3 { break }
            }

            guard sessionMaxWeights.count == 3 else { return nil }

            let w0 = sessionMaxWeights[0] // most recent
            let w1 = sessionMaxWeights[1]
            let w2 = sessionMaxWeights[2]
            let r0 = sessionMaxRepsAtTop[0]
            let r1 = sessionMaxRepsAtTop[1]

            let allSameWeight = w0 == w1 && w1 == w2
            let weightIncreasing = w0 > w1 && w1 >= w2

            if allSameWeight && r0 <= 5 && r0 <= r1 {
                // Plateau with low reps — suggest deload
                let deload = (w0 * 0.9).rounded()
                let deloadStr = prefs.displayWeightShort(deload)
                return ("Consider dropping to \(deloadStr) and building to 8+ reps", false)
            } else if weightIncreasing {
                // Consistent progression — suggest next increment
                let increment: Double = prefs.weightUnit == "kg" ? 2.5 : 5
                let next = w0 + increment
                let nextStr = prefs.displayWeightShort(next)
                return ("Progressing well. Try \(nextStr) next set.", true)
            }
            return nil
        } catch {
            return nil
        }
    }

    private func loadLastSession() async -> String {
        struct SetRow: Decodable {
            let set_number: Int
            let weight_lb: Double?
            let weight_kg: Double?
            let reps: Int?
            let is_each_hand: Bool?
        }
        struct WRow: Decodable { let id: UUID }
        let userIdValue = userId.atlasId
        SupabaseService.shared.logUserScopedQuery(table: "workouts", userId: userIdValue)
        do {
            let workouts: [WRow] = try await SupabaseService.shared.client
                .from("workouts")
                .select("id")
                .eq("user_id", value: userIdValue)
                .order("started_at", ascending: false)
                .limit(50)
                .execute()
                .value
            for w in workouts {
                let sets: [SetRow] = (try? await SupabaseService.shared.client
                    .from("workout_sets")
                    .select("set_number, weight_lb, weight_kg, reps, is_each_hand")
                    .eq("workout_id", value: w.id.uuidString)
                    .eq("exercise_id", value: loggedEx.exercise.id.uuidString)
                    .order("set_number", ascending: true)
                    .execute()
                    .value) ?? []
                if !sets.isEmpty {
                    let lines = sets.map { s -> String in
                        let lb: Double
                        if let w = s.weight_lb { lb = w }
                        else if let kg = s.weight_kg { lb = WeightConversion.lb(fromKg: kg) }
                        else { lb = 0 }
                        let wStr = prefs.displayWeight(lb)
                        let repsStr = s.reps.map { "\($0)" } ?? "–"
                        let eachHandTag = (s.is_each_hand ?? false) ? " (each hand)" : ""
                        return "S\(s.set_number): \(wStr)\(eachHandTag) × \(repsStr)"
                    }
                    return lines.joined(separator: "\n")
                }
            }
            return "No previous sets logged."
        } catch {
            return "Could not load previous data."
        }
    }
}

// MARK: - SessionSetRow

private struct SessionSetRow: View {
    let index: Int
    let set: LoggedSet
    let onDelete: () -> Void
    @Environment(UserPreferences.self) private var prefs

    var body: some View {
        HStack {
            Text("S\(index + 1)")
                .font(Theme.Font.micro)
                .foregroundStyle(Theme.textPrimary)
                .frame(width: 24, alignment: .leading)

            if set.isWarmup {
                Text("Warmup")
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.textSecondary.opacity(0.7))
            }

            if let w = set.weightLb {
                HStack(spacing: 6) {
                    Text(prefs.displayWeight(w))
                        .font(Theme.Font.callout)
                        .foregroundStyle(sessionGreen)
                    if set.isEachHand {
                        Text("each hand")
                            .font(Theme.Font.micro)
                            .foregroundStyle(Theme.textSecondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.white.opacity(0.08)))
                    }
                }
            }

            if let r = set.reps {
                Text("× \(r) reps")
                    .font(Theme.Font.callout)
                    .foregroundStyle(sessionYellow)
            }

            Spacer()

            Button(action: onDelete) {
                Image(systemName: "minus.circle")
                    .font(.system(size: 16))
                    .foregroundStyle(Theme.textSecondary.opacity(0.5))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove set \(index + 1)")
        }
    }
}

// MARK: - AddSetSheet

private struct AddSetSheet: View {

    @Bindable var loggedEx: LoggedExercise
    let userId: UUID
    let logger: WorkoutLoggerService

    @Environment(\.dismiss) private var dismiss
    @Environment(UserPreferences.self) private var prefs

    enum InputMode: String, CaseIterable {
        case weight = "Weight"
        case plates = "Plates"
    }

    @State private var mode: InputMode = .weight
    @State private var weightText: String = ""
    @State private var selectedReps: Int = 8
    @State private var isWarmup: Bool = false
    @State private var isEachHand: Bool = false
    @State private var hint: String = ""
    @FocusState private var weightFocused: Bool

    // Plate calculator
    @State private var equipmentWeight: Double = 45
    @State private var plateCounts: [Double: Int] = [:]

    private let plateOptions: [Double] = [2.5, 5, 10, 15, 25, 35, 45]

    private var plateTotal: Double {
        equipmentWeight + plateCounts.reduce(0.0) { $0 + ($1.key * 2.0 * Double($1.value)) }
    }

    private func fmt(_ v: Double) -> String {
        v.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(v))" : String(format: "%.1f", v)
    }

    private var isMetricWeight: Bool {
        prefs.weightUnit == "kg"
    }

    private var weightUnitLabel: String {
        isMetricWeight ? "kg" : "lb"
    }

    private var equipmentWeightBinding: Binding<Double> {
        Binding(
            get: { displayWeightValue(fromLb: equipmentWeight) },
            set: { equipmentWeight = lbValue(fromDisplay: $0) }
        )
    }

    private func displayWeightValue(fromLb lb: Double) -> Double {
        isMetricWeight ? WeightConversion.kg(fromLb: lb) : lb
    }

    private func lbValue(fromDisplay display: Double) -> Double {
        isMetricWeight ? WeightConversion.lb(fromKg: display) : display
    }

    var body: some View {
        VStack(spacing: 0) {
            // Mode picker
            Picker("Mode", selection: $mode) {
                ForEach(InputMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 12)

            if mode == .weight {
                weightBody
            } else {
                platesBody
            }
        }
        .task {
            if let lastSet = loggedEx.sets.last(where: { $0.hasData }), let w = lastSet.weightLb {
                let display = displayWeightValue(fromLb: w)
                hint = fmt(display)
                weightText = hint
                isEachHand = lastSet.isEachHand
            } else if let last = await logger.fetchLastSessionWeight(for: loggedEx.exercise.id, userId: userId) {
                let display = displayWeightValue(fromLb: last.weightLb)
                hint = fmt(display)
                weightText = hint
                isEachHand = last.isEachHand
            }
            weightFocused = true
        }
        .onChange(of: mode) { _, newMode in
            if newMode == .weight {
                let t = plateTotal
                if t > 0 { weightText = fmt(displayWeightValue(fromLb: t)) }
                weightFocused = true
            }
        }
        .onChange(of: plateTotal) { _, newTotal in
            if mode == .plates { weightText = fmt(displayWeightValue(fromLb: newTotal)) }
        }
    }

    // MARK: - Weight mode

    private var weightBody: some View {
        VStack(spacing: 12) {
            VStack(spacing: 6) {
                Text("WEIGHT (\(weightUnitLabel))")
                    .font(Theme.Font.micro)
                    .foregroundStyle(Color(hex: "8E8E93"))
                TextField(hint.isEmpty ? "0" : hint, text: $weightText)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.center)
                    .font(Theme.Font.rounded(34, weight: .bold).monospacedDigit())
                    .foregroundStyle(sessionGreen)
                    .tint(sessionGreen)
                    .focused($weightFocused)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 86)
                    .background(Color(hex: "2C2C2E"), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityLabel("Weight in \(weightUnitLabel)")
            }
            .padding(.horizontal, 16)

            HStack(spacing: 12) {
                repsSelector
                warmupToggleCard(title: "Warmup set")
            }
            .padding(.horizontal, 16)

            eachHandToggleCard
                .padding(.horizontal, 16)

            logSetButton
        }
        .padding(.top, 8)
    }

    // MARK: - Plates mode

    private var platesBody: some View {
        VStack(spacing: 12) {
            // Bar weight row
            HStack {
                Text("Bar / Equipment (\(weightUnitLabel))")
                    .font(Theme.Font.caption)
                    .foregroundStyle(Color(hex: "8E8E93"))
                Spacer()
                TextField(isMetricWeight ? "20" : "45", value: equipmentWeightBinding, format: .number)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.center)
                    .font(Theme.Font.headline.monospacedDigit())
                    .foregroundStyle(Theme.textPrimary)
                    .tint(sessionGreen)
                    .frame(width: 92, height: 38)
                    .background(Color(hex: "2C2C2E"), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .padding(.horizontal, 16)
            .padding(.top, 2)

            // Plate buttons
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 2),
                spacing: 10
            ) {
                ForEach(plateOptions, id: \.self) { plate in
                    PlateButton(
                        displayWeight: displayWeightValue(fromLb: plate),
                        weightUnit: weightUnitLabel,
                        count: plateCounts[plate] ?? 0,
                        onTap: { plateCounts[plate] = (plateCounts[plate] ?? 0) + 1 },
                        onDecrement: {
                            let c = plateCounts[plate] ?? 0
                            if c > 0 { plateCounts[plate] = c - 1 }
                        }
                    )
                }
            }
            .padding(.horizontal, 16)

            // Total
            HStack {
                Text("Total")
                .font(Theme.Font.callout)
                    .foregroundStyle(Color(hex: "8E8E93"))
                Spacer()
                Text(prefs.displayWeight(plateTotal))
                    .font(Theme.Font.rounded(22, weight: .bold))
                    .foregroundStyle(sessionGreen)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
            .padding(.horizontal, 12)
            .background(Color(hex: "2C2C2E"), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(.horizontal, 16)

            // Reps + warmup row
            HStack(spacing: 12) {
                repsSelector
                warmupToggleCard(title: "Warmup")
            }
            .padding(.horizontal, 16)

            eachHandToggleCard
                .padding(.horizontal, 16)

            // Log Set
            logSetButton
        }
        .padding(.top, 8)
    }

    private var repsSelector: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("REPS")
                .font(Theme.Font.micro)
                .foregroundStyle(Color(hex: "8E8E93"))
            HStack(spacing: 10) {
                Button {
                    selectedReps = max(1, selectedReps - 1)
                } label: {
                    Image(systemName: "minus")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Theme.textPrimary)
                        .frame(width: 44, height: 44)
                        .background(Color(hex: "1C1C1E"), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Decrease repetitions")

                Text("\(selectedReps)")
                    .font(Theme.Font.rounded(30, weight: .bold).monospacedDigit())
                    .foregroundStyle(sessionYellow)
                    .frame(minWidth: 40)

                Button {
                    selectedReps = min(30, selectedReps + 1)
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Theme.textPrimary)
                        .frame(width: 44, height: 44)
                        .background(Color(hex: "1C1C1E"), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Increase repetitions")
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: 64)
            .background(Color(hex: "2C2C2E"), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func warmupToggleCard(title: String) -> some View {
        HStack(spacing: 8) {
            Label(title, systemImage: "flame")
                .font(Theme.Font.callout)
                .foregroundStyle(Color(hex: "8E8E93"))
            Spacer()
            Toggle("", isOn: $isWarmup)
                .labelsHidden()
                .tint(sessionYellow)
                .accessibilityLabel(title)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
        .frame(minHeight: 64)
        .background(Color(hex: "2C2C2E"), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var eachHandToggleCard: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Each hand")
                    .font(Theme.Font.callout)
                    .foregroundStyle(Theme.textPrimary)
                Text("Count dumbbell weight per hand")
                    .font(Theme.Font.micro)
                    .foregroundStyle(Color(hex: "8E8E93"))
            }
            Spacer()
            Toggle("", isOn: $isEachHand)
                .labelsHidden()
                .tint(sessionGreen)
                .accessibilityLabel("Each hand")
                .accessibilityHint("Counts dumbbell weight separately for each hand")
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 56)
        .background(Color(hex: "2C2C2E"), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - Shared Log Set button

    private var logSetButton: some View {
        Button {
            let finalWeight: String = {
                if mode == .plates {
                    return fmt(plateTotal)
                }
                let trimmed = weightText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let input = Double(trimmed) else { return trimmed }
                return fmt(lbValue(fromDisplay: input))
            }()
            loggedEx.sets.append(LoggedSet(
                id: UUID(),
                weightText: finalWeight,
                repsText: String(selectedReps),
                isWarmup: isWarmup,
                isEachHand: isEachHand
            ))
            logger.saveSnapshot()
            dismiss()
        } label: {
            Text("Log Set")
                .font(Theme.Font.headline)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(sessionGreen, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 16)
    }
}

// MARK: - PlateButton

private struct PlateButton: View {
    let displayWeight: Double
    let weightUnit: String
    let count: Int
    let onTap: () -> Void
    let onDecrement: () -> Void

    private func label(_ w: Double) -> String {
        w.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(w))" : String(format: "%.1f", w)
    }

    var body: some View {
        VStack(spacing: 6) {
            Text(label(displayWeight))
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .foregroundStyle(count > 0 ? Theme.textPrimary : Color(hex: "8E8E93"))
                .frame(maxWidth: .infinity)
                .frame(height: 20)

            HStack(spacing: 8) {
                Button(action: onDecrement) {
                    Image(systemName: "minus")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Theme.textPrimary.opacity(count > 0 ? 1 : 0.35))
                        .frame(width: 44, height: 44)
                        .background(Color(hex: "1C1C1E"), in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(count == 0)
                .accessibilityLabel("Remove one \(label(displayWeight)) \(weightUnit) plate per side")

                Text("\(count)")
                    .font(.system(size: 13, weight: .bold).monospacedDigit())
                    .foregroundStyle(count > 0 ? sessionGreen : Theme.textSecondary)
                    .frame(minWidth: 16)

                Button(action: onTap) {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Theme.textPrimary)
                        .frame(width: 44, height: 44)
                        .background(Color(hex: "1C1C1E"), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add one \(label(displayWeight)) \(weightUnit) plate per side")
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 6)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(count > 0 ? sessionGreen.opacity(0.18) : Color(hex: "2C2C2E"))
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(label(displayWeight)) \(weightUnit) plates, \(count) per side")
    }
}

// MARK: - NoteInputSheet
// Fix 4: Posts a Notification so ExercisePage updates immediately on save.

private struct NoteInputSheet: View {

    let loggedEx: LoggedExercise
    let userId: UUID
    let logger: WorkoutLoggerService

    @Environment(\.dismiss) private var dismiss
    @State private var noteText: String = ""
    @State private var isSaving = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: Theme.Spacing.md) {
            Capsule()
                .fill(Theme.textSecondary.opacity(0.3))
                .frame(width: 36, height: 4)
                .padding(.top, Theme.Spacing.sm)

            Text(loggedEx.exercise.name)
                .font(Theme.Font.headline)
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, Theme.Spacing.md)

            TextField("Coaching cues, form reminders…", text: $noteText, axis: .vertical)
                .font(Theme.Font.callout)
                .foregroundStyle(Theme.textPrimary)
                .tint(sessionGreen)
                .lineLimit(3...6)
                .focused($focused)
                .padding(Theme.Spacing.md)
                .background(Color(hex: "2C2C2E"), in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
                .padding(.horizontal, Theme.Spacing.md)

            Button {
                Task {
                    isSaving = true
                    await logger.saveNote(for: loggedEx.exercise.id, userId: userId, text: noteText)
                    // Keep in-memory note so the summary screen can show it without another fetch
                    loggedEx.note = noteText
                    isSaving = false
                    // Notify ExercisePage to update its display immediately
                    NotificationCenter.default.post(
                        name: .exerciseNoteDidSave,
                        object: nil,
                        userInfo: ["exerciseId": loggedEx.exercise.id, "text": noteText]
                    )
                    dismiss()
                }
            } label: {
                Group {
                    if isSaving {
                        ProgressView().tint(.white)
                    } else {
                        Text("Save Note")
                            .font(Theme.Font.headline)
                            .foregroundStyle(.white)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, Theme.Spacing.sm)
                .background(sessionGreen, in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.bottom, Theme.Spacing.sm)
        }
        .task {
            if let existing = await logger.fetchNote(for: loggedEx.exercise.id, userId: userId) {
                noteText = existing
            }
            focused = true
        }
    }
}

// MARK: - Notification name

extension Notification.Name {
    static let exerciseNoteDidSave = Notification.Name("exerciseNoteDidSave")
}
