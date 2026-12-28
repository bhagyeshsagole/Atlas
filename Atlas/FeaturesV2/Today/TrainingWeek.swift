import SwiftUI

/// Minutes times effort of the last seven days, against the four weeks before.
struct TrainingWeek: View {
    let stores: AthleteStores
    var now = Date()
    @State private var chosen: Int?
    private static let weeks = 5

    /// The sessions of a week, counted back from today.
    private func sessions(_ back: Int) -> [SessionLoad] {
        let cal = Calendar.current
        guard let end = cal.date(byAdding: .day, value: -back * 7, to: now), let start = cal.date(byAdding: .day, value: -7, to: end) else { return [] }
        return stores.history.current.loads.filter { $0.start > start && $0.start <= end }
    }

    private func name(_ back: Int) -> String { back == 0 ? "Last seven days" : back == 1 ? "One week ago" : "\(back) weeks ago" }
    private func whole(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0))) }

    var body: some View {
        AtlasPage {
            AthleteState(state: stores.history.load, name: "training load", retry: { await stores.history.load(force: true) }) { trend in
                VStack(alignment: .leading, spacing: 16) {
                    DotChart(bars: (0..<Self.weeks).reversed().map { back in
                        let total = sessions(back).map(\.total).reduce(0, +)
                        return .init(total > 0 ? total : nil, name: name(back), text: whole(total))
                    }, role: .training, usual: 0...max(trend.usualWeek, 0.001), name: "Training load of five weeks", chosen: $chosen)
                    VStack(alignment: .leading, spacing: 4) {
                        Figure(value: whole(trend.week), note: "usual week \(whole(trend.usualWeek))")
                        Text(trend.change == .usual ? "A usual week for you." : "\(trend.change.rawValue.athleteTitle) than usual.").font(.title3)
                    }
                }
            } empty: {
                EmptyPicture(picture: .chart(Array(repeating: .init(nil, name: "", text: ""), count: Self.weeks), role: .training, palette: Look.shared.palette), sentence: "Log your training, and Atlas compares your weeks.", action: "Log a workout") {
                    AppDeepLinkRouter.shared.pendingAction = .startWorkout(type: "lift")
                }
            }
            if stores.history.state.value != nil && !stores.history.current.loads.isEmpty { week }
            if let trend = stores.history.load.value { explained(trend) }
        }
        .navigationTitle("Training load").navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private var week: some View {
        let back = chosen.map { Self.weeks - 1 - $0 } ?? 0, rows = sessions(back).sorted { $0.start > $1.start }, total = max(rows.map(\.total).reduce(0, +), 0.001)
        let sports = Dictionary(grouping: rows, by: \.discipline).mapValues { $0.map(\.total).reduce(0, +) }.sorted { $0.value > $1.value }
        AtlasSection(name(back)) {
            if rows.isEmpty { Text("No sessions recorded in this week.").foregroundStyle(AtlasDesign.Ink.secondary) }
            if sports.count > 1 { Text(sports.map { "\($0.key.displayTitle) \(Int(($0.value / total * 100).rounded()))%" }.joined(separator: ", ")).foregroundStyle(AtlasDesign.Ink.secondary) }
            VStack(spacing: 0) {
                ForEach(rows) { row in
                    NavigationLink { SessionLoadDetail(stores: stores, row: row) } label: {
                        AtlasRow(row.discipline.displayTitle, detail: WorkoutLook.when(row.start), value: whole(row.total), opens: true) {
                            DotPicture.Still(picture: .bar(row.total / max(rows.map(\.total).max() ?? 1, 0.001), .training, dots: 10, rows: 2, palette: Look.shared.palette), use: DisplayUse.now(false)).frame(width: 74).accessibilityHidden(true)
                        }
                    }
                    .buttonStyle(PressStyle())
                }
            }
        }
    }

    private func explained(_ trend: LoadTrend) -> some View {
        AtlasSection("How it adds up") {
            Text("Each session counts its minutes times its effort. Without a rating from you, Atlas uses the usual effort for that sport." + (trend.hasEstimates ? " Some sessions here use that estimate." : "")).foregroundStyle(AtlasDesign.Ink.secondary)
            let regions = stores.history.regions.sorted { $0.value > $1.value }
            if !regions.isEmpty {
                DisclosureGroup("By part of the body") { VStack(spacing: 0) { ForEach(regions, id: \.key) { AtlasRow($0.key.rawValue.athleteTitle, value: whole($0.value)) } } }
            }
        }
    }
}

private struct SessionLoadDetail: View {
    let stores: AthleteStores
    let row: SessionLoad
    var body: some View {
        AtlasPage {
            PageLead(picture: .minutes(Int(row.minutes.rounded()), palette: Look.shared.palette), meaning: "\(Int(row.minutes.rounded())) minutes", figure: row.total.formatted(.number.precision(.fractionLength(0))), note: "load",
                     sentence: "\(Words.minutes(Int(row.minutes.rounded()))) at \(row.effort.map { "effort \($0.formatted())" } ?? "an estimated effort").", tallest: 120)
            VStack(spacing: 0) {
                AtlasRow("When", value: WorkoutLook.when(row.start))
                AtlasRow("Effort", value: row.effort?.formatted() ?? "Estimated")
                StrapRecordLink(stores: stores, start: row.start, seconds: row.minutes * 60)
                if let item = WorkoutFeedService.shared.feedItems.first(where: { $0.id == row.id }) {
                    NavigationLink {
                        WorkoutDetailView(item: item, userId: stores.account) { Task { await stores.history.load(force: true) } }
                    } label: { AtlasRow("The whole workout", opens: true) }.buttonStyle(PressStyle())
                }
            }
        }
        .navigationTitle(stores.history.current.workouts.first { $0.id == row.id }?.title ?? row.discipline.displayTitle).navigationBarTitleDisplayMode(.inline)
    }
}

/// A word about training on top of a hard session or a mode, in the workout picker.
struct SessionOverlap: View {
    let stores: AthleteStores
    let movements: [Movement]

    var body: some View {
        let plan = SessionPlan(discipline: .lifting, regions: Set(movements.flatMap(\.regions)), isHard: true)
        if let change = stores.recovery.change(for: plan) {
            switch change {
            case .rest: Text("Sick mode is on. Consider taking the day off.")
            case .soften(let area): Text("Consider a lighter session for your \(area.rawValue.athleteTitle.lowercased()).")
            case .minimalEquipment: Text("Consider exercises that need less equipment.")
            }
        }
        ForEach(stores.history.interference(with: plan), id: \.region) { clash in
            if let session = stores.history.current.loads.first(where: { $0.id == clash.source }) {
                NavigationLink {
                    SessionLoadDetail(stores: stores, row: session)
                } label: {
                    Text("\(clash.region.rawValue.athleteTitle) worked hard during \(clash.sourceDiscipline.displayTitle.lowercased()) \(clash.hoursAgo.formatted(.number.precision(.fractionLength(0)))) hours ago.")
                        .font(.subheadline).multilineTextAlignment(.leading)
                }
            }
        }
    }
}
