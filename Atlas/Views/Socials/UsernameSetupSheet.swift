import SwiftUI
import Auth

struct UsernameSetupSheet: View {

    @Environment(AuthViewModel.self) private var auth
    @Environment(\.dismiss) private var dismiss

    @State private var username = ""
    @State private var isLoading = false
    @State private var error: String? = nil

    private var userId: String {
        guard case .authenticated(let user) = auth.authState else { return "" }
        return user.id.uuidString.lowercased()
    }

    var body: some View {
        NavigationStack {
            ZStack { Theme.background.ignoresSafeArea()
                VStack(spacing: Theme.Spacing.xl) {
                    VStack(spacing: Theme.Spacing.sm) {
                        Image(systemName: "at.circle.fill")
                            .font(.system(size: 52))
                            .foregroundStyle(Theme.accent)
                        Text("Choose Your Username")
                            .font(Theme.Font.rounded(24, weight: .bold))
                            .foregroundStyle(Theme.textPrimary)
                        Text("Friends will find you by this. It can only be set once.")
                            .font(Theme.Font.callout)
                            .foregroundStyle(Theme.textSecondary)
                            .multilineTextAlignment(.center)
                    }

                    VStack(spacing: Theme.Spacing.sm) {
                        HStack {
                            Text("@")
                                .font(Theme.Font.rounded(20, weight: .semibold))
                                .foregroundStyle(Theme.textSecondary)
                            TextField("username", text: $username)
                                .font(Theme.Font.rounded(20, weight: .semibold))
                                .foregroundStyle(Theme.textPrimary)
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                                .onChange(of: username) { _, v in
                                    username = v.lowercased()
                                        .filter { $0.isLetter || $0.isNumber || $0 == "_" }
                                    if username.count > 20 { username = String(username.prefix(20)) }
                                }
                        }
                        .padding(Theme.Spacing.md)
                        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.Radius.md))

                        Text("3–20 characters, letters, numbers, underscores only")
                            .font(Theme.Font.micro)
                            .foregroundStyle(Theme.textSecondary)

                        if let error {
                            Text(error)
                                .font(Theme.Font.micro)
                                .foregroundStyle(Theme.readinessRed)
                        }
                    }

                    Button {
                        Task { await submit() }
                    } label: {
                        if isLoading {
                            ProgressView().tint(.black)
                        } else {
                            Text("Set Username")
                                .font(Theme.Font.rounded(16, weight: .bold))
                                .foregroundStyle(.black)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(isValid ? Theme.accent : Theme.textSecondary.opacity(0.3),
                                in: RoundedRectangle(cornerRadius: Theme.Radius.md))
                    .disabled(!isValid || isLoading)

                    Spacer()
                }
                .padding(Theme.Spacing.xl)
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var isValid: Bool { username.count >= 3 }

    private func submit() async {
        guard !userId.isEmpty else {
            error = "Please sign in again and retry."
            return
        }
        isLoading = true
        error = nil
        do {
            try await SocialService.shared.setUsername(username, userId: userId)
            dismiss()
        } catch let e as SocialService.UsernameError {
            self.error = e.errorDescription
        } catch {
            self.error = "Couldn't save username. Check your connection."
        }
        isLoading = false
    }
}
