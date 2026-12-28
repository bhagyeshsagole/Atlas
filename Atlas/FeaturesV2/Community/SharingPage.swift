import SwiftUI

extension AthleteStores {
    func personName(_ id: UUID) -> String {
        if id == account { return "You" }
        if let name = crew.names[id]?.trimmed, !name.isEmpty { return name }
        if let profile = SocialService.shared.friends.compactMap(\.profile).first(where: { UUID(uuidString: $0.id) == id }),
           let name = profile.display_name ?? profile.username, !name.trimmed.isEmpty { return name }
        return "Account " + String(id.atlasId.suffix(6))
    }

    func loadContacts() async {
        guard AthleteSession.shared.stores === self else { return }
        await SocialService.shared.fetchFriendships(userId: account.atlasId)
    }

    var contacts: [UUID] {
        let joined = SocialService.shared.friends.filter { $0.status == .accepted }.compactMap { friendship -> UUID? in
            guard let from = UUID(uuidString: friendship.from_user), let to = UUID(uuidString: friendship.to_user) else { return nil }
            if from == account { return to }
            return to == account ? from : nil
        }
        return Set(joined).subtracting(crew.blocked).filter { $0 != account }.sorted { personName($0) < personName($1) }
    }
}

extension SharedMetric {
    var accessTitle: String {
        switch self {
        case .workouts: "Workouts"
        case .climbing: "Climbing"
        case .nutritionSummary: "Nutrition"
        case .sleepSummary: "Sleep"
        case .recoverySummary: "Recovery"
        case .bodyMetrics: "Body measurements"
        case .journalTags: "Journal tags"
        }
    }
    var explanation: String {
        switch self {
        case .workouts: "Sessions and exercise sets"
        case .climbing: "Climbs, attempts and grades"
        case .nutritionSummary: "Daily meal counts, calories and protein"
        case .sleepSummary: "Hours slept each night"
        case .recoverySummary: "Daily recovery labels"
        case .bodyMetrics: "Your recorded body measurements"
        case .journalTags: "Tags and levels from your journal"
        }
    }
}

struct SharingPage: View {
    let stores: AthleteStores
    private var sharing: SharingStore { stores.sharing }
    private var people: [UUID] {
        let grants = (sharing.state.value ?? []).filter { $0.role != .coach }
        let others = grants.map { $0.ownerId == stores.account ? $0.viewerId : $0.ownerId }
        return Set(others).union(stores.contacts).subtracting(stores.crew.blocked).sorted { stores.personName($0) < stores.personName($1) }
    }
    var body: some View {
        AtlasPage {
            if case .failed(.notDeployed) = sharing.state {
                Text("Sharing by item isn’t available yet. Your current settings still apply.")
            } else {
                AthleteState(state: sharing.state, name: "sharing settings", retry: refresh) { _ in
                    AtlasSection("Who can see my data?") {
                        VStack(spacing: 0) {
                            ForEach(people, id: \.self) { person in
                                let names = SharedMetric.allCases.filter { metric in
                                    [.friend, SharingRole.partner].contains { sharing.given(to: person, as: $0).contains(metric) }
                                }.map(\.accessTitle)
                                let asks = sharing.requests.contains { $0.viewerId == person && $0.role != .coach }
                                NavigationLink { AccessEditor(stores: stores, person: person) } label: {
                                    AtlasRow(stores.personName(person), detail: names.isEmpty ? "Nothing shared" : names.formatted(.list(type: .and)), value: asks ? "Request" : nil, opens: true)
                                }
                            }
                        }
                        .buttonStyle(PressStyle())
                        if SocialService.shared.failed.contains(.friends) {
                            LoadRetry("Couldn’t load friends.") { await stores.loadContacts() }
                        } else if people.isEmpty {
                            switch stores.crew.state {
                            case .ready, .empty: Text("Nobody yet. Add a friend first, then choose what they can see.").foregroundStyle(AtlasDesign.Ink.secondary)
                            default: LoadRetry("Couldn’t load friends.") { await stores.crew.load() }
                            }
                        }
                    }
                    let events = sharing.events.filter { $0.role != SharingRole.coach.rawValue }
                    if !events.isEmpty {
                        AtlasSection("Changes") {
                            VStack(spacing: 0) {
                                ForEach(events) { event in
                                    AtlasRow((SharedMetric(rawValue: event.metric)?.accessTitle ?? event.metric) + (event.viewerId.map { ", \(stores.personName($0))" } ?? ""), detail: WorkoutLook.when(event.happenedAt), value: event.status.athleteTitle)
                                }
                            }
                        }
                    }
                } empty: { Text("Choose a friend to start sharing.") }
            }
            NavigationLink { BlockedPage(stores: stores) } label: { AtlasRow("Blocked people", opens: true) }.buttonStyle(PressStyle())
        }
        .navigationTitle("Sharing").navigationBarTitleDisplayMode(.inline)
        .task { await refresh() }.refreshable { await refresh() }
    }
    private func refresh() async { await stores.loadContacts(); await sharing.load(); await stores.crew.load() }
}

