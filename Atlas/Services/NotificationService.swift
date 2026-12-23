import OSLog
import Foundation
import UIKit
import UserNotifications
import HealthKit
import Supabase

// MARK: - NotificationService
// Manages the supported local notification types:
//   1. Morning recovery check-in — 7 AM daily
//   2. Evening nutrition reminder — 10 PM, only if no meals logged
//   3. Post-workout prompt — 30 s after a new HK workout with no Atlas log

@MainActor
final class NotificationService: NSObject {

    static let shared = NotificationService()

    private let center   = UNUserNotificationCenter.current()
    private let store    = HKHealthStore()
    private let supabase = SupabaseService.shared.client

    // MARK: - UserDefaults keys for notification toggles

    private enum Keys {
        static let morningEnabled     = "notif.morningEnabled"
        static let eveningEnabled     = "notif.eveningEnabled"
        static let postWorkoutEnabled = "notif.postWorkoutEnabled"
        static let permissionAsked    = "notif.permissionAsked"
        static let morningHour        = "notif.morningHour"
        static let morningMinute      = "notif.morningMinute"
        static let eveningHour        = "notif.eveningHour"
        static let eveningMinute      = "notif.eveningMinute"
        static let lastMealDay        = "notif.lastMealLoggedDay"
    }

    // Observable toggles (read/written from Settings)
    var morningEnabled: Bool {
        get { UserDefaults.standard.object(forKey: Keys.morningEnabled) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: Keys.morningEnabled); applyMorningToggle(newValue) }
    }
    var eveningEnabled: Bool {
        get { UserDefaults.standard.object(forKey: Keys.eveningEnabled) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: Keys.eveningEnabled); applyEveningToggle(newValue) }
    }
    var postWorkoutEnabled: Bool {
        get { UserDefaults.standard.object(forKey: Keys.postWorkoutEnabled) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: Keys.postWorkoutEnabled)
            applyPostWorkoutToggle(newValue)
        }
    }

    // Time preferences — reschedule immediately on change
    var morningHour: Int {
        get { UserDefaults.standard.object(forKey: Keys.morningHour) as? Int ?? 7 }
        set { UserDefaults.standard.set(newValue, forKey: Keys.morningHour); scheduleMorningCheckIn() }
    }
    var morningMinute: Int {
        get { UserDefaults.standard.object(forKey: Keys.morningMinute) as? Int ?? 0 }
        set { UserDefaults.standard.set(newValue, forKey: Keys.morningMinute); scheduleMorningCheckIn() }
    }
    var eveningHour: Int {
        get { UserDefaults.standard.object(forKey: Keys.eveningHour) as? Int ?? 22 }
        set { UserDefaults.standard.set(newValue, forKey: Keys.eveningHour); scheduleConditionalEveningReminder() }
    }
    var eveningMinute: Int {
        get { UserDefaults.standard.object(forKey: Keys.eveningMinute) as? Int ?? 0 }
        set { UserDefaults.standard.set(newValue, forKey: Keys.eveningMinute); scheduleConditionalEveningReminder() }
    }

    var quietHours: QuietHours? {
        get { .saved() }
        set {
            QuietHours.save(newValue)
            scheduleMorningCheckIn()
            scheduleConditionalEveningReminder()
        }
    }

    // MARK: - Deep-link callbacks
    // RootView still sets these. Taps now go through AppDeepLinkRouter, which keeps them until a screen exists.
    var onMorningTap:              (() -> Void)?
    var onEveningTap:              (() -> Void)?
    var onPostWorkoutTap:          ((Date) -> Void)?
    var onFriendWorkoutTap:        ((_ friendId: String, _ workoutId: String) -> Void)?
    var onFriendMealTap:           ((_ friendId: String) -> Void)?
    var onFriendRequestTap:        (() -> Void)?
    var onCoachMessageTap:         (() -> Void)?

    private var workoutObserverQuery: HKObserverQuery?
    /// Changes whenever tonight's reminder is decided again, so an older answer can't bring it back.
    private var eveningRequest = UUID()
    private var echo = AlertEcho()
    /// Where Apple delivers pushes for this device.
    private var pushToken: String?

    private override init() {
        super.init()
        center.delegate = self
        AtlasNotificationCategory.registerAll()
    }

    // MARK: - Permission request (called after sign-in / onboarding)

    func requestPermissionIfNeeded() async {
        let alreadyAsked = UserDefaults.standard.bool(forKey: Keys.permissionAsked)
        guard !alreadyAsked else { return }
        UserDefaults.standard.set(true, forKey: Keys.permissionAsked)

        let granted: Bool
        do {
            granted = try await center.requestAuthorization(options: [.alert, .badge, .sound])
        } catch {
            AppLogger.notifications.error("[Notifications] requestAuthorization failed: \(error)")
            granted = false
        }
        AppLogger.notifications.info("[Notifications] Permission granted: \(granted)")

        if granted {
            scheduleMorningCheckIn()
            scheduleConditionalEveningReminder()
            await MainActor.run {
                UIApplication.shared.registerForRemoteNotifications()
            }
        }
    }

    /// Vitals alerts were removed. Clear requests delivered by older app builds too.
    func removeLegacyVitalsNotifications() {
        Task {
            let pending = await center.pendingNotificationRequests()
            let pendingIDs = pending
                .filter { $0.identifier.hasPrefix("vitals-") || $0.content.userInfo["type"] as? String == "vitals-outlier" }
                .map(\.identifier)
            center.removePendingNotificationRequests(withIdentifiers: pendingIDs)

            let delivered = await center.deliveredNotifications()
            let deliveredIDs = delivered
                .filter { $0.request.identifier.hasPrefix("vitals-") || $0.request.content.userInfo["type"] as? String == "vitals-outlier" }
                .map(\.request.identifier)
            center.removeDeliveredNotifications(withIdentifiers: deliveredIDs)
        }
    }

    // MARK: - Remote push token upload

    /// Runs before sign-out, because the server only takes this from the signed-in account.
    func releasePushToken() async {
        guard let pushToken, let account = supabase.auth.currentUser?.id else { return }
        do {
            try await supabase.from("profiles")
                .update(["apns_token": AnyJSON.null])
                .eq("id", value: account.atlasId)
                .eq("apns_token", value: pushToken)
                .execute()
        } catch {
            AppLogger.notifications.error("[Notifications] Failed to release APNS token: \(error)")
        }
    }

    /// Stops everything addressed to the account that just left. The next sign-in schedules its own.
    func forget() {
        UIApplication.shared.unregisterForRemoteNotifications()
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
        UserDefaults.standard.removeObject(forKey: Keys.lastMealDay)
        eveningRequest = UUID()
        center.setBadgeCount(0)
        if let workoutObserverQuery {
            store.stop(workoutObserverQuery)
            self.workoutObserverQuery = nil
        }
    }

    func uploadAPNSToken(_ token: String) async {
        pushToken = token
        guard let user = try? await supabase.auth.session.user else { return }
        // Upsert, not update — an athlete who's never connected to a coach may
        // have no `profiles` row yet, and `.update()` silently no-ops when the
        // row doesn't exist, so the token would never actually get stored.
        struct ProfileTokenUpsert: Encodable {
            let id: String
            let email: String
            let apns_token: String
        }
        do {
            try await supabase
                .from("profiles")
                .upsert(
                    ProfileTokenUpsert(
                        id: user.id.uuidString.lowercased(),
                        email: user.email ?? "",
                        apns_token: token
                    ),
                    onConflict: "id"
                )
                .execute()
        } catch {
            AppLogger.notifications.error("[Notifications] Failed to upload APNS token: \(error)")
        }
    }

    // Called on each app launch (after permission is granted) to keep things fresh
    func scheduleAllIfAuthorized() {
        Task {
            let settings = await center.notificationSettings()
            guard settings.authorizationStatus == .authorized else { return }
            scheduleMorningCheckIn()
            scheduleConditionalEveningReminder()
            enableWorkoutBackgroundDelivery()
            removeLegacyVitalsNotifications()
            // Refresh APNs token on every launch so Supabase always has a current token
            await MainActor.run { UIApplication.shared.registerForRemoteNotifications() }
        }
    }

    // MARK: - 1. Morning Check-in (7 AM daily)

    private let morningID = "morning-checkin"

    private let morningBodies = [
        "Check your recovery status and plan today's training.",
        "See how you slept and whether you're ready to train.",
        "Your recovery metrics are ready. Start your day informed.",
        "Open Atlas to see today's readiness score.",
        "Morning! Your HRV and sleep data are waiting."
    ]

    func scheduleMorningCheckIn() {
        guard morningEnabled else { return }
        center.removePendingNotificationRequests(withIdentifiers: [morningID])

        let content = UNMutableNotificationContent()
        content.title = "Good morning"
        content.body  = morningBodies[Calendar.current.component(.weekday, from: Date()) % morningBodies.count]
        content.sound = .default

        let time = DailyReminder.morning(hour: morningHour, minute: morningMinute, silent: quietHours)
        let trigger = UNCalendarNotificationTrigger(dateMatching: time, repeats: true)
        let request = UNNotificationRequest(identifier: morningID, content: content, trigger: trigger)
        center.add(request) { error in
            if let error { AppLogger.notifications.error("[Notifications] Morning check-in schedule failed: \(error)") }
            else         { AppLogger.notifications.info("[Notifications] Morning check-in scheduled for 7:00 AM daily") }
        }
    }

    private func applyMorningToggle(_ on: Bool) {
        if on { scheduleMorningCheckIn() }
        else  { center.removePendingNotificationRequests(withIdentifiers: [morningID]) }
    }

    // MARK: - 2. Evening Nutrition Reminder (10 PM, conditional)

    func todayEveningID() -> String {
        "evening-nutrition-\(DateFormatter.cached("yyyy-MM-dd").string(from: Date()))"
    }

    /// Call on app launch each day and after granting permission.
    func scheduleConditionalEveningReminder() {
        let id = todayEveningID()
        eveningRequest = UUID()
        // Clear the previous version first so time changes and late launches
        // cannot leave a stale request behind.
        center.removePendingNotificationRequests(withIdentifiers: [id])
        guard eveningEnabled else {
            return
        }

        guard let time = DailyReminder.evening(hour: eveningHour, minute: eveningMinute, silent: quietHours) else { return }

        let request = eveningRequest
        Task {
            let hasFood = await checkIfFoodLoggedToday()
            if hasFood {
                center.removePendingNotificationRequests(withIdentifiers: [id])
                AppLogger.notifications.warning("[Notifications] Food already logged today — skipping evening reminder")
                return
            }

            // A meal, a setting or a sign-out can change this while the server answers.
            guard request == eveningRequest, eveningEnabled else { return }

            let content = UNMutableNotificationContent()
            content.title              = "Log today's nutrition"
            content.body               = "You haven't logged any meals today. A quick log keeps you on track."
            content.sound              = .default
            content.categoryIdentifier = "nutrition-reminder"

            let trigger = UNCalendarNotificationTrigger(dateMatching: time, repeats: false)
            do {
                try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
                AppLogger.notifications.info("[Notifications] Evening nutrition reminder scheduled for tonight at \(self.eveningHour):\(String(format: "%02d", self.eveningMinute)) (id: \(id))")
            } catch {
                AppLogger.notifications.error("[Notifications] Evening reminder schedule failed: \(error)")
            }
        }
    }

    /// Call whenever a meal is logged — cancels tonight's reminder.
    func recordMealLogged(at date: Date = Date()) {
        guard Calendar.current.isDateInToday(date) else { return }

        UserDefaults.standard.set(
            DateFormatter.cached("yyyy-MM-dd").string(from: date),
            forKey: Keys.lastMealDay
        )
        let id = todayEveningID()
        eveningRequest = UUID()
        center.removePendingNotificationRequests(withIdentifiers: [id])
        AppLogger.notifications.debug("[Notifications] Cancelled evening nutrition reminder — meal was logged")
    }

    func cancelEveningReminderForToday() {
        recordMealLogged()
    }

    private func applyEveningToggle(_ on: Bool) {
        if on { scheduleConditionalEveningReminder() }
        else  { center.removePendingNotificationRequests(withIdentifiers: [todayEveningID()]) }
    }

    private func applyPostWorkoutToggle(_ on: Bool) {
        if on {
            enableWorkoutBackgroundDelivery()
            return
        }

        if let workoutObserverQuery {
            store.stop(workoutObserverQuery)
            self.workoutObserverQuery = nil
        }
        store.disableBackgroundDelivery(for: HKObjectType.workoutType()) { _, _ in }
        Task {
            let pending = await center.pendingNotificationRequests()
            let ids = pending.filter { $0.identifier.hasPrefix("post-workout-") }.map(\.identifier)
            center.removePendingNotificationRequests(withIdentifiers: ids)
        }
    }

    private func checkIfFoodLoggedToday() async -> Bool {
        let todayKey = DateFormatter.cached("yyyy-MM-dd").string(from: Date())
        if UserDefaults.standard.string(forKey: Keys.lastMealDay) == todayKey {
            return true
        }

        let summary = NutritionService.shared.todaySummary
        if !summary.logs.isEmpty {
            return true
        }

        guard let userId = UUID(uuidString: SupabaseService.shared.currentUserId) else {
            // Without an authenticated user, never claim they failed to log.
            return true
        }

        struct FoodLogID: Decodable { let id: UUID }
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: Date())
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        do {
            let rows: [FoodLogID] = try await supabase
                .from("food_logs")
                .select("id")
                .eq("user_id", value: userId.atlasId)
                .gte("logged_at", value: formatter.string(from: start))
                .lt("logged_at", value: formatter.string(from: end))
                .limit(1)
                .execute()
                .value
            if !rows.isEmpty {
                recordMealLogged()
                return true
            }
            return false
        } catch {
            // A reminder must never be scheduled from an unknown/error state.
            AppLogger.notifications.error("[Notifications] Could not verify today's food logs; skipping reminder: \(error)")
            return true
        }
    }

    // MARK: - 3. Post-workout HK observer

    func enableWorkoutBackgroundDelivery() {
        guard HKHealthStore.isHealthDataAvailable() else { return }

        let workoutType = HKObjectType.workoutType()

        store.enableBackgroundDelivery(for: workoutType, frequency: .immediate) { success, error in
            if let error { AppLogger.notifications.error("[Notifications] Background delivery enable failed: \(error)") }
            else         { AppLogger.notifications.debug("[Notifications] HK background delivery for workouts: \(success)") }
        }

        // Remove previous observer if any
        if let old = workoutObserverQuery { store.stop(old) }

        let query = HKObserverQuery(sampleType: workoutType, predicate: nil) { [weak self] _, completionHandler, error in
            // Health may suspend Atlas as soon as this is called, so the check finishes first.
            nonisolated(unsafe) let done = completionHandler
            guard error == nil else { return done() }
            Task { @MainActor [weak self] in
                await self?.handleNewWorkoutDetected()
                done()
            }
        }
        store.execute(query)
        workoutObserverQuery = query
    }

    /// Health wakes Atlas for a new workout, which only works if this runs during launch.
    func resumeHealthPrompt() {
        guard postWorkoutEnabled, supabase.auth.currentUser != nil else { return }
        Task {
            guard await center.notificationSettings().authorizationStatus == .authorized else { return }
            enableWorkoutBackgroundDelivery()
        }
    }

    private func handleNewWorkoutDetected() async {
        guard postWorkoutEnabled, let account = supabase.auth.currentUser?.id else { return }
        guard let workout = await fetchMostRecentHKWorkout() else { return }
        let prompt = HealthPrompt()
        guard prompt.isDue(workout.uuid, ended: workout.endDate) else { return }

        let time = DateInterval(start: workout.startDate, end: workout.endDate)
        let drafts = Drafts()
        if let session = drafts.marker(.workout) ?? drafts.marker(.climbing),
           HealthPrompt.overlaps(time, DateInterval(start: session.startedAt, end: max(session.startedAt, .now))) {
            // The athlete is already logging this one.
            return
        }
        do {
            guard try await !HealthPrompt.isLogged(time, by: account, in: supabase) else { return prompt.record(workout.uuid) }
        } catch {
            // Health reports it again at the next launch, when the answer may be known.
            AppLogger.notifications.error("[Notifications] Could not check saved workouts: \(error)")
            return
        }
        // The setting or the account can change during that request, and two reports can arrive together.
        guard postWorkoutEnabled, supabase.isSignedIn(as: account), prompt.isDue(workout.uuid, ended: workout.endDate) else { return }
        prompt.record(workout.uuid)

        let typeString: String
        switch workout.workoutActivityType {
        case .running:  typeString = "run"
        case .walking:  typeString = "walk"
        case .cycling:  typeString = "cycling session"
        default:        typeString = "strength session"
        }
        let duration = max(1, Int(workout.duration / 60))

        let content = UNMutableNotificationContent()
        content.title              = "Workout complete"
        content.body               = "Your \(duration)-min \(typeString) just ended. Add your exercises and sets in Atlas."
        content.sound              = .default
        content.categoryIdentifier = "post-workout"
        content.userInfo           = ["workoutStartDate": workout.startDate.timeIntervalSince1970]
        content.soften()

        // 30-second delay so Watch sync finishes first
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 30, repeats: false)
        let id = "post-workout-\(workout.uuid.uuidString)"
        let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)

        do {
            try await center.add(request)
            AppLogger.notifications.debug("[Notifications] Scheduled post-workout notification (id: \(id))")
        } catch {
            AppLogger.notifications.error("[Notifications] Post-workout schedule failed: \(error)")
        }
    }

    private func fetchMostRecentHKWorkout() async -> HKWorkout? {
        let sortDescriptor = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)
        return await withCheckedContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: HKObjectType.workoutType(),
                predicate: nil,
                limit: 1,
                sortDescriptors: [sortDescriptor]
            ) { _, samples, _ in
                continuation.resume(returning: samples?.first as? HKWorkout)
            }
            store.execute(query)
        }
    }
}

