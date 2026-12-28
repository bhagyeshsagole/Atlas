import SwiftUI
import StoreKit

/// What the workout was, right after it: the whole session as dots, records, and what to do next time.
struct WorkoutSummaryView: View {

    let logger: WorkoutLoggerService
    let userId: UUID
    let shouldCelebrate: Bool
    let onDone: () -> Void

    @State private var isSaving = false
    @State private var savedWorkoutId: UUID?
    @State private var saveError: String?
    @State private var showCopiedToast = false
    @State private var celebratingMilestone: Milestone?
    @State private var asking: AfterSession?

    @Environment(UserPreferences.self) private var prefs
    @Environment(\.requestReview) private var requestReview

    private var scorecard: WorkoutScorecardService { logger.scorecardService }
    private var stores: AthleteStores? { AthleteSession.shared.stores.flatMap { $0.account == userId && $0.sharing.scope.canEdit ? $0 : nil } }
    private var isStretch: Bool { logger.workoutType == "stretch" }
    private var trained: [LoggedExercise] { logger.exercises.filter { $0.sets.contains(where: \.hasData) } }

    var body: some View {
        NavigationStack {
            AtlasPage {
                lead
                if !logger.prHits.isEmpty { records }
                insights
                exercises
                if let savedWorkoutId, let stores {
                    SessionHighlights(stores: stores, workout: savedWorkoutId, celebrate: shouldCelebrate && celebratingMilestone == nil && logger.prHits.isEmpty)
                }
                if scorecard.isCalculating {
                    Text("Working out your scorecard").foregroundStyle(AtlasDesign.Ink.secondary)
                } else if let card = scorecard.scorecard {
                    WorkoutScorecardCard(card: card)
                }
                if savedWorkoutId != nil { Button("Copy as text", systemImage: "doc.on.doc", action: copyForStrava).buttonStyle(ChipStyle()) }
            }
            .safeAreaBar(edge: .bottom) { action.padding(.horizontal, 20).padding(.vertical, 8) }
            .overlay(alignment: .bottom) {
                if showCopiedToast { Text("Copied").font(.subheadline.weight(.medium)).padding(.horizontal, 16).frame(minHeight: 40).background(AtlasDesign.Paper.solid, in: Capsule()).padding(.bottom, 88).transition(.opacity).allowsHitTesting(false) }
            }
            .navigationTitle(logger.sessionName).pageSubtitle(WorkoutLook.when(logger.startedAt)).navigationBarTitleDisplayMode(.inline)
        }
        .tint(AtlasDesign.Ink.primary)
        .interactiveDismissDisabled()
        .task { await saveIfNeeded() }
        .milestoneCelebration($celebratingMilestone)
        .sheet(item: $asking, onDismiss: onDone) { session in if let stores { AfterWorkoutSheet(store: stores.sessions, session: session) } }
    }

    // MARK: - What it was

    private var lead: some View {
        let sets = logger.exercises.map { $0.sets.filter(\.hasData).map { (reps: $0.reps ?? 1, isWarmup: $0.isWarmup) } }
        let minutes = max(logger.elapsedSeconds / 60, 1), count = trained.count
        let done = "\(count) \(count == 1 ? "exercise" : "exercises"), \(logger.totalSets) \(logger.totalSets == 1 ? "set" : "sets")"
        return PageLead(picture: isStretch ? .minutes(minutes, palette: Look.shared.palette) : .lift(sets, palette: Look.shared.palette),
                        meaning: isStretch ? "\(minutes) minutes of stretching" : done,
                        figure: isStretch || logger.totalVolumeLb <= 0 ? Words.minutes(minutes) : volume.value,
                        note: isStretch || logger.totalVolumeLb <= 0 ? nil : volume.note,
                        sentence: isStretch ? "\(logger.exercises.count) \(logger.exercises.count == 1 ? "stretch" : "stretches") done." : "\(done) in \(Words.minutes(minutes)).")
    }

    private var volume: (value: String, note: String) {
        let amount = prefs.weightUnit == "kg" ? logger.totalVolumeLb * WeightConversion.kgPerLb : logger.totalVolumeLb
        return (amount.formatted(.number.precision(.fractionLength(0))), "\(prefs.weightUnit) lifted in total")
    }

    private var records: some View {
        AtlasSection(logger.prHits.count == 1 ? "New record" : "New records") {
            VStack(spacing: 0) {
                ForEach(logger.exercises.filter { logger.prHits[$0.exercise.id] != nil }) { exercise in
                    if let weight = logger.prHits[exercise.exercise.id] {
                        AtlasRow(exercise.exercise.name, detail: "Your heaviest set so far", value: prefs.displayWeight(weight)) { PartBadge(role: .training, symbol: "trophy", size: 40) }
                    }
                }
            }
        }
    }

    @ViewBuilder private var insights: some View {
        if scorecard.isLoadingInsights {
            Text("Comparing with your last sessions").foregroundStyle(AtlasDesign.Ink.secondary)
        } else if !scorecard.coachingInsights.isEmpty {
            AtlasSection("What stood out") {
                VStack(spacing: 0) { ForEach(scorecard.coachingInsights) { insight in AtlasRow(insight.exerciseName, detail: insight.message) { Image(systemName: insight.icon).foregroundStyle(AtlasDesign.Ink.secondary).frame(width: 24) } } }
            }
        }
    }

