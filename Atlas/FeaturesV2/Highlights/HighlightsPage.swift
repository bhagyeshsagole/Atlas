import SwiftUI

extension Badge.Kind {
    var display: String {
        switch self {
        case .firstSession: "First session"
        case .sessions50: "50 sessions"
        case .sessions100: "100 sessions"
        case .sessions250: "250 sessions"
        case .volume100t: "100 tonnes lifted"
        case .volume1000t: "1,000 tonnes lifted"
        case .run100k: "100 km run"
        case .run1000k: "1,000 km run"
        case .swim50k: "50 km swum"
        case .climbedEverest: "Climbed the height of Everest"
        case .sends100: "100 sends"
        case .threeSportsWeek: "Three sports in one week"
        case .comeback: "Back in training"
        case .firstPullUp: "First pull-up"
        case .thousandPounds: "1,000 lb total"
        case .firstV5: "First V5"
        case .firstV7: "First V7"
        case .fiveKUnder20: "5 km under 20 minutes"
        case .fasterSwimPace: "Faster swim test"
        case .firstBrick: "First brick"
        case .steadySleep30: "30 nights of consistent sleep"
        case .shoeRetired: "Retired a pair after 500 miles"
        }
    }
}

extension HighlightsStore.Piece {
    var title: String {
        switch self {
        case .comparisons: "Compare totals with familiar objects"
        case .archetype: "Training type"
        case .badges: "Badges"
        case .ghost: "Compare runs with previous efforts"
        case .songs: "Session songs and mood"
        case .wrapped: "Month and year in review"
        }
    }
}

extension DotPicture {
    /// One small medal for each kind of badge. Earned ones are full.
    static func medals(_ earned: Int, of all: Int, palette: DotPalette) -> DotPicture {
        let wide = 11, high = max((all + wide - 1) / wide, 1)
        return grid(columns: wide * 3 - 1, rows: high * 3 - 1, palette: palette) { x, y in
            let index = y / 3 * wide + x / 3
            guard x % 3 < 2, y % 3 < 2, index < all else { return nil }
            return Cell(.goalStep, lit: index < earned ? 1 : 0, part: index + 1)
        }
    }
}

struct HighlightsPage: View {
    let stores: AthleteStores
    private var model: HighlightsStore { stores.highlights }
    var body: some View {
        AtlasPage {
            if model.on.contains(.badges) {
                let earned = model.badges
                PageLead(picture: .medals(earned.count, of: Badge.Kind.allCases.count, palette: Look.shared.palette), meaning: "\(earned.count) of \(Badge.Kind.allCases.count) badges earned", figure: earned.count.formatted(), note: "of \(Badge.Kind.allCases.count) badges", sentence: earned.isEmpty ? "Your first badge appears here after you log a session." : nil, tallest: 90)
                if !earned.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(earned.reversed()) { badge in
                            AtlasRow(badge.kind.display, detail: badge.earnedOn.formatted(date: .long, time: .omitted)) { Image(systemName: "medal").accessibilityHidden(true) }
                        }
                    }
                }
            }
            if model.on.contains(.archetype) {
                AtlasSection("Your last eight weeks") {
                    if let type = model.archetype { Figure(value: type.rawValue.athleteTitle, isSmall: true) }
                    else { Text("Log at least eight sessions in eight weeks to see your training type.").foregroundStyle(AtlasDesign.Ink.secondary) }
                }
            }
            if model.on.contains(.wrapped) {
                NavigationLink { TrainingReview(stores: stores) } label: { AtlasRow("Month and year in review", opens: true) }.buttonStyle(PressStyle())
            }
            if stores.sharing.scope.canEdit {
                AtlasSection("Choose what appears") {
                    ForEach(HighlightsStore.Piece.allCases, id: \.self) { piece in
                        Toggle(piece.title, isOn: Binding(get: { model.on.contains(piece) }, set: { model.set(piece, on: $0) })).frame(minHeight: 44)
                    }
                }
            }
        }.navigationTitle("Extras").navigationBarTitleDisplayMode(.inline)
    }
}