// MARK: - UNUserNotificationCenterDelegate

extension NotificationService: UNUserNotificationCenterDelegate {

    /// Alerts also show while Atlas is open, except a second copy of one that was just on screen.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        let content = notification.request.content
        let key = AlertEcho.key(id: notification.request.identifier, payload: content.userInfo)
        let isMessage = content.userInfo["type"] as? String == "coach_message"
        let timer = notification.request.identifier.hasPrefix(TimerAlert.prefix) ? (content.userInfo["topic"] as? String).flatMap(AlertPlan.Topic.init(rawValue:)) : nil
        func decide() -> UNNotificationPresentationOptions {
            MainActor.assumeIsolated { present(key: key, isMessage: isMessage, timer: timer) }
        }
        completionHandler(Thread.isMainThread ? decide() : DispatchQueue.main.sync(execute: decide))
    }

    private func present(key: String, isMessage: Bool, timer: AlertPlan.Topic?) -> UNNotificationPresentationOptions {
        // The screen with the timer already counts and taps. The athlete started it, so silent hours don't hold it back.
        if let timer { return timer == .restOver && !WorkoutSessionManager.shared.isWorkoutPresented ? [.banner, .sound] : [] }
        if isMessage {
            // Atlas shows its own banner for a live message. A running session covers that banner.
            let covered = WorkoutSessionManager.shared.isWorkoutPresented || ClimbingSessionManager.shared.isSessionPresented
            guard covered || !MessagesService.shared.isLive else { return [] }
        }
        guard echo.isNew(key) else { return [] }
        return quietHours?.contains(.now) == true ? [.list] : [.banner, .sound]
    }

    /// Every action opens Atlas at the same place as a tap. Swiping an alert away opens nothing.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let request = response.notification.request
        let route = NotificationRoute(requestID: request.identifier, payload: request.content.userInfo,
                                      category: request.content.categoryIdentifier, action: response.actionIdentifier)
        if let route {
            Task { @MainActor in AppDeepLinkRouter.shared.receive(route) }
        }
        completionHandler()
    }
}
