import SwiftUI

struct SafetyMenu: View {
    let stores: AthleteStores
    let person: UUID
    var kind: Tables.ReportRow.Kind = .profile
    var item: UUID?
    @State private var blocking = false
    @State private var reporting = false
    @State private var sent = false
    @State private var busy = false
    @State private var failed = false
    @State private var reason = Tables.ReportRow.Reason.other
    @State private var note = ""
    var body: some View {
        if person != stores.account {
            Menu {
                Button("Report \(kind.rawValue)", systemImage: "flag") { failed = false; reporting = true }
                Button("Block person", systemImage: "hand.raised", role: .destructive) { blocking = true }
            } label: { Label("Report or block", systemImage: "ellipsis.circle").labelStyle(TapIcon()) }
            .disabled(busy)
            .confirmationDialog("Block \(stores.personName(person))? This stops sharing in both directions.", isPresented: $blocking, titleVisibility: .visible) {
                Button("Block person", role: .destructive) { block() }
            }
            .alert("Couldn’t block this account.", isPresented: Binding(get: { failed && !reporting }, set: { failed = $0 })) {
                Button("Try again") { block() }
                Button("Cancel", role: .cancel) {}
            }
            .sheet(isPresented: $reporting, onDismiss: { failed = false }) {
                NavigationStack {
                    AtlasForm {
                        if sent {
                            Text("Thanks for reporting this. You can also block this account to stop sharing in both directions.")
                            Button("Block person", role: .destructive) { reporting = false; block() }
                        } else {
                            Picker("Reason", selection: $reason) {
                                ForEach(Tables.ReportRow.Reason.allCases, id: \.self) { Text($0.rawValue.athleteTitle) }
                            }
                            TextField("Add a private note", text: $note, axis: .vertical)
                            if note.count > 1000 { Text("Keep the note under 1,001 characters.") }
                            if failed { Text("Couldn’t send the report. Try again.") }
                            Button("Send report") {
                                busy = true
                                Task {
                                    defer { busy = false }
                                    do {
                                        try await stores.crew.report(person, kind, item: item, reason: reason, note: note.trimmed.isEmpty ? nil : note.trimmed)
                                        sent = true; failed = false; note = ""
                                    } catch { failed = true }
                                }
                            }.disabled(busy || note.count > 1000)
                        }
                    }
                    .navigationTitle("Report \(kind.rawValue)").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { reporting = false } } }
                }.interactiveDismissDisabled(busy).tint(AtlasDesign.Ink.primary).presentationBackground { AtlasRoom(isCalm: true) }
            }
        }
    }
    private func block() {
        busy = true
        Task {
            defer { busy = false }
            do {
                try await stores.crew.block(person)
                stores.sharing.open(.selfAccount(stores.account))
                await stores.sharing.load()
                HapticPlayer.shared.play(.warning)
            } catch { failed = true }
        }
    }
}

struct BlockedPage: View {
    let stores: AthleteStores
    @State private var busy = false
    @State private var failed: UUID?
    var body: some View {
        AtlasPage {
            CommunityStatus(stores: stores)
            VStack(spacing: 0) {
                ForEach(stores.crew.blocked.sorted { $0.atlasId < $1.atlasId }, id: \.self) { id in
                    HStack {
                        AtlasRow(stores.personName(id), detail: failed == id ? "Couldn’t unblock this account. Try again." : nil)
                        Button("Unblock") {
                            busy = true
                            Task {
                                defer { busy = false }
                                do { try await stores.crew.unblock(id); failed = nil } catch { failed = id }
                            }
                        }.buttonStyle(ChipStyle()).disabled(busy)
                    }
                }
            }
            if stores.crew.blocked.isEmpty {
                switch stores.crew.state {
                case .ready, .empty: Text("You haven’t blocked anyone.").foregroundStyle(AtlasDesign.Ink.secondary)
                default: EmptyView()
                }
            }
        }.navigationTitle("Blocked people").navigationBarTitleDisplayMode(.inline).task { await stores.crew.load() }
    }
}

struct CommunityStatus: View {
    let stores: AthleteStores
    @ViewBuilder var body: some View {
        switch stores.crew.state {
        case .loading: ProgressView("Loading activity")
        case .failed(.notDeployed): Text("This activity isn’t available yet.")
        case .stale, .offline, .failed: LoadRetry("Couldn’t update friend activity.") { await stores.crew.load() }
        default: EmptyView()
        }
    }
}