struct SessionHighlights: View {
    let stores: AthleteStores
    let workout: UUID
    var celebrate = false
    @State private var editing = false
    @State private var song = ""
    @State private var mood = ""
    @State private var moments = [MilestoneEvent]()
    @State private var acknowledged = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var model: HighlightsStore { stores.highlights }
    private var extras: Tables.ExtrasRow? { stores.history.current.extras[workout] }
    private var hasData: Bool { stores.history.current.facts.contains { $0.id == workout } }

    var body: some View {
        VStack(alignment: .leading, spacing: AtlasDesign.Space.inset) {
            if !moments.isEmpty {
                VStack(alignment: .leading, spacing: AtlasDesign.Space.tight) {
                    ForEach(moments) { moment in Label(description(moment), systemImage: "medal").font(.headline) }
                    Button("Close highlights") { moments = [] }.buttonStyle(ChipStyle())
                }
            }
            if let comparison = model.comparison(for: workout) {
                ComparisonLabel(value: comparison, fact: stores.history.current.facts.first { $0.id == workout })
            }
            if let current = stores.endurance.runs.first(where: { $0.id == workout }), model.on.contains(.ghost) {
                PreviousRun(stores: stores, current: current)
            }
            VStack(spacing: 0) {
                if model.on.contains(.songs) {
                    Button {
                        song = extras?.song ?? ""
                        mood = extras?.vibe ?? ""
                        editing = true
                    } label: {
                        AtlasRow(extras?.song ?? "Song and mood", detail: extras?.vibe, value: extras?.song == nil && extras?.vibe == nil ? "Add" : "Edit") { Image(systemName: "music.note").accessibilityHidden(true) }
                    }
                }
                NavigationLink { StudioPage(stores: stores, workout: workout) } label: {
                    AtlasRow("Create a picture in Studio", opens: true) { Image(systemName: "photo.on.rectangle").accessibilityHidden(true) }
                }
            }
            .buttonStyle(PressStyle())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: hasData, initial: true) { _, ready in
            guard ready, !acknowledged, celebrate else { return }
            let result = model.moments(for: workout)
            let policy = MotionBudgetPolicy.current(reduceMotion: reduced)
            let all = ([result.hero].compactMap { $0 } + result.rest).filter { event in
                if case .sessionDone = event.kind { return false }
                return policy.allows(event.size)
            }
            acknowledged = true
            withAnimation(policy.level == .still ? nil : .spring(duration: policy.longestTransition, bounce: 0.12)) {
                moments = all
            }
            if let hero = all.first { HapticPlayer.shared.play(hero.haptic) }
            model.markSeen(all)
        }
        .sheet(isPresented: $editing) {
            NavigationStack {
                AtlasForm {
                    TextField("Song and artist", text: $song)
                    TextField("How did it feel?", text: $mood, axis: .vertical)
                    if song.count > 200 || mood.count > 500 { Label("Use up to 200 characters for the song and 500 for your note.", systemImage: "exclamationmark.triangle").font(.footnote) }
                    FormAction("Save session notes", isReady: song.count <= 200 && mood.count <= 500 && stores.sharing.scope.canEdit) {
                        model.save(song: song.trimmed.isEmpty ? nil : song.trimmed, vibe: mood.trimmed.isEmpty ? nil : mood.trimmed, for: workout)
                        HapticPlayer.shared.play(.confirm)
                        editing = false
                    }
                }.navigationTitle("Song and mood").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { editing = false } } }
            }
            .tint(AtlasDesign.Ink.primary).presentationBackground { AtlasRoom(isCalm: true) }
        }
    }
    private func description(_ event: MilestoneEvent) -> String {
        switch event.kind {
        case let .strengthRecord(kind, id, value, previous):
            let name = stores.history.current.exercises[id]?.name ?? "Exercise"
            func amount(_ number: Double) -> String { kind == .reps ? "\(number.trainingNumber) reps" : stores.strength.displayMass(number) }
            return "\(name), \(kind.rawValue.athleteTitle.lowercased()): " + amount(value) + (previous.map { ", previously " + amount($0) } ?? "")
        case .projectSent: return "Project sent"
        case .firstSend(let grade): return "First send at \(grade)"
        case .flash(let grade): return "Flashed \(grade)"
        case .distanceRecord(let sport, let meters): return "Longest \(sport.rawValue) session: \(meters.trainingNumber) m"
        case .fastest(let meters, let seconds, _): return "\(meters.trainingNumber) m in \(Units.clock(seconds))"
        case .streak(let weeks): return "\(weeks) weeks in a row"
        case .badge(let kind): return kind.display
        case .brickDone: return "Brick complete"
        case .raceDone: return "Race finished"
        case .sessionDone: return "Session saved"
        }
    }
}

