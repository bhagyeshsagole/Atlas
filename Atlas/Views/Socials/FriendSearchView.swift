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
            ZStack { Theme.background.ignoresSafeArea()
                VStack(spacing: Theme.Spacing.lg) {
                    // Search bar
                    HStack(spacing: Theme.Spacing.sm) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(Theme.textSecondary)
                        TextField("Search by @username", text: $query)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .onSubmit { Task { await search() } }
                        if searching {
                            ProgressView().scaleEffect(0.8).tint(Theme.accent)
                        }
                    }
                    .padding(Theme.Spacing.sm)
                    .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.Radius.md))
                    .padding(.horizontal, Theme.Spacing.md)

                    if let error {
                        Text(error)
                            .font(Theme.Font.micro)
                            .foregroundStyle(Theme.readinessRed)
                            .padding(.horizontal)
                    }

                    if let profile = result {
                        GlassEffectContainer {
                            HStack(spacing: Theme.Spacing.md) {
                                Circle()
                                    .fill(Theme.accent.opacity(0.2))
                                    .frame(width: 44, height: 44)
                                    .overlay(Text(profile.initial)
                                        .font(Theme.Font.rounded(18, weight: .bold))
                                        .foregroundStyle(Theme.accent))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(profile.displayTitle)
                                        .font(Theme.Font.headline)
                                        .foregroundStyle(Theme.textPrimary)
                                    if let name = profile.display_name {
                                        Text(name)
                                            .font(Theme.Font.caption)
                                            .foregroundStyle(Theme.textSecondary)
                                    }
                                }
                                Spacer()
                                Button {
                                    Task { await sendRequest(to: profile) }
                                } label: {
                                    if sending {
                                        ProgressView().scaleEffect(0.8).tint(.black)
                                    } else if sent {
                                        Label("Sent", systemImage: "checkmark")
                                            .font(Theme.Font.caption)
                                            .fontWeight(.semibold)
                                    } else {
                                        Text("Add")
                                            .font(Theme.Font.caption)
                                            .fontWeight(.bold)
                                    }
                                }
                                .padding(.horizontal, Theme.Spacing.sm)
                                .padding(.vertical, 6)
                                .background(sent ? Theme.readinessGreen : Theme.accent,
                                            in: RoundedRectangle(cornerRadius: Theme.Radius.sm))
                                .foregroundStyle(.black)
                                .disabled(sending || sent || profile.id == userId)
                            }
                            .padding(Theme.Spacing.md)
                            .glassEffect(.regular.tint(Theme.accent.opacity(0.05)),
                                         in: RoundedRectangle(cornerRadius: Theme.Radius.md))
                        }
                        .padding(.horizontal, Theme.Spacing.md)
                    } else if !query.isEmpty && !searching {
                        Text("No user found for \(displayQuery)")
                            .font(Theme.Font.callout)
                            .foregroundStyle(Theme.textSecondary)
                    }

                    Spacer()
                }
                .padding(.top, Theme.Spacing.md)
            }
            .navigationTitle("Find Friends")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(Theme.accent)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Search") { Task { await search() } }
                        .foregroundStyle(Theme.accent)
                        .disabled(query.count < 3)
                }
            }
        }
    }

    private func search() async {
        guard query.count >= 3 else { return }
        searching = true
        error = nil
        result = nil
        sent = false
        result = try? await SocialService.shared.searchUser(username: query)
        if result == nil { error = "No user found." }
        searching = false
    }

    private var displayQuery: String {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let withoutHandle = trimmed.hasPrefix("@") ? String(trimmed.dropFirst()) : trimmed
        guard let first = withoutHandle.first else { return trimmed }
        return String(first).uppercased() + String(withoutHandle.dropFirst())
    }

    private func sendRequest(to profile: FriendProfile) async {
        sending = true
        do {
            try await SocialService.shared.sendFriendRequest(to: profile.id, fromUserId: userId)
            sent = true
        } catch {
            self.error = "Couldn't send request. They may already be a friend."
        }
        sending = false
    }
}