struct ThreadButton: View {
    let stores: AthleteStores
    let owner: UUID
    let anchor: CoachingStore.Anchor
    @State private var open = false
    var body: some View {
        let recent = stores.coaching.comments(on: anchor, of: owner).last
        Button {
            open = true
        } label: {
            Label(recent == nil ? "Add or read comments" : "Read comments", systemImage: "bubble.left")
                .frame(minHeight: 44)
        }
        .buttonStyle(ChipStyle())
        .sheet(isPresented: $open) { CommentThread(stores: stores, owner: owner, anchor: anchor).presentationBackground { AtlasRoom(isCalm: true) } }
    }
}

struct SetDiscussion: ViewModifier {
    let id: UUID
    @State private var open = false
    func body(content: Content) -> some View {
        if let stores = AthleteSession.shared.stores, stores.sharing.scope.canEdit {
            content.contentShape(Rectangle()).contextMenu {
                Button("Comment on set", systemImage: "bubble.left") { open = true }
            }
            .accessibilityAction(named: "Comment on set") { open = true }
            .sheet(isPresented: $open) { CommentThread(stores: stores, owner: stores.account, anchor: .set(id)).presentationBackground { AtlasRoom(isCalm: true) } }
        } else { content }
    }
}

struct CommentThread: View {
    let stores: AthleteStores
    let owner: UUID
    let anchor: CoachingStore.Anchor
    @State private var text = ""
    @State private var sending = false
    @State private var loadFailed = false
    @State private var error: String?
    @State private var loaded = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var rows: [Tables.CommentRow] {
        stores.coaching.comments(on: anchor, of: owner).filter { !stores.crew.blocked.contains($0.authorId) }
    }
    var body: some View {
        NavigationStack {
            AtlasList {
                if loadFailed { LoadRetry("Couldn’t load comments.") { await load() } }
                if !loaded && !loadFailed { ProgressView("Loading comments") }
                if loaded && !stores.crew.blocked.contains(owner) {
                    ForEach(rows.reversed()) { row in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(stores.personName(row.authorId)).font(.headline)
                                Spacer()
                                SafetyMenu(stores: stores, person: row.authorId, kind: .comment, item: row.id)
                            }
                            Text(row.body)
                            Text(WorkoutLook.when(row.createdAt)).font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
                        }
                        .swipeActions {
                            if row.authorId == stores.account {
                                Button("Delete", role: .destructive) { send { try await stores.coaching.delete(row) } }
                            }
                        }
                    }.animation(reduced ? nil : .snappy, value: rows.map(\.id))
                }
                if let error { Text(error) }
                TextField("Add a comment", text: $text, axis: .vertical).disabled(sending)
                if text.count > 2000 { Text("Comments can have up to 2,000 characters.") }
                Button("Post comment") {
                    let message = text.trimmed
                    send { try await stores.coaching.comment(message, on: anchor, of: owner); text = "" }
                }.disabled(text.trimmed.isEmpty || text.count > 2000 || sending || !loaded || stores.crew.blocked.contains(owner))
            }.navigationTitle("Comments").navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() }.disabled(sending) } }
        }
        .interactiveDismissDisabled(sending).tint(AtlasDesign.Ink.primary).task { await load() }
    }
    private func load() async {
        do { try await stores.coaching.loadComments(on: anchor, of: owner); loaded = true; loadFailed = false }
        catch { loadFailed = true }
    }
    private func send(_ work: @escaping @MainActor () async throws -> Void) {
        guard !sending else { return }
        sending = true
        Task {
            defer { sending = false }
            do { try await work(); error = nil; HapticPlayer.shared.play(.confirm) }
            catch { self.error = "Couldn’t update comments. Check the connection and try again." }
        }
    }
}

struct ReactionBar: View {
    let stores: AthleteStores
    let id: UUID
    let kind: CrewStore.Item
    @State private var failed = false
    @State private var busy = false
    @State private var count = 0
    var body: some View {
        let reactions = stores.crew.reactions[id] ?? []
        HStack {
            Menu {
                ForEach(CrewStore.Reaction.allCases, id: \.self) { value in
                    Button(value.rawValue.athleteTitle) { react(value) }
                }
                if reactions.contains(where: { $0.userId == stores.account }) { Button("Remove reaction") { react(nil) } }
            } label: {
                Label("React", systemImage: "hand.thumbsup").symbolEffect(.bounce, value: count).frame(minHeight: 44)
            }.disabled(busy)
            if !reactions.isEmpty { Text(reactions.map { $0.kind.athleteTitle }.joined(separator: ", ")).font(.footnote) }
        }.task(id: id) { await load() }
        if failed { LoadRetry("Couldn’t update reactions.") { await load() } }
    }
    private func load() async {
        do { try await stores.crew.loadReactions([id]); failed = false } catch { failed = true }
    }
    private func react(_ reaction: CrewStore.Reaction?) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await stores.crew.react(reaction, to: id, kind)
                HapticPlayer.shared.play(.tick)
                count += 1
                failed = false
            } catch { failed = true }
        }
    }
}
