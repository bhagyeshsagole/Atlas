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
            AtlasForm {
                Section {
                    HStack(spacing: 2) {
                        Text("@").foregroundStyle(AtlasDesign.Ink.secondary).accessibilityHidden(true)
                        TextField("username", text: $username).autocorrectionDisabled().textInputAutocapitalization(.never).submitLabel(.done).onSubmit { if isValid { Task { await submit() } } }
                            .onChange(of: username) { _, text in username = String(text.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "_" }.prefix(20)) }
                    }
                    .font(.title2)
                } header: { Text("Choose your username") } footer: {
                    Text(error ?? "Friends find you by this name. You can only set it once. Use 3 to 20 letters, numbers or underscores.")
                }
                Section { Button("Set username") { Task { await submit() } }.buttonStyle(AtlasActionStyle(emphasis: .primary, showsProgress: isLoading)).disabled(!isValid || isLoading) }
                    .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            }
            .navigationTitle("Username").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Not now") { dismiss() } } }
        }
        .tint(AtlasDesign.Ink.primary)
    }

    private var isValid: Bool { username.count >= 3 }

    private func submit() async {
        guard !userId.isEmpty else {
            error = "Sign in again, then set it."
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
            self.error = "Couldn’t save the username. Check your connection."
        }
        isLoading = false
    }
}
