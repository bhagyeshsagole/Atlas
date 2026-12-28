import SwiftUI

extension GradeScale {
    var label: String {
        switch self {
        case .yds: "YDS"
        case .vScale: "V scale"
        default: rawValue.capitalized
        }
    }
    var choices: [String] {
        if self == .font { return ClimbingGradeSystem.font.grades }
        return Self.levels(bouldering: isBouldering).map(name).reduce(into: []) { list, item in
            if !list.contains(item) { list.append(item) }
        }
    }
}

struct GradeSettings: View {
    @Bindable var climbing: ClimbingStore

    var body: some View {
        AtlasForm {
            Picker("Boulders", selection: $climbing.boulderScale) {
                ForEach(GradeScale.allCases.filter(\.isBouldering)) { Text($0.label).tag($0) }
            }
            Picker("Routes", selection: $climbing.ropeScale) {
                ForEach(GradeScale.allCases.filter { !$0.isBouldering }) { Text($0.label).tag($0) }
            }
            Text("Grade conversions are approximate. Your log keeps the original grade.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
        }.navigationTitle("Grade scales").navigationBarTitleDisplayMode(.inline)
    }
}

struct GradePage: View {
    let stores: AthleteStores
    @State private var boulders = true
    @State private var place: ClimbPlace? = .indoor
    @State private var selected: Int?
    private var store: ClimbingStore { stores.climbing }
    private var scale: GradeScale { boulders ? store.boulderScale : store.ropeScale }
    private var canEdit: Bool { stores.sharing.scope.canEdit }

    var body: some View {
        AtlasPage {
            VStack(spacing: AtlasDesign.Space.tight) {
                Picker("Climbs", selection: $boulders) {
                    Text("Boulders").tag(true)
                    Text("Routes").tag(false)
                }
                Picker("Location", selection: $place) {
                    Text("Gym").tag(ClimbPlace.indoor as ClimbPlace?)
                    Text("Rock").tag(ClimbPlace.outdoor as ClimbPlace?)
                    Text("Unspecified").tag(nil as ClimbPlace?)
                }
            }
            .pickerStyle(.segmented)
            AthleteState(state: store.pyramid(scale, place: place), name: "climbs", retry: { await stores.history.load(force: true) }) { pyramid in
                if let top = pyramid.hardest { wall(pyramid, top) }
            } empty: {
                EmptyPicture(picture: .wall([(0, 0), (0, 0), (0, 0), (0, 0)], palette: Look.shared.palette), sentence: "Log a climb with a grade, and your sends stack up here.")
            }
            VStack(spacing: 0) {
                NavigationLink { ProjectShelf(stores: stores) } label: { AtlasRow("Projects", value: store.projects.isEmpty ? nil : store.projects.count { !$0.project.archived }.formatted(), opens: true) }
                if canEdit {
                    NavigationLink { HangPage(stores: stores) } label: { AtlasRow("Hang timer", opens: true) }
                    NavigationLink { HandCheckPage(store: store) } label: { AtlasRow("Hand checks", detail: "Skin, fingers and forearms", opens: true) }
                    NavigationLink { GradeSettings(climbing: store) } label: { AtlasRow("Grade scales", value: scale.label, opens: true) }
                }
            }
            .buttonStyle(PressStyle())
        }
        .navigationTitle("Climbing").navigationBarTitleDisplayMode(.inline)
        .onChange(of: scale) { _, _ in selected = nil }
        .onChange(of: place) { _, _ in selected = nil }
    }

    @ViewBuilder private func wall(_ pyramid: ClimbPyramid, _ top: String) -> some View {
        let most = pyramid.rows.map { max($0.sends, $0.tries) }.max() ?? 1
        VStack(alignment: .leading, spacing: AtlasDesign.Space.hair) {
            Figure(value: top, note: "hardest send, \(scale.label)")
            Text("\(TrendWords.count(pyramid.sends, "send", "sends"))" + (pyramid.firstTryShare.map { ", \($0.formatted(.percent.precision(.fractionLength(0)))) on the first try" } ?? "") + ".").font(.title3)
        }
        VStack(spacing: 0) {
            ForEach(pyramid.rows) { row in
                Button {
                    HapticPlayer.shared.play(.tick)
                    selected = selected == row.level ? nil : row.level
                } label: { GradeRow(row: row, most: most, isChosen: selected == row.level) }
                    .buttonStyle(PressStyle())
                if selected == row.level { climbs(at: row.level) }
            }
            Text("Each full dot is a send, each light dot a try.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.top, AtlasDesign.Space.related)
        }
        if let gap = pyramid.gap { Text("You have fewer sends at \(gap) than expected for the grade above it.").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary) }
    }

    private func climbs(at level: Int) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(stores.history.current.climbs.filter {
                $0.place == place && $0.scale.isBouldering == boulders && $0.scale.level(of: $0.grade) == level
            }) { entry in
                AtlasRow("\(entry.grade), \(entry.outcome.rawValue)", detail: WorkoutLook.when(entry.date) + (entry.scale == scale ? "" : ". About " + store.shown(entry.grade, entry.scale).joined(separator: " or ")), value: TrendWords.count(entry.attempts, "try", "tries"))
            }
        }
        .padding(.leading, AtlasDesign.Space.inset)
    }
}

