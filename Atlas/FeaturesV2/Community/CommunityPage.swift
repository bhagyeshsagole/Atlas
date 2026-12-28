import SwiftUI
import PhotosUI
import ImageIO

struct CommunityPage: View {
    let stores: AthleteStores
    var requested: UUID?
    @State private var posting = false
    @State private var now = Date.now
    private var crew: CrewStore { stores.crew }
    var body: some View {
        AtlasPage {
            CommunityStatus(stores: stores)
            let invites = crew.invites.filter {
                $0.startsAt > now && (requested == nil || requested == $0.id) && !crew.blocked.contains($0.hostId) && !crew.blocked.contains($0.guestId)
            }
            if !invites.isEmpty {
                AtlasSection("Climbing invites") {
                    VStack(spacing: AtlasDesign.Space.inset) { ForEach(invites) { row in InviteCell(stores: stores, invite: row) } }
                }
            } else if requested != nil {
                switch crew.state {
                case .ready, .empty: Text("This invite has ended or isn’t available.")
                default: EmptyView()
                }
            }
            if requested == nil {
                let nudges = crew.nudges.filter { !crew.blocked.contains($0.fromUser) }
                if !nudges.isEmpty {
                    AtlasSection("Nudges") {
                        VStack(spacing: 0) {
                            ForEach(nudges) { row in
                                HStack {
                                    AtlasRow(stores.personName(row.fromUser), detail: WorkoutLook.when(row.createdAt), value: row.kind.athleteTitle)
                                    SafetyMenu(stores: stores, person: row.fromUser)
                                }
                            }
                        }
                    }
                }
                AtlasSection("Stories") {
                    ForEach(crew.stories.filter { !crew.blocked.contains($0.userId) }) { story in StoryCell(stores: stores, row: story) }
                    Button { posting = true } label: { AtlasRow("Share a photo", detail: "Friends see it for 24 hours", opens: true) { Image(systemName: "photo").accessibilityHidden(true) } }.buttonStyle(PressStyle())
                }
                AtlasSection("Friends") {
                    if SocialService.shared.failed.contains(.friends) {
                        LoadRetry("Couldn’t update friends.") { await stores.loadContacts() }
                    } else if stores.contacts.isEmpty && invites.isEmpty {
                        switch crew.state {
                        case .ready, .empty: Text("Add a friend to send an invite.").foregroundStyle(AtlasDesign.Ink.secondary)
                        default: EmptyView()
                        }
                    }
                    VStack(spacing: 0) {
                        ForEach(stores.contacts, id: \.self) { id in
                            NavigationLink { FriendActions(stores: stores, person: id) } label: { AtlasRow(stores.personName(id), opens: true) }
                        }
                    }
                    .buttonStyle(PressStyle())
                }
                VStack(spacing: 0) {
                    NavigationLink { ChallengeList(stores: stores) } label: { AtlasRow("Challenges", opens: true) }
                    NavigationLink { DigestPage(stores: stores) } label: { AtlasRow("Weekly digest", opens: true) }
                    NavigationLink { SharingPage(stores: stores) } label: { AtlasRow("Who can see my data?", opens: true) }
                }
                .buttonStyle(PressStyle())
            }
        }
        .navigationTitle(requested == nil ? "Friend activity" : "Climbing invite").navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $posting) { StoryComposer(stores: stores).presentationBackground { AtlasRoom(isCalm: true) } }
        .task { await stores.loadContacts(); await crew.load() }
        .refreshable { await stores.loadContacts(); await crew.load() }
        .task(id: crew.invites.map(\.id)) {
            now = Date.now
            for time in crew.invites.map(\.startsAt).sorted() where time > now {
                do { try await Task.sleep(for: .seconds(max(0, time.timeIntervalSinceNow))) } catch { return }
                now = Date.now
            }
        }
    }
}

