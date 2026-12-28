import SwiftUI

/// The first letter of a person's name.
struct PersonBadge: View {
    let initial: String
    var size: CGFloat = 40
    var body: some View {
        Text(initial).font(.headline).frame(width: size, height: size).foregroundStyle(AtlasDesign.Ink.primary)
            .background(AtlasDesign.Paper.white(0.55), in: .circle).accessibilityHidden(true)
    }
}

/// The friends somebody can send a workout or a template to.
struct FriendPicker: View {
    @Binding var chosen: Set<String>
    var allowsMany = true
    private var social: SocialService { .shared }

    var body: some View {
        Section("Send to") {
            if social.friends.isEmpty { Text("Add a friend first.").foregroundStyle(AtlasDesign.Ink.secondary) }
            ForEach(social.friends.compactMap(\.profile)) { person in
                let isOn = chosen.contains(person.id)
                Button {
                    if isOn { chosen.remove(person.id) } else if allowsMany { chosen.insert(person.id) } else { chosen = [person.id] }
                    HapticPlayer.shared.play(.tick)
                } label: {
                    HStack {
                        PersonBadge(initial: person.initial, size: 36)
                        Text(person.displayTitle)
                        Spacer()
                        Image(systemName: isOn ? "checkmark.circle.fill" : "circle").font(.title3).accessibilityHidden(true)
                    }
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(PressStyle()).accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }
}

/// Something a friend sent: look it over, change it, then keep it or decline it.
struct ShareReview<Content: View>: View {
    let share: SocialShare
    let title: String
    let from: String
    let accept: String
    let payload: SharePayload
    var canAccept = true
    let userId: String
    @ViewBuilder let content: Content
    @Environment(\.dismiss) private var dismiss
    @State private var isSaving = false
    @State private var isSaved = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            AtlasForm {
                Section {
                    HStack(alignment: .top, spacing: 12) {
                        PersonBadge(initial: share.sender?.initial ?? "?", size: 36)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(from) \(share.sender?.displayTitle ?? "a friend")").font(.headline)
                            if let message = share.message, !message.isEmpty { Text(message) }
                        }
                    }
                }
                content
                Section {
                    if let problem { Label(problem, systemImage: "exclamationmark.triangle").font(.subheadline) }
                    Button(isSaved ? "Saved" : accept) { save() }.buttonStyle(AtlasActionStyle(emphasis: .primary, showsProgress: isSaving)).disabled(!canAccept)
                    Button("Decline") { decline() }.buttonStyle(AtlasActionStyle(emphasis: .secondary))
                }
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
            }
            .disabled(isSaving || isSaved)
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .tint(AtlasDesign.Ink.primary).interactiveDismissDisabled(isSaving)
    }

    private func save() {
        guard !isSaving, !isSaved, let account = UUID(uuidString: userId) else { return }
        isSaving = true
        problem = nil
        Task {
            defer { isSaving = false }
            do {
                try await SocialService.shared.accept(share, as: payload, userId: account)
                if case .workout = payload { await AthleteSession.shared.stores?.history.load(force: true) }
                isSaved = true
                HapticPlayer.shared.play(.success)
                try? await Task.sleep(for: .seconds(0.8))
                dismiss()
            } catch { problem = "Couldn’t save it. Check your connection and try again." }
        }
    }

    private func decline() {
        guard !isSaving else { return }
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                try await SocialService.shared.respondToShare(shareId: share.id, accept: false, userId: userId)
                dismiss()
            } catch { problem = "Couldn’t decline this. Try again." }
        }
    }
}
