import SwiftUI

/// A running climbing session. The wall of tries fills up, and Try and Sent stay under the thumb.
struct ActiveBouldingView: View {
    let logger: ClimbingLoggerService
    let userId: UUID
    let onFinish: () -> Void

    @Environment(ClimbingSessionManager.self) private var climbingSession
    @Environment(\.verticalSizeClass) private var height
    @SceneStorage("atlas.climb.details") private var climbFields: Data?
    @State private var selectedGradeIndex = 4
    @State private var selectedColor: String?
    @State private var attemptCount = 1
    @State private var showDiscard = false
    @State private var showSummary = false
    @State private var handCheck = false
    @State private var pendingRemoval: ClimbAttempt?
    @State private var errorMessage: String?
    @ScaledMetric(relativeTo: .largeTitle) private var large = 72.0

    private var stores: AthleteStores? {
        guard let stores = AthleteSession.shared.stores, stores.account == userId, stores.sharing.scope.canEdit else { return nil }
        return stores
    }
    private var fields: Binding<[UUID: ClimbFields]> {
        Binding(get: {
            guard let climbFields, let values = try? JSONDecoder().decode([UUID: ClimbFields].self, from: climbFields) else { return [:] }
            let ids = Set(logger.climbs.map(\.id))
            return values.filter { ids.contains($0.key) }
        }, set: { climbFields = try? JSONEncoder().encode($0) })
    }
    private var grades: [String] { logger.gradeSystem.grades }
    private var selectedGrade: String { grades.indices.contains(selectedGradeIndex) ? grades[selectedGradeIndex] : grades.first ?? "V0" }