struct AccessEditor: View {
    let stores: AthleteStores
    let person: UUID
    @State private var role = SharingRole.friend
    @State private var health: SharedMetric?
    @State private var leaving = false
    @State private var stopping = false
    @State private var busy = false
    @State private var failed = false
    private var sharing: SharingStore { stores.sharing }
    private var given: Set<SharedMetric> { sharing.given(to: person, as: role) }
    private var name: String { stores.personName(person) }
    private var incoming: Set<String> {
        Set(sharing.requests.filter { $0.viewerId == person && $0.role == role }.map(\.metric))
    }
    var body: some View {
        AtlasForm {
            if failed {
                LoadRetry("Couldn’t update sharing. Check the current settings and try again.") {
                    await sharing.load()
                    failed = false
                }
            }
            switch sharing.state {
            case .ready:
                choices.disabled(busy || failed || stores.crew.blocked.contains(person))
            case .loading: ProgressView("Loading sharing settings")
            case .failed(.notDeployed): Text("Sharing by item isn’t available yet. Your current settings still apply.")
            default: LoadRetry("Couldn’t confirm sharing settings.") { await sharing.load() }
            }
        }
        .navigationTitle(name).navigationBarTitleDisplayMode(.inline)
        .toolbar { SafetyMenu(stores: stores, person: person) }
        .task { await sharing.load() }
        .alert("Share health data with \(name)?", isPresented: Binding(get: { health != nil }, set: { if !$0 { health = nil } }), presenting: health) { metric in
            Button("Share \(metric.accessTitle.lowercased())") { change(metric, true) }
            Button("Cancel", role: .cancel) {}
        } message: { metric in Text(metric.explanation) }
        .confirmationDialog("Stop sharing your \(role.rawValue) data with \(name)?", isPresented: $stopping, titleVisibility: .visible) {
            Button("Stop sharing", role: .destructive) { run { try await sharing.stopSharing(with: person, as: role) } }
        }
        .confirmationDialog("Cancel all requests and give up all access to \(name)’s data?", isPresented: $leaving, titleVisibility: .visible) {
            Button("Cancel requests and access", role: .destructive) { run { try await sharing.leave(person) } }
        }
    }
    @ViewBuilder private var choices: some View {
        Picker("Relationship", selection: $role) {
            Text("Friend").tag(SharingRole.friend)
            Text("Partner").tag(SharingRole.partner)
        }.pickerStyle(.segmented)
        Section("What I share with \(name)") {
            ForEach(SharedMetric.allCases) { metric in
                Toggle(isOn: Binding(get: { given.contains(metric) }, set: { on in
                    if on && metric.isHealth { health = metric } else { change(metric, on) }
                })) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(metric.accessTitle)
                        Text(metric.explanation).font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
                        if incoming.contains(metric.rawValue) { Label("Requested", systemImage: "clock").font(.caption) }
                    }
                }
            }
            if !given.isEmpty || !incoming.isEmpty { Button("Stop sharing as \(role.rawValue)", role: .destructive) { stopping = true } }
        }
        Section("What \(name) shares with me") {
            ForEach(SharedMetric.allCases) { metric in
                switch sharing.status(of: metric, from: person) {
                case .approved: Label(metric.accessTitle, systemImage: "checkmark")
                case .pending: LabeledContent(metric.accessTitle) { Button("Cancel request") { leaving = true } }
                default:
                    Button("Request \(metric.accessTitle.lowercased())") {
                        run { try await sharing.ask(person, for: [metric], as: role) }
                    }
                }
            }
            if SharedMetric.allCases.contains(where: { sharing.status(of: $0, from: person) == .approved }) {
                Button("Give up access", role: .destructive) { leaving = true }
            }
        }
    }
    private func change(_ metric: SharedMetric, _ on: Bool) {
        let next = on ? given.union([metric]) : given.subtracting([metric])
        run(on ? .confirm : .tick) { try await sharing.give(next, to: person, as: role) }
    }
    private func run(_ cue: HapticCue = .tick, _ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do { try await action(); HapticPlayer.shared.play(cue) }
            catch { failed = true }
        }
    }
}
