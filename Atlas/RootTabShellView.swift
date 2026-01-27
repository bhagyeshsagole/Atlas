import SwiftUI

enum AppTab: Hashable {
    case home
    case friends
    case stats
}

struct RootTabShellView: View {
    @EnvironmentObject private var authStore: AuthStore
    @State private var selectedTab: AppTab = .home

    let startWorkout: () -> Void
    let openSettings: () -> Void

    private let tabHeight: CGFloat = 70
    private let tabBottomPadding: CGFloat = 10
    private let startButtonGapAboveTab: CGFloat = 16

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                switch selectedTab {
                case .home:
                    HomeView(
                        startWorkout: { startWorkout() },
                        openSettings: openSettings
                    )
                case .friends:
                    FriendsView()
                case .stats:
                    StatsView()
                }
            }
            .animation(nil, value: selectedTab)
            .atlasBackground()
            .atlasBackgroundTheme(backgroundTheme(for: selectedTab))

        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            FloatingPillTabBar(selectedTab: $selectedTab)
                .padding(.horizontal, 16)
                .padding(.bottom, tabBottomPadding)
        }
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .ignoresSafeArea(.keyboard, edges: .bottom)
    }

    private func backgroundTheme(for tab: AppTab) -> BackgroundTheme {
        switch tab {
        case .home: return .home
        case .friends: return .friends
        case .stats: return .stats
        }
    }

}
