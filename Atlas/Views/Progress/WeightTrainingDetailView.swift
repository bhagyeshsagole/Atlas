import SwiftUI
import AppIntents
import Auth

/// Muscle groups, their exercises, and one exercise with its history and target.
struct WeightTrainingDetailView: View {
    @Bindable var vm: ProgressViewModel
    @Environment(AuthViewModel.self) private var auth
    @Environment(\.dismiss) private var dismiss

    private var userId: UUID? {
        guard case .authenticated(let user) = auth.authState else { return nil }
        return user.id
    }

    var body: some View {
        NavigationStack {
            MuscleGroupListView(vm: vm, userId: userId)
                .navigationTitle("Lifting").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .tint(AtlasDesign.Ink.primary)
    }
}

// MARK: - Muscle groups

struct MuscleGroupListView: View {
    let vm: ProgressViewModel
    let userId: UUID?

    var body: some View {
        let groups = vm.muscleGroups(), palette = Look.shared.palette
        let trained = Set(groups.map { $0.name.lowercased() })
        let body = DotPicture.body(palette: palette) { DotPicture.Cell(.training, lit: trained.contains($0) ? 1 : 0) }
        AtlasPage {
            if groups.isEmpty {
                EmptyPicture(picture: body, sentence: "Log a lift, and its muscle group shows up here.")
            } else {
                PageLead(picture: body, meaning: "Muscle groups you trained: " + groups.map(\.name).joined(separator: ", "), sentence: "\(groups.count) muscle \(groups.count == 1 ? "group" : "groups") with \(groups.map(\.exerciseCount).reduce(0, +)) exercises.", tallest: 280)
                VStack(spacing: 0) {
                    ForEach(groups, id: \.name) { group in
                        NavigationLink(value: group.name) { AtlasRow(group.name.athleteTitle, detail: "\(group.exerciseCount) \(group.exerciseCount == 1 ? "exercise" : "exercises")", opens: true) }.buttonStyle(PressStyle())
                    }
                }
            }
        }
        .navigationDestination(for: String.self) { ExerciseListView(vm: vm, muscleGroup: $0, userId: userId) }
    }
}

// MARK: - Exercises of one group

struct ExerciseListView: View {
    let vm: ProgressViewModel
    let muscleGroup: String
    let userId: UUID?
    @Environment(UserPreferences.self) private var prefs

    var body: some View {
        let exercises = vm.exercises(forMuscleGroup: muscleGroup)
        AtlasPage {
            VStack(spacing: 0) {
                ForEach(exercises) { item in
                    NavigationLink(value: item.id) {
                        AtlasRow(item.name, detail: [item.trend.shortLabel, item.lastHitDate.map { "last \(WorkoutLook.when($0).lowercasedFirst)" }].compactMap(\.self).joined(separator: ", "),
                                 value: prefs.displayWeight(item.currentWeightLb), opens: true) {
                            DotPicture.Still(picture: .bar(item.progressFraction, .training, dots: 10, rows: 2, palette: Look.shared.palette), use: DisplayUse.now(false)).frame(width: 74)
                                .accessibilityLabel("\(Int((item.progressFraction * 100).rounded()))% of \(prefs.displayWeight(item.targetWeightLb))")
                        }
                    }
                    .buttonStyle(PressStyle())
                }
            }
            Text("The dots show how close your best set is to your target.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
        }
        .navigationTitle(muscleGroup.athleteTitle).navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: UUID.self) { id in
            if let item = exercises.first(where: { $0.id == id }) { ExerciseDetailView(vm: vm, item: item, userId: userId) }
        }
    }
}

// MARK: - One exercise

struct ExerciseDetailView: View {
    let vm: ProgressViewModel
    let item: ExerciseProgressItem
    let userId: UUID?

    @Environment(UserPreferences.self) private var prefs
    @State private var showGoalSheet = false
    @State private var refreshTrigger = UUID()
    @State private var aiInsight: String?
    @State private var isLoadingInsight = false
    @State private var aiInsightDate: Date?

