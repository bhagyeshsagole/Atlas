import SwiftUI
import Auth

// MARK: - NutritionView

struct NutritionView: View {

    @Environment(AuthViewModel.self) private var auth

    private var userId: UUID? {
        guard case .authenticated(let user) = auth.authState else { return nil }
        return user.id
    }

    var body: some View {
        if let id = userId {
            NutritionDashboardView(userId: id, showsCloseButton: false)
        } else {
            AtlasRoom()
        }
    }
}

#Preview {
    NutritionView()
        .environment(AuthViewModel())
}