struct FriendActions: View {
    let stores: AthleteStores
    let person: UUID
    @State private var sport = Discipline.bouldering
    @State private var date = Date.now
    @State private var place = ""
    @State private var note = ""
    @State private var feedback: String?
    @State private var busy = false
    @State private var sent = false
    var body: some View {
        AtlasForm {
            if stores.crew.blocked.contains(person) {
                Text("You blocked this account.")
            } else {
                NavigationLink("Compare the last 14 days") { FriendSummaryPage(stores: stores, person: person) }
                NavigationLink("Manage sharing") { AccessEditor(stores: stores, person: person) }
                if stores.contacts.contains(person) {
                    if let feedback { Text(feedback) }
                    Section("Nudge") {
                        Menu("Send a nudge") {
                            ForEach(CrewStore.Nudge.allCases, id: \.self) { nudge in
                                Button(nudge.rawValue.athleteTitle) {
                                    run {
                                        let ok = try await stores.crew.nudge(person, nudge)
                                        feedback = ok ? "Nudge sent." : "Couldn’t send this nudge. Try again tomorrow."
                                    }
                                }
                            }
                        }
                        Text("One per friend each day, up to ten in all.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
                    }
                    Section("Invite to climb") {
                        Picker("Sport", selection: $sport) {
                            Text("Bouldering").tag(Discipline.bouldering)
                            Text("Rope climbing").tag(Discipline.ropeClimbing)
                        }
                        DatePicker("When", selection: $date, in: Date.now...)
                        TextField("Place", text: $place)
                        TextField("Note", text: $note)
                        Button(sent ? "Invite sent" : "Send invite") {
                            run {
                                try await stores.crew.invite(person, to: sport, at: date, place: place.trimmed.isEmpty ? nil : place, note: note.trimmed.isEmpty ? nil : note)
                                sent = true
                                HapticPlayer.shared.play(.success)
                            }
                        }.disabled(date <= .now || sent)
                        .onChange(of: date) { sent = false }
                    }
                }
            }
        }
        .disabled(busy)
        .navigationTitle(stores.personName(person)).navigationBarTitleDisplayMode(.inline)
        .toolbar { SafetyMenu(stores: stores, person: person) }
        .task { await stores.loadContacts(); await stores.crew.load() }
    }
    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        busy = true
        feedback = nil
        Task {
            defer { busy = false }
            do { try await work() } catch { feedback = "Couldn’t send that. Check your connection and try again." }
        }
    }
}

private struct InviteCell: View {
    let stores: AthleteStores
    let invite: Tables.InviteRow
    @State private var failed = false
    @State private var busy = false
    private var host: Bool { invite.hostId == stores.account }
    var body: some View {
        let person = host ? invite.guestId : invite.hostId
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(invite.discipline.rawValue.athleteTitle) with \(stores.personName(person))").font(.headline)
                Spacer()
                SafetyMenu(stores: stores, person: person, kind: .invite, item: invite.id)
            }
            Text(WorkoutLook.when(invite.startsAt) + (invite.place.map { ", \($0)" } ?? ""))
            if let note = invite.note { Text(note) }
            Text(invite.status.athleteTitle).font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
            if failed { Label("Couldn’t change your invite. Try again.", systemImage: "exclamationmark.triangle").font(.subheadline) }
            if !host && invite.status == "pending" { answer }
            if host && ["accepted", "pending"].contains(invite.status) {
                Button("Cancel invite", role: .destructive) { respond(nil) }.buttonStyle(ChipStyle())
            }
            Rectangle().fill(AtlasDesign.Ink.rule).frame(height: 0.5)
        }
        .disabled(busy)
    }
    @ViewBuilder private var answer: some View {
        HStack {
            Button("Accept") { respond(true) }.buttonStyle(ChipStyle(isOn: true))
            Button("Decline") { respond(false) }.buttonStyle(ChipStyle())
        }
    }
    private func respond(_ yes: Bool?) {
        busy = true
        Task {
            defer { busy = false }
            do {
                if let yes { try await stores.crew.answer(invite, accept: yes) } else { try await stores.crew.cancel(invite) }
                HapticPlayer.shared.play(.success); failed = false
            } catch { failed = true }
        }
    }
}

enum CommunityPhoto {
    @concurrent static func decode(_ data: Data, limit: Int = 1600) async -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceShouldCacheImmediately: true,
                                        kCGImageSourceThumbnailMaxPixelSize: limit]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary)
    }
}

