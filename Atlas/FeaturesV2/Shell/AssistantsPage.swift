import SwiftUI
import UniformTypeIdentifiers

/// Assistants outside Atlas that may read this person's data, each with a key of its own.
struct AssistantsPage: View {
    let stores: AthleteStores
    @State private var adds = false

    static let address = Config.supabaseURL + "/functions/v1/mcp"
    private var assistants: AssistantStore { stores.assistants }
    private var keys: [AssistantStore.Key] { assistants.keys.value ?? [] }
    private var working: [AssistantStore.Key] { keys.filter { !assistants.isExpired($0) } }

    var body: some View {
        AtlasPage {
            VStack(alignment: .leading, spacing: AtlasDesign.Space.inset) {
                DotView(picture: picture).frame(maxWidth: .infinity, maxHeight: 210).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.title2).accessibilityIdentifier("assistants.state")
                    Text(detail).font(.body).foregroundStyle(AtlasDesign.Ink.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            actions
            if !keys.isEmpty {
                AtlasSection("Who can read") {
                    VStack(spacing: 0) {
                        ForEach(keys) { key in
                            NavigationLink { AssistantKeyPage(assistants: assistants, id: key.id) } label: { AtlasRow(key.name, detail: use(of: key), opens: true) }.buttonStyle(PressStyle())
                        }
                    }
                }
            }
            AtlasSection("What an assistant can read") {
                VStack(spacing: 0) {
                    AtlasRow("Training", detail: "Workouts with their exercises, sets, distances and climbs") { PartBadge(role: .training, symbol: "dumbbell") }
                    AtlasRow("Food", detail: "Energy, protein, water and caffeine by day, and your target") { PartBadge(role: .energy, symbol: "fork.knife") }
                    AtlasRow("Goals", detail: "Start, target and the weeks behind you") { PartBadge(role: .goalStep, symbol: "flag") }
                    AtlasRow("Body", detail: "Weight, nights, HRV, pulse, journal and workouts from Apple Health. Only for assistants you allow it for") { PartBadge(role: .pulse, symbol: "heart") }
                }
                if stores.recovery.readsStrap {
                    StrapUseToggle(stores: stores, use: .assistants)
                    Text("A WHOOP workout that you add to your log counts as yours, with its times and distance.").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
                }
            }
        }
        .navigationTitle("Assistants").navigationBarTitleDisplayMode(.inline)
        .task { await assistants.load() }
        .refreshable { await assistants.load() }
        .sheet(isPresented: $adds) { AddAssistant(assistants: assistants) }
    }

    /// Lit where an assistant may read, faint without one.
    private var picture: DotPicture {
        let share: Double = working.isEmpty ? 0 : 1, body: Double = working.contains(where: \.sharesHealth) ? 1 : 0
        return .pentagon(size: 9, core: 5, parts: [.init(.sleep, body), .init(.energy, share), .init(.protein, share), .init(.training, share), .init(.goalStep, share)],
                         body: [], signs: 3, palette: Look.shared.palette)
    }

    private var title: String {
        switch assistants.keys {
        case .loading: "Checking your assistants"
        case .failed(.notDeployed): "Not available yet"
        case .failed: "Couldn’t load your assistants"
        case .offline(nil): "You’re offline"
        default: working.count > 1 ? "\(working.count) assistants can read" : working.first.map { "\($0.name) can read" } ?? "No assistant can read"
        }
    }

    private var detail: String {
        switch assistants.keys {
        case .loading: "This takes a moment."
        case .failed(.notDeployed): "Reading from outside isn’t switched on for this version of Atlas."
        case .failed, .offline(nil): "Try again in a moment. Assistants you already added keep their access."
        default: "Ask Claude, or any assistant that takes a custom connector, about your training. It can read your data and never change it."
        }
    }

    @ViewBuilder private var actions: some View {
        switch assistants.keys {
        case .loading, .failed(.notDeployed): EmptyView()
        case .failed, .offline(nil): Button("Try again") { Task { await assistants.load() } }.buttonStyle(AtlasActionStyle(emphasis: .secondary))
        default:
            VStack(alignment: .leading, spacing: AtlasDesign.Space.tight) {
                Button("Add an assistant") { adds = true }.buttonStyle(AtlasActionStyle(emphasis: keys.isEmpty ? .primary : .secondary)).disabled(!assistants.canAdd).accessibilityIdentifier("assistants.add")
                if !assistants.canAdd { Text("You have \(AssistantStore.maximum) already. Remove one to add another.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary) }
            }
        }
    }

    private func use(of key: AssistantStore.Key) -> String {
        if assistants.isExpired(key) { return "Stopped after \(AssistantStore.idleDays) days without use" }
        let body = key.sharesHealth ? ", with body data" : ""
        return key.lastUsedAt.map { "Last read \(Words.day($0).lowercasedFirst) at \(Words.time($0))\(body)" } ?? "Not used yet\(body)"
    }
}

/// One assistant: what it may read, and the way out.
struct AssistantKeyPage: View {
    let assistants: AssistantStore
    let id: UUID
    @State private var asksEnd = false
    @Environment(\.dismiss) private var dismiss

    private var key: AssistantStore.Key? { assistants.keys.value?.first { $0.id == id } }

    var body: some View {
        AtlasForm {
            if let key {
                Section {
                    SettingToggle("Body data", detail: "Weight, nights, HRV, pulse, journal and workouts from Apple Health", isOn: Binding { key.sharesHealth } set: { isOn in
                        HapticPlayer.shared.play(.tick)
                        Task { await assistants.share(health: isOn, with: key) }
                    })
                    .disabled(assistants.isWorking)
                    if assistants.problem != nil { Label("That didn’t work. Nothing changed.", systemImage: "exclamationmark.triangle").font(.footnote) }
                } footer: { Text("Training, food and goals are always included. A change counts from the next question.") }
                Section { LabeledContent("Added", value: key.createdAt.formatted(date: .abbreviated, time: .omitted)) }
                Section {
                    Button("Remove \(key.name)", role: .destructive) { asksEnd = true }.foregroundStyle(AtlasDesign.Ink.warning).disabled(assistants.isWorking).accessibilityIdentifier("assistants.remove")
                } footer: { Text("Its key stops working at once. What it already read stays with the company that runs it.") }
            }
        }
        .navigationTitle(key?.name ?? "Assistant").navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Remove \(key?.name ?? "this assistant")?", isPresented: $asksEnd, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                guard let key else { return }
                Task {
                    await assistants.remove(key)
                    if assistants.problem == nil { dismiss() }
                }
            }
        } message: { Text("It can’t read your Atlas data any more.") }
    }
}

/// Names the assistant, makes its key and shows where both parts go.
struct AddAssistant: View {
    let assistants: AssistantStore
    @State private var name = "Claude"
    @State private var sharesHealth = false