    private var currentItem: ExerciseProgressItem { vm.exerciseProgressItem(exerciseId: item.id) ?? item }

    var body: some View {
        let history = vm.exerciseHistory(exerciseId: currentItem.id)
        AtlasPage {
            PageLead(picture: .trend(history.map(\.maxWeightLb), palette: Look.shared.palette),
                     meaning: "Best set of the last \(min(history.count, DotPicture.trendLength)) sessions", figure: prefs.displayWeight(currentItem.currentWeightLb), note: "best set", sentence: sentence(history))
            goal
            if !history.isEmpty { sessions(history) }
            insight(history.count)
        }
        .navigationTitle(currentItem.name).navigationBarTitleDisplayMode(.inline)
        .appEntityIdentifier(EntityIdentifier(for: ExerciseEntity.self, identifier: currentItem.id))
        .sheet(isPresented: $showGoalSheet) {
            TargetWeightSheet(vm: vm, item: currentItem, userId: userId) { refreshTrigger = UUID() }
        }
        .task(id: refreshTrigger) {
            guard let uid = userId else { return }
            await vm.refreshGoal(exerciseId: currentItem.id, userId: uid)
        }
        // A stored text only. Nothing is sent until someone asks.
        .task { await loadCachedInsight() }
    }

    private func sentence(_ history: [ExerciseHistorySession]) -> String {
        guard let last = history.last else { return "Log this exercise to see how it goes." }
        if history.count > 1, sessionSetPR(last, in: history) { return "Your last session set a new best." }
        return last.maxWeightLb >= currentItem.currentWeightLb ? "Your last session reached your best weight again." : "Your last session went up to \(prefs.displayWeight(last.maxWeightLb))."
    }

    private var goal: some View {
        AtlasPanel {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Target \(prefs.displayWeight(currentItem.targetWeightLb))").font(.headline)
                    Text("\(Int((currentItem.progressFraction * 100).rounded()))% of the way there").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
                }
                Spacer()
                Button("Change") { showGoalSheet = true }.buttonStyle(ChipStyle())
            }
        }
    }

    private func sessions(_ history: [ExerciseHistorySession]) -> some View {
        AtlasSection("Last sessions") {
            VStack(spacing: 0) {
                ForEach(Array(history.reversed().prefix(8).enumerated()), id: \.offset) { _, session in
                    let isBest = sessionSetPR(session, in: history)
                    AtlasRow(WorkoutLook.when(session.date) + (isBest ? ", new best" : ""), detail: session.sets.map { "\(prefs.displayWeightShort($0.weightLb)) × \($0.reps)" }.joined(separator: ", ")
                             + ". \(session.totalReps) reps, \(prefs.displayWeight(session.totalVolumeLb)) in all", value: prefs.displayWeight(session.maxWeightLb))
                }
            }
            Text("Each column is the best set of one session, the warm one is your best. The scale starts just under your lowest session.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
        }
    }

    // MARK: Written look by AI

    private func insight(_ count: Int) -> some View {
        AtlasSection("What stands out") {
            VStack(alignment: .leading, spacing: 12) {
                if isLoadingInsight {
                    Text("Reading your sessions").foregroundStyle(AtlasDesign.Ink.secondary)
                } else if let aiInsight, !aiInsight.isEmpty {
                    Text(aiInsight).fixedSize(horizontal: false, vertical: true)
                    if let aiInsightDate { Text("Written \(aiInsightDate.formatted(.relative(presentation: .named)))").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary) }
                } else if count < 3 {
                    Text("After \(3 - count) more \(3 - count == 1 ? "session" : "sessions"), AI can say what stands out.").foregroundStyle(AtlasDesign.Ink.secondary)
                }
                if count >= 3, !isLoadingInsight {
                    Button(aiInsight?.isEmpty == false ? "Look again" : "Ask AI about this exercise") { Task { await generateInsight() } }.buttonStyle(ChipStyle())
                }
            }
        }
    }

    /// Load cached insight on appear — no API call.
    private func loadCachedInsight() async {
        guard let uid = userId else { return }
        guard vm.exerciseSessionsForAI(exerciseId: currentItem.id).sessions.count >= 3 else { return }
        // Fetch cached from Supabase (no regeneration)
        let cached = await AIService.shared.fetchCachedExerciseInsight(exerciseId: currentItem.id, userId: uid)
        if let text = cached?.content {
            aiInsight = AIService.stripMarkdown(text)
            aiInsightDate = cached?.date
        }
    }

    /// Generate (or regenerate) via API — called on button tap.
    private func generateInsight() async {
        guard let uid = userId else { return }
        let (sessions, lastSetDate) = vm.exerciseSessionsForAI(exerciseId: currentItem.id)
        guard sessions.count >= 3 else { return }
        isLoadingInsight = true
        let raw = await AIService.shared.exerciseAnalysis(
            userId: uid,
            exerciseId: currentItem.id,
            exerciseName: currentItem.name,
            sessions: sessions,
            lastSetDate: lastSetDate
        )
        aiInsight = raw.map { AIService.stripMarkdown($0) }
        aiInsightDate = raw != nil ? Date() : aiInsightDate
        isLoadingInsight = false
    }

    private func sessionSetPR(_ session: ExerciseHistorySession, in history: [ExerciseHistorySession]) -> Bool {
        guard let top = session.sets.max(by: { ($0.weightLb, $0.reps) < ($1.weightLb, $1.reps) }) else { return false }
        let prior = history.filter { $0.date < session.date }.flatMap(\.sets)
        guard let priorTop = prior.max(by: { ($0.weightLb, $0.reps) < ($1.weightLb, $1.reps) }) else { return true }
        return (top.weightLb, top.reps) > (priorTop.weightLb, priorTop.reps)
    }
}

