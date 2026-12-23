import SwiftUI
import Auth

struct LogView: View {

    @Environment(AuthViewModel.self) private var auth

    private var userId: UUID? {
        guard case .authenticated(let user) = auth.authState else { return nil }
        return user.id
    }

    var body: some View {
        if let id = userId {
            ActivityFeedView(userId: id)
        } else {
            ZStack {
                Theme.background.ignoresSafeArea()
                ProgressView().tint(Theme.accent)
            }
        }
    }
}

#Preview {
    LogView()
        .environment(AuthViewModel())
}