struct ComparisonLabel: View {
    let value: Comparison
    var fact: SessionFacts?
    @State private var alternative: Comparison?
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        let current = alternative ?? value
        let landmark = current.landmark
        let unit = landmark.measure == .kilograms ? "kg" : "m"
        let amount = current.count * landmark.amount
        VStack(alignment: .leading, spacing: 8) {
            Text("About \(current.count.trainingNumber) \(current.count == 1 ? landmark.name : landmark.plural)")
                .font(.title2)
            Text("\(amount.trainingNumber) \(unit) in total, \(landmark.amount.trainingNumber) \(unit) per \(landmark.name).").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
            if let url = URL(string: landmark.source) { Link("View source", destination: url).font(.subheadline).foregroundStyle(AtlasDesign.Ink.link).buttonStyle(WordsStyle()) }
            let options = Comparison.landmarks.filter {
                $0.measure == landmark.measure && $0.id != landmark.id && amount >= $0.amount && amount <= 100 * $0.amount
            }
            if fact != nil, let other = options.first {
                Button("Show another comparison") {
                    withAnimation(reduced ? nil : .snappy) { alternative = Comparison(landmark: other, count: amount / other.amount) }
                }.buttonStyle(ChipStyle())
            }
        }
    }
}

struct PreviousRun: View {
    let stores: AthleteStores
    let current: RunRecord
    var body: some View {
        let earlier = stores.highlights.ghosts(meters: current.meters).filter { $0.date < current.date }
        if current.isMeasured, let best = earlier.first, let recent = earlier.max(by: { $0.date < $1.date }) {
            DisclosureGroup("Compare earlier runs") {
                VStack(alignment: .leading, spacing: AtlasDesign.Space.inset) {
                    if let exact = earlier.first(where: { $0.meters == current.meters }),
                       let lead = Ghost.secondsAhead(meters: current.meters, seconds: current.seconds, past: [(exact.meters, exact.seconds)]) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("\(abs(lead).trainingNumber) seconds \(lead >= 0 ? "ahead of" : "behind") \(exact.date.formatted(.dateTime.month(.abbreviated).day()))").font(.title3)
                            DotView(picture: .balance(lead / 60, role: .training, palette: Look.shared.palette)).frame(maxWidth: .infinity, maxHeight: 40).accessibilityHidden(true)
                        }
                    }
                    VStack(spacing: 0) {
                        AtlasRow("Best pace", detail: "\(TrendWords.distance(best.meters / 1_000)) on \(best.date.formatted(.dateTime.month(.abbreviated).day()))", value: Units.clock(best.seconds))
                        if recent.id != best.id { AtlasRow("Most recent", detail: "\(TrendWords.distance(recent.meters / 1_000)) on \(recent.date.formatted(.dateTime.month(.abbreviated).day()))", value: Units.clock(recent.seconds)) }
                    }
                    EndurancePlot(question: "How your time changed", readings: ([current] + earlier).map { ($0.date, $0.seconds) }, value: Units.clock)
                    Text("Measured runs within 5% of this distance.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
                }
                .padding(.top, AtlasDesign.Space.related)
            }
        }
    }
}
