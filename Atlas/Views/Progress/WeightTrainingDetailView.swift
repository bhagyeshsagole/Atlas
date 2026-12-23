import SwiftUI
import AppIntents
import Auth

// MARK: - WeightTrainingDetailView
// 3-level NavigationStack drill-down:
// L1: Muscle group list → L2: Exercises in group → L3: Exercise history + goal setting

struct WeightTrainingDetailView: View {

    @Bindable var vm: ProgressViewModel
    @Environment(AuthViewModel.self) private var auth
    @Environment(\.dismiss) private var dismiss

    private var userId: UUID? {
        guard case .authenticated(let user) = auth.authState else { return nil }
        return user.id
    }

    private let accent = Color(hex: "30D158")

    var body: some View {
        NavigationStack {
            MuscleGroupListView(vm: vm, accent: accent, userId: userId)
                .navigationTitle("Weight Training")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button { dismiss() } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 20))
                                .foregroundStyle(Theme.textSecondary)
                                .symbolRenderingMode(.hierarchical)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .atlasBackground()
        }
    }
}

// MARK: - L1: Muscle Group List

struct MuscleGroupListView: View {

    let vm: ProgressViewModel
    let accent: Color
    let userId: UUID?

    var body: some View {
        let groups = vm.muscleGroups()

        ScrollView {
            VStack(spacing: Theme.Spacing.sm) {
                Spacer().frame(height: Theme.Spacing.xs)

                if groups.isEmpty {
                    emptyState
                } else {
                    ForEach(groups, id: \.name) { group in
                        NavigationLink(value: group.name) {
                            muscleGroupCard(group: group)
                        }
                        .buttonStyle(.plain)
                    }
                }

                Spacer().frame(height: Theme.Spacing.xxl)
            }
            .padding(.horizontal, Theme.Spacing.md)
        }
        .atlasBackground()
        .navigationDestination(for: String.self) { groupName in
            ExerciseListView(vm: vm, muscleGroup: groupName, accent: accent, userId: userId)
        }
    }

    private var emptyState: some View {
        GlassEffectContainer {
            VStack(spacing: Theme.Spacing.sm) {
                Image(systemName: "dumbbell.fill")
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(accent.opacity(0.6))
                Text("No lifting data yet")
                    .font(Theme.Font.headline)
                    .foregroundStyle(Theme.textPrimary)
                Text("Log weight training sessions to track your progress by muscle group.")
                    .font(Theme.Font.callout)
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .padding(Theme.Spacing.xl)
            .frame(maxWidth: .infinity)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
        }
    }

    private func muscleGroupCard(group: (name: String, exerciseCount: Int)) -> some View {
        HStack(spacing: Theme.Spacing.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text(group.name)
                    .font(Theme.Font.rounded(16, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text("\(group.exerciseCount) exercise\(group.exerciseCount == 1 ? "" : "s")")
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.textSecondary)
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.textSecondary.opacity(0.5))
        }
        .padding(Theme.Spacing.md)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                .fill(Color(hex: "2C2C2E"))
        )
    }
}

// MARK: - L2: Exercises in a Muscle Group

struct ExerciseListView: View {

    let vm: ProgressViewModel
    let muscleGroup: String
    let accent: Color
    let userId: UUID?

    @Environment(UserPreferences.self) private var prefs

    var body: some View {
        let exercises = vm.exercises(forMuscleGroup: muscleGroup)

        ScrollView {
            VStack(spacing: Theme.Spacing.sm) {
                Spacer().frame(height: Theme.Spacing.xs)

                ForEach(exercises) { item in
                    NavigationLink(value: item.id) {
                        exerciseCard(item: item)
                    }
                    .buttonStyle(.plain)
                }

                Spacer().frame(height: Theme.Spacing.xxl)
            }
            .padding(.horizontal, Theme.Spacing.md)
        }
        .atlasBackground()
        .navigationTitle(muscleGroup.capitalized)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: UUID.self) { exerciseId in
            if let item = exercises.first(where: { $0.id == exerciseId }) {
                ExerciseDetailView(vm: vm, item: item, accent: accent, userId: userId)
            }
        }
    }

    private func exerciseCard(item: ExerciseProgressItem) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            HStack {
                Text(item.name)
                    .font(Theme.Font.rounded(16, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                trendBadge(trend: item.trend)
            }

            HStack(spacing: Theme.Spacing.lg) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Current")
                        .font(Theme.Font.micro)
                        .foregroundStyle(Theme.textSecondary)
                    Text(prefs.displayWeight(item.currentWeightLb))
                        .font(Theme.Font.rounded(18, weight: .bold))
                        .foregroundStyle(accent)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Goal")
                        .font(Theme.Font.micro)
                        .foregroundStyle(Theme.textSecondary)
                    Text(prefs.displayWeight(item.targetWeightLb))
                        .font(Theme.Font.rounded(18, weight: .bold))
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary.opacity(0.5))
            }

            // Progress bar
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color.white.opacity(0.08))
                        .frame(height: 6)
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(accent)
                        .frame(width: max(6, geo.size.width * item.progressFraction), height: 6)
                }
            }
            .frame(height: 6)

            if let last = item.lastHitDate {
                Text("Last logged \(RelativeDateTimeFormatter().localizedString(for: last, relativeTo: Date()))")
                    .font(Theme.Font.micro)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(Theme.Spacing.md)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                .fill(Color(hex: "2C2C2E"))
        )
    }

    @ViewBuilder
    private func trendBadge(trend: ProgressTrend) -> some View {
        let color: Color = trend == .improving ? Color(hex: "30D158") : (trend == .declining ? Color(hex: "FF453A") : Theme.textSecondary)
        HStack(spacing: 3) {
            Image(systemName: trend.symbol)
                .font(.system(size: 10, weight: .bold))
            Text(trend.shortLabel)
                .font(Theme.Font.micro)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(color.opacity(0.15), in: Capsule())
    }
}

