import OSLog
import SwiftUI
import Combine

// MARK: - StretchSide

enum StretchSide: String, CaseIterable, Identifiable {
    case both  = "Both"
    case left  = "Left"
    case right = "Right"
    var id: String { rawValue }
}

// MARK: - StretchSetState
// Per-set timer state managed entirely in the view (not persisted to logger).

struct StretchSetState: Identifiable {
    let id: UUID = UUID()
    var durationSeconds: Int = 30
    var remainingSeconds: Int = 30
    var isRunning: Bool = false
    var isCompleted: Bool = false
    var side: StretchSide = .both

    var displayTime: String {
        let m = remainingSeconds / 60
        let s = remainingSeconds % 60
        return m > 0 ? "\(m):\(String(format: "%02d", s))" : "0:\(String(format: "%02d", s))"
    }
}

// MARK: - ActiveStretchingView

struct ActiveStretchingView: View {

    @Bindable var logger: WorkoutLoggerService
    let userId: UUID
    let onFinish: () -> Void

    @Environment(WorkoutSessionManager.self) private var sessionManager

    @State private var currentIndex: Int = 0
    @State private var setStates: [UUID: [StretchSetState]] = [:]
    @State private var showExerciseList = false
    @State private var showAddExercisePicker = false
    @State private var showDiscardAlert = false
    @State private var isSaving = false
    @State private var didSave = false
    @State private var showSummary = false

    private let accent = Theme.accentStretching
    private let globalTimer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            // ── Ambient gradient backdrop (blends behind the glass) ────────
            Color.black.ignoresSafeArea()
            RadialGradient(
                colors: [accent.opacity(0.42), accent.opacity(0.10), .clear],
                center: .init(x: 0.5, y: 0.30),
                startRadius: 6,
                endRadius: 380
            )
            .ignoresSafeArea()
            RadialGradient(
                colors: [Color(hex: "FF6FB5").opacity(0.20), .clear],
                center: .init(x: 0.82, y: 0.78),
                startRadius: 4,
                endRadius: 280
            )
            .ignoresSafeArea()

            // ── Exercise pages ─────────────────────────────────────────────
            TabView(selection: $currentIndex) {
                ForEach(Array(logger.exercises.enumerated()), id: \.element.id) { idx, loggedEx in
                    StretchExercisePage(
                        loggedEx: loggedEx,
                        setStates: Binding(
                            get: { setStates[loggedEx.id] ?? defaultStates(for: loggedEx) },
                            set: { setStates[loggedEx.id] = $0 }
                        ),
                        accent: accent,
                        index: idx,
                        total: logger.exercises.count,
                        onPrev: { withAnimation { if currentIndex > 0 { currentIndex -= 1 } } },
                        onNext: { withAnimation { if currentIndex < logger.exercises.count - 1 { currentIndex += 1 } } },
                        onAddSet: { addSet(to: loggedEx) },
                        onRemoveSet: { removeLastSet(for: loggedEx) }
                    )
                    .tag(idx)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .animation(.easeInOut(duration: 0.25), value: currentIndex)

            // ── Header overlay ─────────────────────────────────────────────
            VStack {
                headerBar
                Spacer()
            }
        }
        .onReceive(globalTimer) { _ in tickTimers() }
        .onAppear { ensureSetStates() }
        .onChange(of: logger.exercises.count) { _, _ in ensureSetStates() }
        .sheet(isPresented: $showExerciseList) {
            stretchExerciseListSheet
                .presentationDetents([.medium, .large])
                .presentationBackground(Theme.background)
        }
        .sheet(isPresented: $showAddExercisePicker) {
            ExercisePicker(userId: userId) { exercise in
                Task { await logger.addExercise(exercise, userId: userId) }
            }
            .presentationBackground(Color.black)
        }
        .confirmationDialog("", isPresented: $showDiscardAlert, titleVisibility: .hidden) {
            Button("Continue in Background") { sessionManager.minimise() }
            Button("End Session", role: .destructive) { onFinish() }
            Button("Cancel", role: .cancel) {}
        }
        .fullScreenCover(isPresented: $showSummary) {
            WorkoutSummaryView(logger: logger, userId: userId) {
                showSummary = false
                onFinish()
            }
            .presentationBackground(Theme.background)
        }
        .templateExerciseUpdatePrompt(logger: logger, userId: userId)
    }

