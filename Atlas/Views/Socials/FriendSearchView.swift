import SwiftUI
import Auth

struct FriendSearchView: View {

    @Environment(AuthViewModel.self) private var auth
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var result: FriendProfile? = nil
    @State private var searching = false
    @State private var sending = false
    @State private var sent = false
    @State private var error: String? = nil

    private var userId: String {
        guard case .authenticated(let user) = auth.authState else { return "" }
        return user.id.uuidString.lowercased()
    }

    var body: some View {
        NavigationStack {
            AtlasForm {
                Section {
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(AtlasDesign.Ink.secondary).accessibilityHidden(true)
                        TextField("Username", text: $query).autocorrectionDisabled().textInputAutocapitalization(.never).submitLabel(.search).onSubmit { Task { await search() } }
                        if searching { ProgressView() }
                    }
                } footer: { Text(error ?? "Type the whole username, at least three letters.") }
                if let profile = result {
                    Section {
                        HStack(spacing: 12) {
                            PersonBadge(initial: profile.initial)
                            Text(profile.displayTitle).font(.headline)
                            Spacer()
                            Button(sent ? "Sent" : "Add") { Task { await sendRequest(to: profile) } }.buttonStyle(ChipStyle(isOn: !sent)).disabled(sending || sent || profile.id == userId)
                        }
                        .frame(minHeight: 44)
                    }
                }
            }
            .navigationTitle("Find a friend").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Search") { Task { await search() } }.disabled(query.count < 3 || searching) }
            }
        }
        .tint(AtlasDesign.Ink.primary)
    }

    private func search() async {
        guard query.count >= 3, !searching else { return }
        let requested = query
        searching = true
        defer { searching = false }
        error = nil
        sent = false
        do {
            let profile = try await SocialService.shared.searchUser(username: requested)
            guard requested == query else { return }
            result = profile
            if profile == nil { error = "No one has that username." }
        } catch {
            if requested == query && !error.isCancellation {
                self.error = "Couldn’t search for that username. Check your connection and search again."
            }
        }
    }

    private func sendRequest(to profile: FriendProfile) async {
        sending = true
        do {
            try await SocialService.shared.sendFriendRequest(to: profile.id, fromUserId: userId)
            sent = true
        } catch {
            self.error = "Couldn’t send the request. This person may already be a friend."
        }
        sending = false
    }
}