    private var exercises: some View {
        AtlasSection("Exercises") {
            VStack(spacing: 0) {
                ForEach(logger.exercises) { exercise in
                    let count = working(exercise).count
                    AtlasRow(exercise.exercise.name, detail: detail(exercise), value: count == 1 ? "1 set" : "\(count) sets")
                }
            }
        }
    }

    private func working(_ exercise: LoggedExercise) -> [LoggedSet] { exercise.sets.filter { $0.hasData && !$0.isWarmup } }

    /// Every working set, and the note under them.
    private func detail(_ exercise: LoggedExercise) -> String? {
        let sets = working(exercise).map { set -> String in
            var parts: [String] = []
            if let weight = set.weightLb { parts.append(prefs.displayWeightShort(weight) + (set.isEachHand ? " each" : "")) }
            if let reps = set.reps { parts.append("\(reps)") }
            return parts.joined(separator: " × ")
        }
        let lines = [sets.filter { !$0.isEmpty }.joined(separator: ", "), exercise.note.trimmed].filter { !$0.isEmpty }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    // MARK: - Done

    @ViewBuilder private var action: some View {
        if savedWorkoutId != nil {
            Button("Done", action: leave).buttonStyle(AtlasActionStyle(emphasis: .primary))
        } else if let saveError {
            VStack(spacing: 8) {
                Text(saveError).font(.subheadline).foregroundStyle(AtlasDesign.Ink.warning).multilineTextAlignment(.center)
                Button("Try again") { Task { await saveIfNeeded() } }.buttonStyle(AtlasActionStyle(emphasis: .primary))
            }
        } else {
            Button("Saving") {}.buttonStyle(AtlasActionStyle(emphasis: .primary, showsProgress: true)).disabled(true)
        }
    }

    /// Three short questions follow a workout. Stretching has none.
    private func leave() {
        ReviewPromptManager.shared.requestIfEligible { requestReview() }
        if !isStretch, let savedWorkoutId, let session = stores?.sessions.questions(after: savedWorkoutId, title: logger.sessionName) { asking = session } else { onDone() }
    }

    private func saveIfNeeded() async {
        guard !isSaving, savedWorkoutId == nil else { return }
        isSaving = true
        defer { isSaving = false }
        saveError = nil
        do {
            let finished = try await logger.finish(for: userId)
            savedWorkoutId = finished.id
            Task { await AthleteSession.shared.stores?.history.load(force: true) }
            guard shouldCelebrate else { return }
            if let milestone = finished.milestone { celebratingMilestone = milestone } else if logger.prHits.isEmpty { Haptics.success() } else { Haptics.heavy() }
        } catch {
            saveError = "Couldn’t save the workout. Try again when you’re connected."
        }
    }

    private func copyForStrava() {
        let exercises: [StravaExercise] = logger.exercises.enumerated().compactMap { index, exercise in
            let sets = exercise.sets.filter(\.hasData)
            guard !sets.isEmpty else { return nil }
            return StravaExercise(name: exercise.exercise.name,
                                  sets: sets.enumerated().map { StravaSet(setNumber: $0 + 1, weightLb: $1.weightLb, reps: $1.reps, isWarmup: $1.isWarmup, isEachHand: $1.isEachHand) },
                                  sortKey: logger.startedAt.addingTimeInterval(Double(index)))
        }
        UIPasteboard.general.string = formatWorkoutForStrava(title: logger.sessionName, startedAt: logger.startedAt, exercises: exercises, workoutType: logger.workoutType)
        Haptics.light()
        withAnimation(.easeInOut(duration: 0.2)) { showCopiedToast = true }
        Task {
            try? await Task.sleep(for: .seconds(2))
            withAnimation(.easeInOut(duration: 0.3)) { showCopiedToast = false }
        }
    }
}

/// How balanced a session was, from the coach's scorecard.
struct WorkoutScorecardCard: View {
    let card: WorkoutScorecard

    var body: some View {
        AtlasSection("Scorecard") {
            HStack(alignment: .center, spacing: 16) {
                Figure(value: card.overall_score.formatted(.number.precision(.fractionLength(1))), note: "of 10", isSmall: true)
                Spacer(minLength: 0)
                DotView(picture: .bar(card.overall_score / 10, .training, dots: 10, rows: 2, palette: Look.shared.palette)).frame(width: 110).accessibilityHidden(true)
            }
            VStack(spacing: 0) {
                ForEach(card.muscle_scores) { score in AtlasRow(score.group.athleteTitle, detail: score.note, value: score.score.formatted(.number.precision(.fractionLength(1)))) }
            }
            if !card.next_targets.isEmpty {
                Text("Next session").font(.headline)
                VStack(spacing: 0) { ForEach(card.next_targets) { AtlasRow($0.exerciseName, detail: $0.suggestion) } }
            }
        }
    }
}