    // MARK: - Header

    private var headerBar: some View {
        VStack(spacing: 8) {
            ZStack {
                // Pagination dots — absolutely centered
                HStack(spacing: 6) {
                    ForEach(logger.exercises.indices, id: \.self) { idx in
                        Circle()
                            .fill(idx == currentIndex ? accent : Color.white.opacity(0.25))
                            .frame(width: idx == currentIndex ? 8 : 6,
                                   height: idx == currentIndex ? 8 : 6)
                            .animation(.spring(duration: 0.3), value: currentIndex)
                    }
                }

                HStack {
                    Button { showDiscardAlert = true } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.textSecondary)
                            .padding(10)
                            .background(Color.white.opacity(0.1), in: Circle())
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Button { Task { await finishSession() } } label: {
                        if isSaving {
                            ProgressView().tint(Theme.textPrimary).scaleEffect(0.8)
                                .frame(width: 70, height: 34)
                        } else {
                            Text("Finish")
                                .font(Theme.Font.rounded(15, weight: .semibold))
                                .foregroundStyle(Theme.textPrimary)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                        }
                    }
                    .buttonStyle(.plain)
                    .background(accent.opacity(0.25), in: Capsule())
                    .disabled(isSaving || logger.isSaving || didSave)
                }
            }

            // Session (workout) name — centred, like the screen title
            Text(logger.sessionName)
                .font(Theme.Font.rounded(15, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .background(
            LinearGradient(colors: [Color.black.opacity(0.85), Color.black.opacity(0)],
                           startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
        )
    }

    // MARK: - Exercise List Sheet

    private var stretchExerciseListSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(Array(logger.exercises.enumerated()), id: \.element.id) { idx, ex in
                        Button {
                            withAnimation { currentIndex = idx }
                            showExerciseList = false
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(ex.exercise.name)
                                        .font(Theme.Font.headline)
                                        .foregroundStyle(idx == currentIndex ? accent : Theme.textPrimary)
                                    let sCount = setStates[ex.id]?.count ?? ex.sets.count
                                    Text("\(sCount) set\(sCount == 1 ? "" : "s")")
                                        .font(Theme.Font.micro)
                                        .foregroundStyle(Theme.textSecondary)
                                }
                                Spacer()
                                if idx == currentIndex {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(accent)
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding()
            }
            .atlasBackground()
            .navigationTitle("Exercises")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showExerciseList = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                            showAddExercisePicker = true
                        }
                    } label: {
                        Label("Add", systemImage: "plus")
                    }
                    .tint(accent)
                }
            }
        }
    }

    // MARK: - Timer Tick

    private func tickTimers() {
        for exId in setStates.keys {
            guard var sets = setStates[exId] else { continue }
            for idx in sets.indices {
                guard sets[idx].isRunning, !sets[idx].isCompleted else { continue }
                if sets[idx].remainingSeconds > 0 {
                    sets[idx].remainingSeconds -= 1
                } else {
                    sets[idx].isRunning = false
                    sets[idx].isCompleted = true
                    UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                }
            }
            setStates[exId] = sets
        }
    }

    // MARK: - Helpers

    private func defaultStates(for loggedEx: LoggedExercise) -> [StretchSetState] {
        loggedEx.sets.map { set in
            var state = StretchSetState()
            if let secs = Int(set.repsText.trimmingCharacters(in: .whitespaces)), secs > 0 {
                state.durationSeconds = min(300, max(5, secs))
                state.remainingSeconds = state.durationSeconds
            }
            return state
        }
    }

    private func ensureSetStates() {
        for loggedEx in logger.exercises {
            if setStates[loggedEx.id] == nil {
                setStates[loggedEx.id] = defaultStates(for: loggedEx)
            }
        }
    }

    private func addSet(to loggedEx: LoggedExercise) {
        let state = StretchSetState()
        setStates[loggedEx.id, default: []].append(state)
        logger.addSet(to: loggedEx.id)
        Haptics.light()
    }

    private func removeLastSet(for loggedEx: LoggedExercise) {
        guard let lastSet = loggedEx.sets.last else { return }
        logger.removeSet(from: loggedEx.id, setId: lastSet.id)
        if var states = setStates[loggedEx.id], !states.isEmpty {
            states.removeLast()
            setStates[loggedEx.id] = states
        }
    }

    // MARK: - Save

    private func finishSession() async {
        guard !isSaving, !logger.isSaving, !didSave else { return }
        isSaving = true
        defer { isSaving = false }
        // Write durations back to logger sets as repsText before saving.
        for loggedEx in logger.exercises {
            let states = setStates[loggedEx.id] ?? []
            for (i, set) in loggedEx.sets.enumerated() {
                let secs: Int
                if i < states.count {
                    let state = states[i]
                    if state.isCompleted {
                        secs = state.durationSeconds
                    } else if state.remainingSeconds < state.durationSeconds {
                        secs = state.durationSeconds - state.remainingSeconds
                    } else {
                        secs = state.durationSeconds
                    }
                } else {
                    secs = 30
                }
                if let idx = loggedEx.sets.firstIndex(where: { $0.id == set.id }) {
                    loggedEx.sets[idx].repsText = "\(secs)"
                }
            }
        }
        do {
            let workoutId = try await logger.saveWorkout(userId: userId)
            await AtlasIntentDonations.donateCompletedWorkout(id: workoutId)
            didSave = true
            showSummary = true
        } catch {
            AppLogger.workout.error("[Stretch] save error: \(error)")
        }
    }
}