    var body: some View {
        NavigationStack {
            let isLow = height == .compact
            HStack(spacing: 0) {
                AtlasPage(isClear: true) {
                    wall
                    choice
                    several
                    climbs
                }
                .safeAreaInset(edge: .bottom, spacing: 0) { if !isLow { counter } }
                if isLow { ScrollView { counter }.frame(maxWidth: 345) }
            }
            .atlasRoom()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .alert("Discard this session?", isPresented: $showDiscard) {
                Button("Discard", role: .destructive) {
                    climbFields = nil
                    stores?.climbing.startSession()
                    onFinish()
                }
                Button("Keep climbing", role: .cancel) {}
            } message: { Text("The climbs you logged will be deleted.") }
            .alert("Remove this climb?", isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }), presenting: pendingRemoval) { row in
                Button("Remove climb", role: .destructive) { remove(row) }
                Button("Cancel", role: .cancel) {}
            }
        }
        .tint(AtlasDesign.Ink.primary)
        .onAppear {
            selectedGradeIndex = logger.gradeSystem.defaultGradeIndex
            if let store = stores?.climbing, let last = store.burns.burns.last, last.date < logger.startedAt { store.startSession() }
        }
        .onChange(of: logger.gradeSystem) { _, system in selectedGradeIndex = system.defaultGradeIndex }
        .sheet(isPresented: $handCheck, onDismiss: { showSummary = true }) {
            if let store = stores?.climbing { NavigationStack { HandCheckPage(store: store) { handCheck = false } }.tint(AtlasDesign.Ink.primary).presentationBackground { AtlasRoom(isCalm: true) } }
        }
        .fullScreenCover(isPresented: $showSummary) {
            BouldingSummaryView(logger: logger, fields: fields.wrappedValue) {
                showSummary = false
                climbFields = nil
                onFinish()
            }
            .presentationBackground { AtlasRoom() }
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Menu {
                Button("Keep it running", systemImage: "rectangle.portrait.and.arrow.forward") { climbingSession.minimise() }
                Button("Discard session", systemImage: "trash", role: .destructive) { showDiscard = true }
            } label: { Image(systemName: "xmark") }
            .accessibilityLabel("Leave the session").accessibilityHint("Keeps it running or discards it")
        }
        ToolbarItem(placement: .principal) { Text(logger.startedAt, style: .timer).font(.headline.monospacedDigit()).multilineTextAlignment(.center).accessibilityLabel(Text("Time in this session: \(Text(logger.startedAt, style: .timer))")) }
        ToolbarItem(placement: .confirmationAction) { Button(logger.isSaving ? "Saving" : "Finish") { Task { await finishSession() } }.disabled(logger.isSaving) }
    }

    // MARK: - The page

    private var wall: some View {
        VStack(alignment: .leading, spacing: 8) {
            DotView(picture: .climbs(logger.climbs.map { ($0.attempts, $0.result != .project) }, palette: Look.shared.palette)).frame(maxWidth: .infinity, maxHeight: 130)
                .accessibilityElement().accessibilityLabel("\(logger.climbs.count) climbs, \(logger.totalSends) sent").accessibilityAddTraits(.isImage)
            Text(logger.climbs.isEmpty ? "Every try adds a dot. A send fills its column." : ClimbWords.total(logger)).font(.title3).fixedSize(horizontal: false, vertical: true)
            if let errorMessage { Text(errorMessage).foregroundStyle(AtlasDesign.Ink.warning) }
        }
    }

    private var choice: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Text(selectedGrade).font(.system(size: large, weight: .light)).lineLimit(1).minimumScaleFactor(0.5).contentTransition(.numericText()).frame(maxWidth: .infinity, alignment: .leading).accessibilityLabel("Grade \(selectedGrade)")
                step("minus", "Easier grade", -1)
                step("plus", "Harder grade", 1)
            }
            Picker("Grade system", selection: Bindable(logger).gradeSystem) { ForEach(ClimbingGradeSystem.allCases.filter { $0 != .color }) { Text($0.displayName).tag($0) } }.pickerStyle(.segmented)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button("Any hold") { pick(nil) }.buttonStyle(ChipStyle(isOn: selectedColor == nil))
                    ForEach(HoldColor.names, id: \.self) { name in
                        Button { pick(name) } label: { HStack(spacing: 8) { HoldDot(name: name); Text(name) } }.buttonStyle(ChipStyle(isOn: selectedColor == name))
                    }
                }
                .padding(.horizontal, 20)
            }
            .padding(.horizontal, -20)
            .accessibilityElement(children: .contain).accessibilityLabel("Hold color")
        }
    }

    private func step(_ symbol: String, _ label: String, _ by: Int) -> some View {
        Button {
            withAnimation(.snappy(duration: 0.2)) { selectedGradeIndex += by }
            Haptics.selection()
        } label: { Image(systemName: symbol).font(.title3.weight(.medium)).frame(width: 56, height: 56).background(AtlasDesign.Paper.white(0.55), in: Circle()).contentShape(Circle()) }
            .buttonStyle(PressStyle()).buttonRepeatBehavior(.enabled).disabled(!grades.indices.contains(selectedGradeIndex + by)).accessibilityLabel(label)
    }

    private func pick(_ name: String?) {
        withAnimation(.smooth(duration: 0.2)) { selectedColor = name }
        Haptics.selection()
    }

    /// Several tries at once. With the counter below it stays folded.
    @ViewBuilder private var several: some View {
        if stores != nil { DisclosureGroup("Log several tries together") { together.padding(.top, 8) } } else { together }
    }

    private var together: some View {
        VStack(alignment: .leading, spacing: 12) {
            Stepper(value: $attemptCount, in: 1...99) { Text(attemptCount == 1 ? "1 try" : "\(attemptCount) tries").monospacedDigit() }
            HStack(spacing: 8) { ForEach(ClimbResult.allCases) { result in Button(result.displayName) { logResult(result) }.buttonStyle(ChipStyle()) } }
        }
    }

    @ViewBuilder private var climbs: some View {
        if !logger.climbs.isEmpty {
            AtlasSection("Climbs") {
                VStack(spacing: 0) {
                    ForEach(logger.climbs.reversed()) { climb in
                        ClimbLine(climb: climb, fields: fields.wrappedValue[climb.id])
                            .contextMenu { Button("Remove climb", systemImage: "trash", role: .destructive) { pendingRemoval = climb } }
                            .overlay(alignment: .trailing) {
                                Button("Remove \(climb.rawGrade)", systemImage: "xmark") { pendingRemoval = climb }.labelStyle(TapIcon()).foregroundStyle(AtlasDesign.Ink.secondary).buttonStyle(PressStyle())
                            }
                    }
                }
            }
        }
    }

    @ViewBuilder private var counter: some View {
        if let stores {
            BurnControls(stores: stores, logger: logger, grade: selectedGrade, color: selectedColor, fields: fields) { climbingSession.climbStateChanged() }.disabled(logger.isSaving).padding(.horizontal, 8)
        }
    }

    // MARK: - Actions

    private func remove(_ row: ClimbAttempt) {
        if logger.climbs.last?.id == row.id, fields.wrappedValue[row.id] != nil { stores?.climbing.undo() }
        fields.wrappedValue[row.id] = nil
        logger.deleteClimb(id: row.id)
        climbingSession.climbStateChanged()
    }

    private func logResult(_ result: ClimbResult) {
        errorMessage = nil
        guard !selectedGrade.isEmpty else {
            errorMessage = "Select a grade first."
            return
        }
        logger.logClimb(grade: selectedGrade, color: selectedColor, attempts: attemptCount, result: result)
        if let last = logger.climbs.last, let store = stores?.climbing {
            let outcome: ClimbOutcome = result == .project ? .attempt : result == .flash ? .flash : .send
            fields.wrappedValue[last.id] = ClimbFields(outcome: outcome)
            store.log(outcome)
        }
        climbingSession.climbStateChanged()
        withAnimation { attemptCount = 1 }   // keep grade & colour for the next climb
        Haptics.success()
    }

    private func finishSession() async {
        guard !logger.isSaving else { return }
        do {
            if let stores {
                let fields = fields.wrappedValue
                let climbs = logger.climbs.compactMap { attempt -> ClimbEntry? in
                    let extra = fields[attempt.id]
                    guard let scale = extra?.scale ?? GradeScale(rawValue: attempt.gradeSystem.rawValue) else { return nil }
                    let outcome: ClimbOutcome = extra?.outcome ?? (attempt.result == .flash ? .flash : attempt.result == .send ? .send : .attempt)
                    return ClimbEntry(id: attempt.id, session: logger.workoutId, date: attempt.loggedAt,
                                      scale: scale, grade: extra?.grade ?? attempt.grade, mode: extra?.mode,
                                      place: extra?.place, outcome: outcome, attempts: attempt.attempts,
                                      project: extra?.project, highPoint: extra?.highPoint)
                }
                if climbs.count == logger.climbs.count {
                    let routes = !climbs.isEmpty && climbs.allSatisfy { !$0.scale.isBouldering }
                    try stores.history.save(FinishedSession(id: logger.workoutId, discipline: routes ? .ropeClimbing : .bouldering,
                                                            title: logger.sessionName, start: logger.startedAt, end: .now,
                                                            seconds: logger.elapsedSeconds, climbs: climbs))
                    logger.stopTimer()
                } else {
                    // The legacy logger also accepts gym colors, outside the five grade scales.
                    let id = try await logger.saveSession(userId: userId)
                    for attempt in logger.climbs {
                        if let info = fields[attempt.id] {
                            stores.sync.save(info.write(attempt, workout: id, account: userId), in: Tables.climbWrites, id: attempt.id)
                        }
                    }
                    Task { await stores.history.load(force: true) }
                }
                handCheck = true
            } else {
                _ = try await logger.saveSession(userId: userId)
                showSummary = true
            }
            climbingSession.climbStateChanged()
        } catch {
            errorMessage = "Couldn’t save the session. Your climbs are still here. Tap Finish to try again."
        }
    }
}