/// One grade: its name, a dot for each send, light dots for the tries, and the count.
private struct GradeRow: View {
    let row: ClimbPyramid.Row
    let most: Int
    let isChosen: Bool
    var body: some View {
        HStack(spacing: AtlasDesign.Space.related) {
            Text(row.grade).font(.body.monospacedDigit().weight(isChosen ? .semibold : .regular)).frame(minWidth: 56, alignment: .leading)
            DotPicture.Still(picture: .wall([(row.sends, row.tries)], most: most, palette: Look.shared.palette), use: DisplayUse.now(false)).frame(maxWidth: .infinity).frame(height: 24)
            Text(row.sends.formatted()).font(.body.monospacedDigit()).foregroundStyle(AtlasDesign.Ink.secondary).frame(minWidth: 28, alignment: .trailing)
        }
        .foregroundStyle(AtlasDesign.Ink.primary).frame(minHeight: 44).contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(row.grade), \(TrendWords.count(row.sends, "send", "sends")), \(TrendWords.count(row.tries, "try", "tries"))")
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

extension DotPicture {
    /// Grades above each other, hardest on top. Sends are full and the other tries are light.
    static func wall(_ grades: [(sends: Int, tries: Int)], most: Int = 0, palette: DotPalette) -> DotPicture {
        let wide = 24, share = most > wide * 2 ? Double(wide * 2) / Double(most) : 1
        func dots(_ count: Int) -> Int { count == 0 ? 0 : max(Int((Double(count) * share).rounded()), 1) }
        return grid(columns: wide, rows: grades.count * 3 - 1, palette: palette) { x, y in
            guard y % 3 < 2 else { return nil }
            let grade = grades[y / 3], place = x * 2 + y % 3
            return Cell(.training, lit: place < dots(grade.sends) ? 1 : 0, hint: place < dots(max(grade.tries, grade.sends)) ? 1 : 0, part: y / 3 + 1)
        }
    }
}

struct HandCheckPage: View {
    let store: ClimbingStore
    var finish: (() -> Void)?
    @State private var values = [Int?](repeating: nil, count: 3)
    @Environment(\.dismiss) private var dismiss
    private let labels = ["Skin soreness", "Finger pain", "Forearm fatigue"]

    var body: some View {
        AtlasForm {
            Section {
                ForEach(labels.indices, id: \.self) { i in
                    LabeledContent(labels[i], value: values[i].map(String.init) ?? "Unrated")
                    Slider(value: Binding(get: { Double(values[i] ?? 0) }, set: {
                        values[i] = Int($0)
                        HapticPlayer.shared.play(.tick)
                    }), in: 0...5, step: 1).accessibilityLabel(labels[i])
                    if values[i] == nil { Button("None") { values[i] = 0 } }
                }
            } header: { Text("How do your hands feel?") }
            footer: { Text("Zero means none. Five means severe. Leave a rating blank to skip it.") }
            FormAction("Save hand check", isReady: values.contains { $0 != nil }) {
                store.save(HandCheck(date: .now, skin: values[0], fingers: values[1], forearms: values[2]))
                HapticPlayer.shared.play(.confirm)
                close()
            }
            if let advice = store.advice {
                switch advice {
                case .fine: Text("Your recent ratings are low.")
                case .easierGrips: Text("Consider easier holds today.")
                case .restFingers: Text("Give your fingers a rest. If pain continues, check with a health professional.")
                }
            }
            if !store.checks.isEmpty {
                Section("Recent checks") {
                    ForEach(labels.indices, id: \.self) { i in
                        let shown = Array(store.checks.prefix(12).reversed()).map { [$0.skin, $0.fingers, $0.forearms][i] }
                        VStack(alignment: .leading, spacing: 8) {
                            Text(labels[i])
                            DotPicture.Still(picture: .columns(shown.map { .init($0.map { Double($0) / 5 }, .energy) } + Array(repeating: .init(nil, .energy), count: 12 - shown.count), rows: 5, thick: 2, gap: 1, palette: Look.shared.palette), use: DisplayUse.now(false))
                                .frame(maxWidth: .infinity).frame(height: 44).accessibilityLabel("Oldest to newest: " + shown.map { $0.map(String.init) ?? "unrated" }.joined(separator: ", "))
                        }
                    }
                    DisclosureGroup("All checks") {
                        ForEach(store.checks.indices, id: \.self) { index in
                            let check = store.checks[index]
                            VStack(alignment: .leading) {
                                Text(check.date.formatted())
                                if let v = check.skin { Text("Skin \(v)") }
                                if let v = check.fingers { Text("Fingers \(v)") }
                                if let v = check.forearms { Text("Forearms \(v)") }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Hand check").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if finish != nil {
                ToolbarItem(placement: .cancellationAction) { Button("Skip", action: close) }
            }
        }
    }
    private func close() { if let finish { finish() } else { dismiss() } }
}