// MARK: - L3: Exercise History + Goal Setting

struct ExerciseDetailView: View {

    let vm: ProgressViewModel
    let item: ExerciseProgressItem
    let accent: Color
    let userId: UUID?

    @Environment(UserPreferences.self) private var prefs
    @State private var showGoalSheet = false
    @State private var goalInput: String = ""
    @State private var isSavingGoal = false
    @State private var refreshTrigger = UUID()

    // AI Analysis
    @State private var aiInsight: String? = nil
    @State private var isLoadingInsight = false
    @State private var aiInsightDate: Date? = nil

    private var currentItem: ExerciseProgressItem {
        vm.exerciseProgressItem(exerciseId: item.id) ?? item
    }

    var body: some View {
        let history = vm.exerciseHistory(exerciseId: currentItem.id)

        ScrollView {
            VStack(spacing: Theme.Spacing.lg) {
                Spacer().frame(height: Theme.Spacing.xs)

                // Hero stats
                heroCard

                // Goal card
                goalCard

                // History chart / session list
                if !history.isEmpty {
                    historySection(history: history)
                }

                // AI Insight
                aiInsightSection

                Spacer().frame(height: Theme.Spacing.xxl)
            }
            .padding(.horizontal, Theme.Spacing.md)
        }
        .atlasBackground()
        .navigationTitle(currentItem.name)
        .appEntityIdentifier(EntityIdentifier(for: ExerciseEntity.self, identifier: currentItem.id))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showGoalSheet) {
            goalEntrySheet
        }
        .task(id: refreshTrigger) {
            guard let uid = userId else { return }
            await vm.refreshGoal(exerciseId: currentItem.id, userId: uid)
        }
        .task {
            // Load cached insight on appear (no API call if cached)
            await loadCachedInsight()
        }
    }

    // MARK: AI Insight

    private var aiInsightSection: some View {
        let sessionCount = vm.exerciseHistory(exerciseId: currentItem.id).count
        return VStack(spacing: Theme.Spacing.sm) {
            GlassEffectContainer {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(accent)
                        Text("ATLAS INSIGHT")
                            .font(Theme.Font.micro)
                            .foregroundStyle(Theme.textSecondary)
                        Spacer()
                        if let insight = aiInsight, !insight.isEmpty {
                            Button {
                                Task { await generateInsight() }
                            } label: {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            .buttonStyle(.plain)
                            .disabled(isLoadingInsight)
                        }
                    }

                    if isLoadingInsight {
                        HStack(spacing: Theme.Spacing.sm) {
                            ProgressView().tint(accent).scaleEffect(0.8)
                            Text("Analyzing…")
                                .font(Theme.Font.callout)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    } else if let insight = aiInsight, !insight.isEmpty {
                        Text(insight)
                            .font(Theme.Font.callout)
                            .foregroundStyle(Theme.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let date = aiInsightDate {
                            Text("Updated \(date.formatted(.relative(presentation: .named)))")
                                .font(Theme.Font.micro)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    } else if sessionCount < 3 {
                        Text("Log \(max(0, 3 - sessionCount)) more session\(3 - sessionCount == 1 ? "" : "s") to unlock AI analysis")
                            .font(Theme.Font.callout)
                            .foregroundStyle(Theme.textSecondary)
                    } else {
                        Button {
                            Task { await generateInsight() }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 13, weight: .semibold))
                                Text("Get Atlas Insight")
                                    .font(Theme.Font.callout)
                            }
                            .foregroundStyle(accent)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Theme.Spacing.md)
                .glassEffect(.regular.tint(accent.opacity(0.04)), in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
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

    // MARK: Hero

    private var heroCard: some View {
        let history = vm.exerciseHistory(exerciseId: currentItem.id)
        let lastTopSet = history.last?.maxWeightLb
        return GlassEffectContainer {
            HStack(spacing: 0) {
                statColumn(label: "Best", value: prefs.displayWeight(currentItem.currentWeightLb), color: accent)
                Divider().background(Theme.textSecondary.opacity(0.15)).frame(height: 40)
                if let last = lastTopSet {
                    statColumn(label: "Last", value: prefs.displayWeight(last), color: last >= currentItem.currentWeightLb ? accent : Theme.textSecondary)
                    Divider().background(Theme.textSecondary.opacity(0.15)).frame(height: 40)
                }
                statColumn(label: "Goal", value: prefs.displayWeight(currentItem.targetWeightLb), color: Theme.textSecondary)
                Divider().background(Theme.textSecondary.opacity(0.15)).frame(height: 40)
                statColumn(label: "Progress", value: String(format: "%.0f%%", currentItem.progressFraction * 100), color: accent)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Theme.Spacing.md)
            .glassEffect(.regular.tint(accent.opacity(0.05)), in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
        }
    }

    private func statColumn(label: String, value: String, color: Color) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(Theme.Font.rounded(22, weight: .bold))
                .foregroundStyle(color)
            Text(label)
                .font(Theme.Font.micro)
                .foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Goal Card

    private var goalCard: some View {
        VStack(spacing: Theme.Spacing.sm) {
            Text("GOAL")
                .font(Theme.Font.micro)
                .foregroundStyle(Theme.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Theme.Spacing.xs)

            GlassEffectContainer {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Target: \(prefs.displayWeight(currentItem.targetWeightLb))")
                            .font(Theme.Font.rounded(16, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                        Text(String(format: "%.0f%% of the way there", currentItem.progressFraction * 100))
                            .font(Theme.Font.callout)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    Button("Set Goal") {
                        goalInput = prefs.displayWeightShort(currentItem.targetWeightLb)
                        showGoalSheet = true
                    }
                    .font(Theme.Font.rounded(14, weight: .semibold))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(accent.opacity(0.15), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .padding(Theme.Spacing.md)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
            }
        }
    }

    // MARK: History

    private func historySection(history: [ExerciseHistorySession]) -> some View {
        VStack(spacing: Theme.Spacing.sm) {
            Text("RECENT SESSIONS")
                .font(Theme.Font.micro)
                .foregroundStyle(Theme.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Theme.Spacing.xs)

            // Mini sparkline chart
            if history.count >= 2 {
                sparklineCard(history: history)
            }

            // Session list
            GlassEffectContainer {
                VStack(spacing: 0) {
                    ForEach(Array(history.reversed().prefix(8).enumerated()), id: \.offset) { idx, session in
                        if idx > 0 {
                            Divider()
                                .background(Theme.textSecondary.opacity(0.12))
                                .padding(.horizontal, Theme.Spacing.md)
                        }
                        sessionRow(session: session, isPR: sessionSetPR(session, in: history))
                    }
                }
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
            }
        }
    }

    private func sparklineCard(history: [ExerciseHistorySession]) -> some View {
        GlassEffectContainer {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                Text("Weight progression")
                    .font(Theme.Font.callout)
                    .foregroundStyle(Theme.textSecondary)

                GeometryReader { geo in
                    let weights = history.map(\.maxWeightLb)
                    let minW = weights.min() ?? 0
                    let maxW = max((weights.max() ?? 1), minW + 1)
                    let range = maxW - minW
                    let step = geo.size.width / CGFloat(max(history.count - 1, 1))

                    ZStack {
                        // Gradient fill
                        Path { path in
                            for (i, w) in weights.enumerated() {
                                let x = CGFloat(i) * step
                                let y = geo.size.height * (1 - CGFloat((w - minW) / range))
                                if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
                                else { path.addLine(to: CGPoint(x: x, y: y)) }
                            }
                            let lastX = CGFloat(weights.count - 1) * step
                            path.addLine(to: CGPoint(x: lastX, y: geo.size.height))
                            path.addLine(to: CGPoint(x: 0, y: geo.size.height))
                            path.closeSubpath()
                        }
                        .fill(LinearGradient(
                            colors: [accent.opacity(0.3), accent.opacity(0.02)],
                            startPoint: .top,
                            endPoint: .bottom
                        ))

                        // Line
                        Path { path in
                            for (i, w) in weights.enumerated() {
                                let x = CGFloat(i) * step
                                let y = geo.size.height * (1 - CGFloat((w - minW) / range))
                                if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
                                else { path.addLine(to: CGPoint(x: x, y: y)) }
                            }
                        }
                        .stroke(accent, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))

                        // Last point dot
                        if let lastW = weights.last {
                            let x = CGFloat(weights.count - 1) * step
                            let y = geo.size.height * (1 - CGFloat((lastW - minW) / range))
                            Circle()
                                .fill(accent)
                                .frame(width: 8, height: 8)
                                .position(x: x, y: y)
                        }
                    }
                }
                .frame(height: 72)
            }
            .padding(Theme.Spacing.md)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
        }
    }

    private func sessionRow(session: ExerciseHistorySession, isPR: Bool) -> some View {
        let volStr = prefs.weightUnit == "kg"
            ? String(format: "%.0f kg vol", session.totalVolumeLb * WeightConversion.kgPerLb)
            : String(format: "%.0f lb vol", session.totalVolumeLb)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(session.date.ordinalString())
                    .font(Theme.Font.callout)
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                HStack(spacing: Theme.Spacing.sm) {
                    Text(prefs.displayWeight(session.maxWeightLb))
                        .font(Theme.Font.rounded(15, weight: .semibold))
                        .foregroundStyle(accent)
                    Text("· \(session.totalReps) reps")
                        .font(Theme.Font.callout)
                        .foregroundStyle(Theme.textSecondary)
                }
                Text(volStr)
                    .font(Theme.Font.micro)
                    .foregroundStyle(Theme.textSecondary.opacity(0.7))
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(session.sets.enumerated()), id: \.offset) { index, set in
                        Text("\(prefs.displayWeightShort(set.weightLb))×\(set.reps)")
                            .font(Theme.Font.micro)
                            .foregroundStyle(accent)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(accent.opacity(0.12), in: Capsule())
                    }
                    if isPR, let top = session.sets.max(by: { ($0.weightLb, $0.reps) < ($1.weightLb, $1.reps) }) {
                        Text("→ \(prefs.displayWeight(top.weightLb)) × \(top.reps) PR")
                            .font(Theme.Font.micro)
                            .foregroundStyle(Theme.readinessGreen)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Theme.readinessGreen.opacity(0.14), in: Capsule())
                    }
                }
            }
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, 14)
    }

    private func sessionSetPR(_ session: ExerciseHistorySession, in history: [ExerciseHistorySession]) -> Bool {
        guard let top = session.sets.max(by: { ($0.weightLb, $0.reps) < ($1.weightLb, $1.reps) }) else { return false }
        let prior = history.filter { $0.date < session.date }.flatMap(\.sets)
        guard let priorTop = prior.max(by: { ($0.weightLb, $0.reps) < ($1.weightLb, $1.reps) }) else { return true }
        return (top.weightLb, top.reps) > (priorTop.weightLb, priorTop.reps)
    }

    // MARK: Goal Entry Sheet

    private var goalEntrySheet: some View {
        NavigationStack {
            VStack(spacing: Theme.Spacing.lg) {
                Spacer().frame(height: Theme.Spacing.sm)

                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    Text("TARGET WEIGHT")
                        .font(Theme.Font.micro)
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.horizontal, Theme.Spacing.xs)

                    TextField("e.g. 225", text: $goalInput)
                        .font(Theme.Font.rounded(18, weight: .semibold))
                        .keyboardType(.decimalPad)
                        .padding(Theme.Spacing.md)
                        .background(Color(hex: "2C2C2E"), in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
                        .foregroundStyle(Theme.textPrimary)
                }

                Text("Set a target weight in \(prefs.weightUnitLabel) for \(currentItem.name). Your current max is \(prefs.displayWeight(currentItem.currentWeightLb)).")
                    .font(Theme.Font.callout)
                    .foregroundStyle(Theme.textSecondary)

                Button {
                    guard let targetInput = Double(goalInput), targetInput > 0, let uid = userId else { return }
                    let targetLb = prefs.weightUnit == "kg" ? (targetInput / WeightConversion.kgPerLb) : targetInput
                    isSavingGoal = true
                    Task {
                        let saved = await vm.setGoal(exerciseId: currentItem.id, targetWeightLb: targetLb, userId: uid)
                        isSavingGoal = false
                        if saved {
                            showGoalSheet = false
                            refreshTrigger = UUID()
                        }
                    }
                } label: {
                    HStack {
                        if isSavingGoal {
                            ProgressView().tint(.black)
                        } else {
                            Text("Save Goal")
                                .font(Theme.Font.rounded(16, weight: .bold))
                        }
                    }
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(accent, in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
                }
                .disabled(Double(goalInput) == nil || isSavingGoal)

                Spacer()
            }
            .padding(.horizontal, Theme.Spacing.md)
            .atlasBackground()
            .navigationTitle("Set Goal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { showGoalSheet = false }
                        .foregroundStyle(Theme.textSecondary)
                }
            }
        }
        .presentationDetents([.medium])
        .presentationBackground(Theme.background)
    }
}
