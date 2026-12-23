import OSLog
import AppIntents
import CoreSpotlight
import SwiftUI
import UIKit
import UserNotifications

// MARK: - AppDelegate (remote push token handling)
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        BackgroundTaskService.shared.registerBackgroundTasks()
        // Refresh donated parameter values and force iOS 26 to rebuild Atlas's
        // App Shortcut catalogue after an update instead of keeping stale tiles.
        Task { @MainActor in
            AtlasShortcuts.updateAppShortcutParameters()
        }
        NotificationService.shared.resumeHealthPrompt()
        return true
    }

    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        let token = deviceToken.map { String(format: "%02.2hhx", $0) }.joined()
        Task { await NotificationService.shared.uploadAPNSToken(token) }
    }

    func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: Error
    ) {
        AppLogger.auth.error("APNs registration failed: \(error.localizedDescription)")
    }
}

@main
struct AtlasApp: App {

    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @State private var auth = AuthViewModel()
    @State private var preferences = UserPreferences.shared
    // Singleton — accessed by any view via @Environment(WorkoutSessionManager.self)
    private let sessionManager = WorkoutSessionManager.shared
    private let climbingSessionManager = ClimbingSessionManager.shared

    init() {
        ErrorMonitoring.configure()
        ReviewPromptManager.shared.beginSession()
        // Set delegate early so notification taps are handled even on cold launch
        UNUserNotificationCenter.current().delegate = NotificationService.shared
        ChangeRestIntent.change = { WorkoutSessionManager.shared.changeRest(by: $0) }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(auth)
                .environment(preferences)
                .environment(sessionManager)
                .environment(climbingSessionManager)
                .environment(AthleteSession.shared)
                #if DEBUG
                .atlasDebugMenuTrigger()
                #endif
                .preferredColorScheme(auth.isAuthenticated && auth.onboardingComplete ? .dark : nil)
                .onOpenURL { url in
                    handleIncomingURL(url)
                }
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                    // Universal Links arrive as a web-browsing activity. Normalize
                    // the https link to its atlas:// equivalent and route it
                    // through the same handler as the custom scheme.
                    guard let webURL = activity.webpageURL,
                          let atlasURL = AppDeepLinkRouter.normalizeUniversalLink(webURL) else { return }
                    handleIncomingURL(atlasURL)
                }
                .onContinueUserActivity(CSSearchableItemActionType) { activity in
                    // Items that Atlas put in Spotlight use their link as the ID.
                    guard let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String, let url = URL(string: id) else { return }
                    handleIncomingURL(url)
                }
                .sheet(isPresented: Binding(
                    get: { auth.isPasswordRecoveryPresented },
                    set: { auth.isPasswordRecoveryPresented = $0 }
                ), onDismiss: { auth.recoveryDismissed() }) {
                    Recovery(auth: auth)
                }
        }
    }

    /// Takes widget links, Siri links and web links that were turned into `atlas://`.
    private func handleIncomingURL(_ url: URL) {
        guard !AppDeepLinkRouter.shared.route(url) else { return }
        auth.handleAuthRedirect(url)
    }
}

private struct PasswordRecoverySheet: View {
    let auth: AuthViewModel
    @State private var password = ""
    @State private var confirmation = ""

    var body: some View {
        NavigationStack {
            VStack(spacing: Theme.Spacing.md) {
                Text("Set a new password for your Atlas account.")
                    .font(Theme.Font.callout).foregroundStyle(Theme.textSecondary)
                SecureField("New password", text: $password)
                    .textContentType(.newPassword).padding(14)
                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                SecureField("Confirm password", text: $confirmation)
                    .textContentType(.newPassword).padding(14)
                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                Button("Update Password") {
                    Task { await auth.updateRecoveredPassword(password) }
                }
                .font(Theme.Font.headline).foregroundStyle(.black)
                .frame(maxWidth: .infinity).frame(height: 50)
                .background(.white, in: Capsule())
                .disabled(password.count < 6 || password != confirmation || auth.isLoading)
                .opacity(password.count < 6 || password != confirmation ? 0.5 : 1)
                if let error = auth.errorMessage {
                    Text(error).font(Theme.Font.caption).foregroundStyle(Theme.readinessRed)
                }
                Spacer()
            }
            .padding(Theme.Spacing.lg)
            .atlasBackground()
            .navigationTitle("New Password")
        }
    }
}