// MARK: - StretchExercisePage

private struct StretchExercisePage: View {

    let loggedEx: LoggedExercise
    @Binding var setStates: [StretchSetState]
    let accent: Color
    let index: Int
    let total: Int
    let onPrev: () -> Void
    let onNext: () -> Void
    let onAddSet: () -> Void
    let onRemoveSet: () -> Void

    /// First unfinished set, else the last one.
    private var activeIndex: Int {
        if let i = setStates.firstIndex(where: { !$0.isCompleted }) { return i }
        return max(0, setStates.count - 1)
    }

    private var muscleLabel: String {
        loggedEx.exercise.muscle_group
            .split(separator: "_")
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined(separator: " ")
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer().frame(height: 96) // clear header

            // Exercise name flanked by prev/next arrows
            titleRow

            Text(muscleLabel)
                .font(Theme.Font.callout)
                .foregroundStyle(Theme.textSecondary)
                .padding(.top, 6)

            Spacer()

            // Timer block
            if setStates.isEmpty {
                emptyState
            } else {
                timerBlock
            }

            Spacer()

            // Bottom controls
            bottomBar
                .padding(.bottom, 18)
        }
        .padding(.horizontal, 24)
    }

    // MARK: Title + exercise navigation

    private var titleRow: some View {
        HStack(spacing: 10) {
            navArrow("chevron.left", enabled: index > 0, action: onPrev)

            Text(loggedEx.exercise.name)
                .font(.system(size: 34, weight: .bold, design: .serif))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.55)
                .shadow(color: accent.opacity(0.4), radius: 16)
                .frame(maxWidth: .infinity)

            navArrow("chevron.right", enabled: index < total - 1, action: onNext)
        }
    }

    @ViewBuilder
    private func navArrow(_ icon: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(enabled ? .white : .white.opacity(0.22))
                .frame(width: 44, height: 44)
                .background(Color.white.opacity(0.06), in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    // MARK: Empty

    private var emptyState: some View {
        VStack(spacing: 16) {
            Text("0:30")
                .font(.system(size: 76, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.textSecondary.opacity(0.4))
            Button(action: onAddSet) {
                Label("Add a set", systemImage: "plus")
                    .font(Theme.Font.rounded(16, weight: .semibold))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 20).padding(.vertical, 12)
                    .glassEffect(.regular, in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: Timer

    private var activeState: StretchSetState {
        setStates[safe: activeIndex] ?? StretchSetState()
    }

    private var timerColor: Color {
        if activeState.isCompleted { return Theme.readinessGreen }
        return activeState.isRunning ? accent : .white
    }

    private var timerBlock: some View {
        VStack(spacing: 14) {
            // Set progress dots
            HStack(spacing: 7) {
                ForEach(setStates.indices, id: \.self) { i in
                    let s = setStates[i]
                    Circle()
                        .fill(s.isCompleted ? Theme.readinessGreen
                              : (i == activeIndex ? accent : Color.white.opacity(0.22)))
                        .frame(width: 7, height: 7)
                        .overlay(
                            Circle().stroke(accent.opacity(i == activeIndex && !s.isCompleted ? 0.8 : 0), lineWidth: 3)
                                .frame(width: 13, height: 13)
                        )
                }
            }
            .frame(height: 14)
            .animation(.snappy, value: activeIndex)

            Text("SET \(activeIndex + 1) OF \(setStates.count)")
                .font(Theme.Font.rounded(11, weight: .bold))
                .foregroundStyle(Theme.textSecondary)

            // Big timer
            Text(activeState.displayTime)
                .font(.system(size: 78, weight: .bold, design: .rounded))
                .foregroundStyle(timerColor)
                .contentTransition(.numericText())
                .animation(.default, value: activeState.remainingSeconds)
                .shadow(color: timerColor.opacity(0.35), radius: 20)

            // Side selector
            HStack(spacing: 8) {
                ForEach(StretchSide.allCases) { side in
                    let on = activeState.side == side
                    Button {
                        withAnimation(.bouncy(duration: 0.2)) {
                            if activeIndex < setStates.count { setStates[activeIndex].side = side }
                        }
                    } label: {
                        Text(side.rawValue)
                            .font(Theme.Font.rounded(13, weight: .semibold))
                            .foregroundStyle(on ? accent : Theme.textSecondary)
                            .padding(.horizontal, 14).padding(.vertical, 6)
                            .background(Capsule().fill(on ? accent.opacity(0.18) : .white.opacity(0.05)))
                            .overlay(Capsule().stroke(on ? accent.opacity(0.5) : .clear, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }

            // −10s / +10s big glass buttons
            HStack(spacing: 14) {
                adjustButton(label: "−10s", delta: -10)
                adjustButton(label: "+10s", delta: 10)
            }
            .padding(.top, 4)
        }
    }

    @ViewBuilder
    private func adjustButton(label: String, delta: Int) -> some View {
        Button {
            adjustDuration(by: delta)
        } label: {
            Text(label)
                .font(Theme.Font.rounded(18, weight: .semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 58)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func adjustDuration(by delta: Int) {
        guard activeIndex < setStates.count else { return }
        let cur = setStates[activeIndex].durationSeconds
        let newDuration = max(5, min(300, cur + delta))
        setStates[activeIndex].durationSeconds = newDuration
        if !setStates[activeIndex].isRunning && !setStates[activeIndex].isCompleted {
            setStates[activeIndex].remainingSeconds = newDuration
        }
        Haptics.light()
    }

    // MARK: Bottom bar

    private var bottomBar: some View {
        HStack {
            // Form
            circleButton(icon: "play.rectangle.fill", size: 56) {
                let name = loggedEx.exercise.name
                    .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                if let url = URL(string: "https://www.youtube.com/results?search_query=\(name)+stretching+form") {
                    UIApplication.shared.open(url)
                }
            }

            Spacer()

            // Start / Pause / Reset — primary
            Button {
                toggleTimer()
            } label: {
                Image(systemName: centerIcon)
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 78, height: 78)
            }
            .buttonStyle(.glassProminent)
            .tint(activeState.isCompleted ? Theme.readinessGreen : accent)
            .clipShape(Circle())
            .animation(.spring(duration: 0.2), value: activeState.isRunning)

            Spacer()

            // Add set
            circleButton(icon: "plus", size: 56, action: onAddSet)
        }
    }

    private var centerIcon: String {
        if activeState.isCompleted { return "arrow.counterclockwise" }
        return activeState.isRunning ? "pause.fill" : "play.fill"
    }

    private func toggleTimer() {
        guard activeIndex < setStates.count else { return }
        if setStates[activeIndex].isCompleted {
            setStates[activeIndex].isCompleted = false
            setStates[activeIndex].isRunning = false
            setStates[activeIndex].remainingSeconds = setStates[activeIndex].durationSeconds
        } else {
            setStates[activeIndex].isRunning.toggle()
        }
        Haptics.medium()
    }

    @ViewBuilder
    private func circleButton(icon: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
                .frame(width: size, height: size)
                .glassEffect(.regular, in: Circle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Collection safe subscript

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