private struct StoryComposer: View {
    let stores: AthleteStores
    @State private var photo: PhotosPickerItem?
    @State private var image: CGImage?
    @State private var caption = ""
    @State private var sport: Discipline?
    @State private var busy = false
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            AtlasForm {
                Text("Friends can see this photo and caption for 24 hours.")
                PhotosPicker(selection: $photo, matching: .images) { Label("Choose photo", systemImage: "photo") }
                if let image {
                    Image(decorative: image, scale: 1).resizable().scaledToFit().clipShape(.rect(cornerRadius: 16))
                    TextField("Caption", text: $caption, axis: .vertical)
                    if caption.count > 300 { Text("Use up to 300 characters.") }
                    Picker("Sport", selection: $sport) {
                        Text("No sport").tag(Discipline?.none)
                        ForEach(Discipline.allCases) { Text($0.rawValue.athleteTitle).tag(Optional($0)) }
                    }
                    Button("Post to friends") { post(image) }.disabled(caption.count > 300)
                }
                if let error { Text(error) }
            }
            .navigationTitle("New story").navigationBarTitleDisplayMode(.inline).disabled(busy)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(busy) } }
        }
        .interactiveDismissDisabled(busy).tint(AtlasDesign.Ink.primary)
        .task(id: photo) {
            image = nil; error = nil
            guard let photo else { return }
            if let bytes = try? await photo.loadTransferable(type: Data.self),
               let bitmap = await CommunityPhoto.decode(bytes), !Task.isCancelled { image = bitmap }
            else if !Task.isCancelled { error = "Couldn’t open this photo. Choose another." }
        }
    }
    private func post(_ image: CGImage) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                guard let bytes = UIImage(cgImage: image).jpegData(compressionQuality: 0.88) else { throw StudioRenderer.Failure.noPicture }
                try await stores.crew.post(bytes, caption: caption.isEmpty ? nil : caption, discipline: sport)
                HapticPlayer.shared.play(.confirm)
                dismiss()
            } catch { self.error = "Couldn’t share this photo. Try posting again." }
        }
    }
}

private struct StoryCell: View {
    let stores: AthleteStores
    let row: Tables.StoryRow
    @State private var image: CGImage?
    @State private var failed = false
    @State private var removing = false
    @State private var issue = false
    var body: some View {
        TimelineView(.explicit([Date.now, row.expiresAt])) { frame in
            if row.expiresAt > frame.date {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(stores.personName(row.userId)).font(.headline)
                        Spacer()
                        SafetyMenu(stores: stores, person: row.userId, kind: .story, item: row.id)
                    }
                    if let image {
                        Image(decorative: image, scale: 1).resizable().scaledToFit().clipShape(.rect(cornerRadius: 20))
                            .onTapGesture(count: 2) {
                                Task {
                                    do { try await stores.crew.react(.strong, to: row.id, .story); HapticPlayer.shared.play(.tick) }
                                    catch { issue = true }
                                }
                            }
                    } else if failed {
                        LoadRetry("Couldn’t open this story.") { await load() }
                    } else { ProgressView("Opening story") }
                    if let caption = row.caption { Text(caption) }
                    Text("Until \(WorkoutLook.when(row.expiresAt))").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
                    ReactionBar(stores: stores, id: row.id, kind: .story)
                    if issue { Text("Couldn’t update the story. Try again.") }
                    if row.userId == stores.account {
                        Button("Delete story", role: .destructive) { removing = true }.buttonStyle(ChipStyle())
                            .confirmationDialog("Delete story?", isPresented: $removing) {
                                Button("Delete story", role: .destructive) {
                                    Task { do { try await stores.crew.delete(row) } catch { issue = true } }
                                }
                            }
                    }
                }.task(id: row.id) { await load() }
            }
        }
    }
    private func load() async {
        do {
            let photo = try await stores.crew.picture(of: row)
            image = await CommunityPhoto.decode(photo); failed = image == nil
        } catch { failed = true }
    }
}