private struct TargetWeightSheet: View {
    let vm: ProgressViewModel
    let item: ExerciseProgressItem
    let userId: UUID?
    let saved: () -> Void
    @Environment(UserPreferences.self) private var prefs
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""
    @State private var isSaving = false
    @State private var failed = false
    @FocusState private var isTyping: Bool
    private var target: Double? { TypedNumber.value(input).flatMap { $0 > 0 ? $0 : nil } }

    var body: some View {
        NavigationStack {
            AtlasPage {
                VStack(alignment: .leading, spacing: 12) {
                    TextField("Weight in \(prefs.weightUnitLabel)", text: $input).font(.largeTitle.weight(.light).monospacedDigit()).keyboardType(.decimalPad).focused($isTyping)
                    Rectangle().fill(AtlasDesign.Ink.rule).frame(height: 0.5)
                    Text("In \(prefs.weightUnitLabel). Your best set so far is \(prefs.displayWeight(item.currentWeightLb)).").foregroundStyle(AtlasDesign.Ink.secondary)
                    if failed { Text("Couldn’t save this target. Try again when you’re connected.").foregroundStyle(AtlasDesign.Ink.warning) }
                    else if !input.isEmpty && target == nil { Text("Enter a weight above zero.").foregroundStyle(AtlasDesign.Ink.warning) }
                }
                Button(isSaving ? "Saving" : "Save target", action: save).buttonStyle(AtlasActionStyle(emphasis: .primary, showsProgress: isSaving)).disabled(target == nil || isSaving)
            }
            .navigationTitle("Target weight").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .tint(AtlasDesign.Ink.primary)
        .presentationDetents([.medium, .large]).presentationBackground { AtlasRoom(isCalm: true) }
        .onAppear { input = prefs.displayWeightShort(item.targetWeightLb); isTyping = true }
    }

    private func save() {
        guard !isSaving, let target, let userId else { return }
        isSaving = true
        Task {
            let done = await vm.setGoal(exerciseId: item.id, targetWeightLb: prefs.weightUnit == "kg" ? target / WeightConversion.kgPerLb : target, userId: userId)
            isSaving = false
            failed = !done
            if done { saved(); dismiss() }
        }
    }
}