/// One climb in a list: solid when it was sent, light when it is still open.
struct ClimbLine: View {
    let climb: ClimbAttempt
    var fields: ClimbFields?

    var body: some View {
        let outcome = (fields?.outcome.rawValue ?? climb.result.displayName).athleteTitle, isSent = climb.result != .project
        AtlasRow([fields?.grade ?? climb.rawGrade, climb.routeColor.map { "\($0.lowercased()) holds" }].compactMap(\.self).joined(separator: ", "), detail: "\(outcome), \(climb.attempts == 1 ? "1 try" : "\(climb.attempts) tries")") {
            PartBadge(role: .training, symbol: isSent ? "checkmark" : "arrow.up", isOn: isSent, size: 36)
        }
    }
}

enum ClimbWords {
    /// The whole session in one sentence.
    @MainActor static func total(_ logger: ClimbingLoggerService) -> String {
        let sends = logger.totalSends == 1 ? "1 send" : "\(logger.totalSends) sends", tries = logger.totalAttempts == 1 ? "1 try" : "\(logger.totalAttempts) tries"
        let top = logger.topGrade.map { ", the hardest \(ClimbingGradeSystem.baseGrade($0))" } ?? ""
        return "\(sends) in \(tries)\(top)."
    }
}

/// The colors of holds in a gym. They are facts about the wall, so they stay the same in every color set, and their name is always beside them.
enum HoldColor {
    static let names = ["White", "Yellow", "Orange", "Green", "Blue", "Red", "Purple", "Brown", "Black", "Pink"]

    static func color(_ name: String) -> Color {
        switch name.lowercased() {
        case "white": .white
        case "yellow": Tone(0xF2C230).color
        case "orange": Tone(0xE8812E).color
        case "green": Tone(0x3E9B57).color
        case "blue": Tone(0x3A74C8).color
        case "red": Tone(0xC93B3B).color
        case "purple": Tone(0x7C55B8).color
        case "brown": Tone(0x8A5A34).color
        case "black": Tone(0x1E1E1E).color
        case "pink": Tone(0xE07AA8).color
        default: Tone(0x9AA5AD).color
        }
    }
}

struct HoldDot: View {
    let name: String
    var body: some View { Circle().fill(HoldColor.color(name)).frame(width: 14, height: 14).overlay { Circle().strokeBorder(AtlasDesign.Ink.primary.opacity(0.35), lineWidth: 1) }.accessibilityHidden(true) }
}
