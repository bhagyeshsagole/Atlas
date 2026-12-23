import SwiftUI
import Auth

// MARK: - NutritionView
// The Nutrition tab. Renders the gradient dashboard (date strip + month calendar,
// Calories/Protein toggle, swipeable macro pages, Meals/Advices).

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
            Color.black.ignoresSafeArea()
        }
    }
}

#Preview {
    NutritionView()
        .environment(AuthViewModel())
}