    var body: some View {
        AtlasSheet("Add an assistant", done: assistants.fresh == nil ? "Cancel" : "Done") {
            if let fresh = assistants.fresh { steps(fresh) } else { choices }
        }
        .onDisappear { assistants.forgetSecret() }
        .interactiveDismissDisabled(assistants.fresh != nil)
    }

    @ViewBuilder private var choices: some View {
        AtlasSection("Name") {
            TextField("Name", text: $name).textFieldStyle(.plain).font(.title3).padding(.vertical, AtlasDesign.Space.related).frame(minHeight: AtlasDesign.Layout.hit).accessibilityIdentifier("assistants.name")
            Rectangle().fill(AtlasDesign.Ink.rule).frame(height: 0.5)
        }
        AtlasSection("What it may read") {
            Text("Your training, food and goals.").font(.body)
            SettingToggle("Body data", detail: "Weight, nights, HRV, pulse, journal and workouts from Apple Health", isOn: $sharesHealth).accessibilityIdentifier("assistants.health")
        }
        VStack(alignment: .leading, spacing: AtlasDesign.Space.related) {
            Text("What the assistant reads goes to the company that runs it, such as Anthropic for Claude. Atlas can stop the access later, but it can’t take back what was read.").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
            Button("Allow and make a key") {
                Task {
                    await assistants.makeKey(for: name, sharesHealth: sharesHealth)
                    HapticPlayer.shared.play(assistants.problem == nil ? .confirm : .warning)
                }
            }
            .buttonStyle(AtlasActionStyle(emphasis: .primary, showsProgress: assistants.isWorking))
            .disabled(assistants.isWorking || name.trimmingCharacters(in: .whitespaces).isEmpty).accessibilityIdentifier("assistants.make")
            if let problem = assistants.problem {
                Label(problem == .offline ? "You’re offline. Try again with a connection." : "Couldn’t make a key. Try again.", systemImage: "exclamationmark.triangle").font(.footnote)
            }
        }
    }

    @ViewBuilder private func steps(_ fresh: AssistantStore.Fresh) -> some View {
        AtlasSection("1. Add a custom connector") {
            Text("In Claude, open Settings and then Connectors, and add a custom connector. Other assistants have a similar place for an MCP server.").foregroundStyle(AtlasDesign.Ink.secondary)
        }
        AtlasSection("2. Paste the address") { CopyRow(text: AssistantsPage.address, label: "Copy address", expires: false) }
        AtlasSection("3. Choose API key and paste the key") {
            CopyRow(text: fresh.secret, label: "Copy key", expires: true)
            Text("Atlas shows this key only now. Anyone who has it can read what you allowed. If you lose it, remove \(fresh.name) and add it again.").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
        }
    }
}

/// A text to paste somewhere else, with the button that copies it.
private struct CopyRow: View {
    let text: String
    let label: String
    /// A key leaves the clipboard after ten minutes.
    let expires: Bool
    @State private var isCopied = false

    var body: some View {
        VStack(alignment: .leading, spacing: AtlasDesign.Space.related) {
            Text(text).font(.footnote.monospaced()).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).privacySensitive(expires)
            Button(isCopied ? "Copied" : label) {
                UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: text]], options: expires ? [.expirationDate: Date.now.addingTimeInterval(600)] : [:])
                HapticPlayer.shared.play(.tick)
                isCopied = true
            }
            .buttonStyle(AtlasActionStyle(emphasis: .secondary))
        }
        .task(id: isCopied) {
            guard isCopied else { return }
            try? await Task.sleep(for: .seconds(3))
            isCopied = false
        }
    }
}
