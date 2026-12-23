import OSLog
import Foundation
import UserNotifications
import Supabase

// MARK: - Deep Link Model

enum SocialDeepLink: Equatable {
    case friendWorkout(friendId: String, workoutId: String)
    case friendNutrition(friendId: String)
    case coachMessages
    case friendRequests
}

// MARK: - Per-Friend Notification Preferences

struct FriendNotifPrefs {
    var workoutNotifications: Bool = true
    var mealNotifications: Bool    = true
    var muted: Bool                = false
}

// MARK: - SocialNotificationService
//
// While Atlas is open, friends' new workouts and meals arrive live and become local alerts.
// Otherwise notify-friend-activity sends a push. Both use the same identifiers.

@MainActor
@Observable
final class SocialNotificationService {

    static let shared = SocialNotificationService()

    init(db: SupabaseClient = SupabaseService.shared.client, defaults: UserDefaults = .standard) {
        self.db = db
        self.defaults = defaults
    }

    private let db: SupabaseClient
    private let defaults: UserDefaults
    private let center = UNUserNotificationCenter.current()

    // MARK: - UserDefaults keys for global social prefs

    private enum Keys {
        static let friendWorkoutsEnabled = "socialNotif.friendWorkouts"
        static let friendMealsEnabled    = "socialNotif.friendMeals"
        static let friendRequestsEnabled = "socialNotif.friendRequests"
    }

    // MARK: - Global Preferences (Settings-level)

    var friendWorkoutsEnabled: Bool {
        get { defaults.object(forKey: Keys.friendWorkoutsEnabled) as? Bool ?? true }
        set {
            defaults.set(newValue, forKey: Keys.friendWorkoutsEnabled)
            syncGlobalPref(column: "notify_friend_workouts", value: newValue)
        }
    }
    var friendMealsEnabled: Bool {
        get { defaults.object(forKey: Keys.friendMealsEnabled) as? Bool ?? true }
        set {
            defaults.set(newValue, forKey: Keys.friendMealsEnabled)
            syncGlobalPref(column: "notify_friend_meals", value: newValue)
        }
    }
    var friendRequestsEnabled: Bool {
        get { defaults.object(forKey: Keys.friendRequestsEnabled) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Keys.friendRequestsEnabled) }
    }

    /// Mirrors the local toggle to `profiles` — this is the only place the
    /// background push pipeline (notify-friend-activity) can see it, since
    /// everything above is otherwise local-only UserDefaults.
    private func syncGlobalPref(column: String, value: Bool) {
        guard let userId = currentUserId else { return }
        Task {
            do {
                try await db.from("profiles").update([column: value]).eq("id", value: userId).execute()
            } catch {
                AppLogger.social.error("[SocialNotif] \(column) was not saved: \(error)")
            }
        }
    }

    /// The toggles belong to the account, and the server keeps them.
    private func loadGlobalPrefs(userId: String) async {
        struct Row: Decodable { let notify_friend_workouts: Bool?; let notify_friend_meals: Bool? }
        guard let rows: [Row] = try? await db.from("profiles")
            .select("notify_friend_workouts, notify_friend_meals").eq("id", value: userId).limit(1).execute().value,
              currentUserId == userId, let row = rows.first else { return }
        defaults.set(row.notify_friend_workouts ?? true, forKey: Keys.friendWorkoutsEnabled)
        defaults.set(row.notify_friend_meals ?? true, forKey: Keys.friendMealsEnabled)
    }

    // MARK: - Per-Friend Preferences (cached in memory)

    private var friendPrefsCache: [String: FriendNotifPrefs] = [:]

    // MARK: - State

    private var currentUserId: String?
    private var friendIds: Set<String> = []
    private var friendshipChannel: RealtimeChannelV2?
    // Workout and meal channels are rebuilt whenever the accepted friend set changes.
    private var realtimeChannels: [RealtimeChannelV2] = []
    private var friendTasks: [Task<Void, Never>] = []
    private var friendshipTasks: [Task<Void, Never>] = []

    // Anti-spam: "type-friendId" → last notification Date
    private var lastNotifTime: [String: Date] = [:]
    private let rateLimitInterval: TimeInterval = 3600

    // Meal batching: friendId → pending batch
    private struct MealBatch {
        var count: Int = 0
        var calories: Int = 0
        var proteinG: Double = 0
        var lastLogId: String = ""
        var lastMealType: String = ""
        var scheduledAt: Date = Date()
    }
    private var pendingMeals: [String: MealBatch] = [:]

    // Display name cache
    private var nameCache: [String: String] = [:]

    // MARK: - Lifecycle

    func start(userId: String) async {
        if currentUserId != userId { await stop() }
        currentUserId = userId
        await loadGlobalPrefs(userId: userId)
        await loadFriendPrefs(userId: userId)
        guard currentUserId == userId else { return }
        if friendshipChannel == nil {
            await subscribeToFriendships(userId: userId)
        }
        await refreshSubscriptions()
    }

    func stop() async {
        // Clear first, because the next account can sign in before the server answers.
        let channels = realtimeChannels + [friendshipChannel].compactMap { $0 }
        realtimeChannels.removeAll()
        friendshipChannel = nil
        (friendTasks + friendshipTasks).forEach { $0.cancel() }
        friendTasks = []
        friendshipTasks = []
        friendIds.removeAll()
        if currentUserId != nil {
            [Keys.friendWorkoutsEnabled, Keys.friendMealsEnabled].forEach(defaults.removeObject)
        }
        currentUserId = nil
        lastNotifTime.removeAll()
        center.removePendingNotificationRequests(
            withIdentifiers: pendingMeals.keys.map(mealNotificationIdentifier)
        )
        pendingMeals.removeAll()
        nameCache.removeAll()
        friendPrefsCache.removeAll()
        for channel in channels { await db.removeChannel(channel) }
    }

    /// Call whenever the user's friend list changes (e.g. add/remove friend).
    func refreshSubscriptions() async {
        guard let userId = currentUserId else { return }
        let newIds = Set(SocialService.shared.friends.compactMap { $0.profile?.id.lowercased() })
        guard newIds != friendIds else { return }
        friendIds = newIds
        let old = realtimeChannels
        realtimeChannels = []
        friendTasks.forEach { $0.cancel() }
        friendTasks = []
        for channel in old { await db.removeChannel(channel) }
        // A newer friend list or a sign-out takes over from here.
        guard currentUserId == userId, friendIds == newIds, !newIds.isEmpty else { return }
        await setupFriendActivityChannels(userId: userId)
    }

    // MARK: - Realtime Channel Setup

    private func setupFriendActivityChannels(userId: String) async {
        await subscribeToWorkouts(userId: userId)
        await subscribeToFoodLogs(userId: userId)
    }

    private func subscribeToWorkouts(userId: String) async {
        let ch = db.channel("atlas-social-workouts-\(userId)")
        // Scope the subscription server-side to friends only, instead of streaming
        // every user's inserts and discarding non-friend rows client-side.
        // `friendIds` is guaranteed non-empty here (see refreshSubscriptions()).
        let changes = ch.postgresChange(
            InsertAction.self, schema: "public", table: "workouts",
            filter: .in("user_id", values: Array(friendIds))
        )
        guard await connectFriendChannel(ch) else { return }
        friendTasks.append(Task { [weak self] in
            for await evt in changes { await self?.handleWorkoutInsert(evt) }
        })
    }

    private func subscribeToFoodLogs(userId: String) async {
        let ch = db.channel("atlas-social-food-\(userId)")
        // Same server-side friend scoping as subscribeToWorkouts(); friendIds is
        // guaranteed non-empty here (see refreshSubscriptions()).
        let changes = ch.postgresChange(
            InsertAction.self, schema: "public", table: "food_logs",
            filter: .in("user_id", values: Array(friendIds))
        )
        guard await connectFriendChannel(ch) else { return }
        friendTasks.append(Task { [weak self] in
            for await evt in changes { await self?.handleFoodLogInsert(evt) }
        })
    }

    /// False when it could not connect, or when a sign-out or a new friend list replaced it meanwhile.
    private func connectFriendChannel(_ channel: RealtimeChannelV2) async -> Bool {
        realtimeChannels.append(channel)
        do {
            try await channel.subscribeWithError()
        } catch {
            AppLogger.social.error("[SocialNotif] friend activity subscribe error: \(error)")
            // Forget the list, so the next refresh tries again.
            if realtimeChannels.contains(where: { $0 === channel }) { friendIds.removeAll() }
            realtimeChannels.removeAll { $0 === channel }
            await db.removeChannel(channel)
            return false
        }
        if realtimeChannels.contains(where: { $0 === channel }) { return true }
        await db.removeChannel(channel)
        return false
    }

    private func subscribeToFriendships(userId: String) async {
        let ch = db.channel("atlas-social-friendships-\(userId)")
        let inserts = ch.postgresChange(InsertAction.self,  schema: "public", table: "friendships",
                                        filter: .eq("to_user", value: userId))
        let updates = ch.postgresChange(UpdateAction.self, schema: "public", table: "friendships",
                                        filter: .eq("from_user", value: userId))
        friendshipChannel = ch
        do {
            try await ch.subscribeWithError()
        } catch {
            AppLogger.social.error("[SocialNotif] friendships subscribe error: \(error)")
            if friendshipChannel === ch { friendshipChannel = nil }
            await db.removeChannel(ch)
            return
        }
        guard friendshipChannel === ch else {
            await db.removeChannel(ch)
            return
        }
        friendshipTasks = [
            Task { [weak self] in
                for await evt in inserts { await self?.handleFriendshipInsert(evt) }
            },
            Task { [weak self] in
                for await evt in updates { await self?.handleFriendshipUpdate(evt) }
            },
            Task { [weak self] in
                var connection = Reconnection()
                for await status in ch.statusChange where connection.returned(connected: status == .subscribed) {
                    await self?.reloadFriends(for: userId)
                }
            }
        ]
    }

    // MARK: - Event Handlers

    private func handleWorkoutInsert(_ evt: InsertAction) async {
        guard friendWorkoutsEnabled else { return }
        guard let myId = currentUserId?.lowercased() else { return }

        struct Row: Decodable {
            let id: String; let user_id: String
            let title: String?; let duration_seconds: Int?; let workout_type: String?
            let started_at: String?; let ended_at: String?
        }
        guard let row = try? evt.decodeRecord(as: Row.self, decoder: JSONDecoder()),
              FriendAlert.isNews(row.ended_at ?? row.started_at) else { return }
        let friendId = row.user_id.lowercased()
        guard friendId != myId, friendIds.contains(friendId) else { return }
        guard !isRateLimited("workout", friendId) else { return }
        guard canNotify(friendId: friendId, type: .workout) else { return }

        markRateLimited("workout", friendId)
        let name = await resolvedName(id: friendId)
        let label = row.title ?? workoutLabel(row.workout_type)
        // e.g. "Strength training · 2h 15m"
        let durStr = row.duration_seconds.map { " · \(formatDuration($0))" } ?? ""
        await fire(
            id: "friend-workout-\(row.id)",
            title: "\(name) just finished a workout",
            body: "\(label)\(durStr)",
            info: ["type": "friend_workout", "friendId": friendId, "workoutId": row.id]
        )
    }

    private func handleFoodLogInsert(_ evt: InsertAction) async {
        guard friendMealsEnabled else { return }
        guard let myId = currentUserId?.lowercased() else { return }

        struct Row: Decodable {
            let id: String; let user_id: String
            let calories: Int?; let protein_g: Double?; let meal_type: String?
            let logged_at: String?
        }
        guard let row = try? evt.decodeRecord(as: Row.self, decoder: JSONDecoder()), FriendAlert.isNews(row.logged_at) else { return }
        let friendId = row.user_id.lowercased()
        guard friendId != myId, friendIds.contains(friendId) else { return }
        guard canNotify(friendId: friendId, type: .meal) else { return }

        await accumulateMeal(friendId: friendId, logId: row.id,
                              calories: row.calories ?? 0, protein: row.protein_g ?? 0,
                              mealType: row.meal_type ?? "")
    }

    private func accumulateMeal(friendId: String, logId: String, calories: Int, protein: Double, mealType: String) async {
        let now = Date()
        let existing = pendingMeals[friendId]
        let isActiveBatch = existing.map { now.timeIntervalSince($0.scheduledAt) <= 15 } ?? false
        if !isActiveBatch, isRateLimited("meal", friendId) { return }

        var batch = isActiveBatch ? (existing ?? MealBatch()) : MealBatch(scheduledAt: now)
        batch.count       += 1
        batch.calories    += calories
        batch.proteinG    += protein
        batch.lastLogId    = logId
        batch.lastMealType = mealType
        batch.scheduledAt  = now
        pendingMeals[friendId] = batch
        if !isActiveBatch { markRateLimited("meal", friendId) }
        await scheduleMealNotification(friendId: friendId, batch: batch)
    }

    private func scheduleMealNotification(friendId: String, batch: MealBatch) async {
        let name  = await resolvedName(id: friendId)
        // e.g. "Alex logged lunch" / "Alex logged 3 meals"
        let mealLabel = mealTypeLabel(batch.lastMealType)
        let title = batch.count > 1
            ? "\(name) logged \(batch.count) meals"
            : "\(name) logged \(mealLabel)"
        // e.g. "650 cal · 45g protein"
        let calStr = "\(batch.calories) cal"
        let protStr = batch.proteinG > 0 ? " · \(Int(batch.proteinG))g protein" : ""
        let body = "\(calStr)\(protStr)"

        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = ["type": "friend_meal", "friendId": friendId, "logId": batch.lastLogId]
        content.categoryIdentifier = AtlasNotificationCategory.friendMeal.rawValue
        content.soften()
        let identifier = mealNotificationIdentifier(friendId)
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        let request = UNNotificationRequest(
            identifier: identifier,
            content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 3, repeats: false)
        )
        do {
            try await center.add(request)
        } catch {
            AppLogger.notifications.error("[SocialNotif] meal notification schedule failed: \(error)")
        }
    }

    private func mealNotificationIdentifier(_ friendId: String) -> String {
        "friend-meal-batch-\(friendId)"
    }

    /// The lists change even when alerts are off.
    private func reloadFriends(for account: String) async {
        guard currentUserId == account else { return }
        await SocialService.shared.fetchFriendships(userId: account)
    }

    private func handleFriendshipInsert(_ evt: InsertAction) async {
        guard let account = currentUserId else { return }
        await reloadFriends(for: account)
        guard friendRequestsEnabled, currentUserId == account else { return }
        struct Row: Decodable { let id: String; let from_user: String; let status: String }
        guard let row = try? evt.decodeRecord(as: Row.self, decoder: JSONDecoder()), row.status == "pending" else { return }
        let name = await resolvedName(id: row.from_user.lowercased())
        await fire(
            id: "friend-req-\(row.id)",
            title: "New friend request",
            body: "\(name) wants to connect",
            info: ["type": "friend_request", "fromUserId": row.from_user.lowercased()]
        )
    }

    private func handleFriendshipUpdate(_ evt: UpdateAction) async {
        guard let account = currentUserId else { return }
        await reloadFriends(for: account)
        guard friendRequestsEnabled, currentUserId == account else { return }
        struct Row: Decodable { let id: String; let to_user: String; let status: String }
        guard let row = try? evt.decodeRecord(as: Row.self, decoder: JSONDecoder()), row.status == "accepted" else { return }
        let name = await resolvedName(id: row.to_user.lowercased())
        await fire(
            id: "friend-accepted-\(row.id)",
            title: "Friend request accepted",
            body: "\(name) accepted your request",
            info: ["type": "friend_request_accepted", "friendId": row.to_user]
        )
    }

    // MARK: - Per-Friend Preference Checks

    private enum NotifType { case workout, meal }

    private func canNotify(friendId: String, type: NotifType) -> Bool {
        let prefs = friendPrefsCache[friendId] ?? FriendNotifPrefs()
        if prefs.muted { return false }
        switch type {
        case .workout: return prefs.workoutNotifications
        case .meal:    return prefs.mealNotifications
        }
    }

    // MARK: - Per-Friend Preference Load / Update

    private func loadFriendPrefs(userId: String) async {
        struct Row: Decodable {
            let friend_id: String
            let workout_notifications: Bool
            let meal_notifications: Bool
            let muted: Bool
        }
        let rows: [Row] = (try? await db
            .from("friend_notification_preferences")
            .select("friend_id, workout_notifications, meal_notifications, muted")
            .eq("user_id", value: userId)
            .execute()
            .value) ?? []
        guard currentUserId == userId else { return }

        for row in rows {
            friendPrefsCache[row.friend_id.lowercased()] = FriendNotifPrefs(
                workoutNotifications: row.workout_notifications,
                mealNotifications:    row.meal_notifications,
                muted:                row.muted
            )
        }
    }

    /// Called from FriendProfileView when a toggle changes.
    func updateFriendPref(friendId: String, prefs: FriendNotifPrefs) {
        friendPrefsCache[friendId.lowercased()] = prefs
        guard let userId = currentUserId else { return }
        Task {
            struct PrefRow: Encodable {
                let user_id: String
                let friend_id: String
                let workout_notifications: Bool
                let meal_notifications: Bool
                let muted: Bool
            }
            _ = try? await db
                .from("friend_notification_preferences")
                .upsert(PrefRow(
                    user_id: userId,
                    friend_id: friendId,
                    workout_notifications: prefs.workoutNotifications,
                    meal_notifications: prefs.mealNotifications,
                    muted: prefs.muted
                ), onConflict: "user_id,friend_id")
                .execute()
        }
    }

    func friendPrefs(for friendId: String) -> FriendNotifPrefs {
        friendPrefsCache[friendId.lowercased()] ?? FriendNotifPrefs()
    }

    // MARK: - Notification Firing

    private func fire(id: String, title: String, body: String, info: [String: Any]) async {
        let content = UNMutableNotificationContent()
        content.title    = title
        content.body     = body
        content.sound    = .default
        content.userInfo = info
        content.soften()
        // Give the banner its action button and keep local/remote consistent by
        // deriving the category from the same `type` key both paths use.
        if let type = info["type"] as? String,
           let category = AtlasNotificationCategory.forPayloadType(type) {
            content.categoryIdentifier = category.rawValue
        }
        // A nil trigger delivers immediately. The old 0.1-second trigger was
        // rejected by iOS (the minimum is one second) and `try?` hid the error.
        let req = UNNotificationRequest(identifier: id, content: content, trigger: nil)
        do {
            try await center.add(req)
        } catch {
            AppLogger.notifications.error("[SocialNotif] immediate notification failed: \(error)")
        }
    }

    // MARK: - Rate Limiting

    private func isRateLimited(_ type: String, _ friendId: String) -> Bool {
        guard let last = lastNotifTime["\(type)-\(friendId)"] else { return false }
        return Date().timeIntervalSince(last) < rateLimitInterval
    }
    private func markRateLimited(_ type: String, _ friendId: String) {
        lastNotifTime["\(type)-\(friendId)"] = Date()
    }

    // MARK: - Helpers

    private func resolvedName(id: String) async -> String {
        if let cached = nameCache[id] { return cached }
        if let p = SocialService.shared.friends.first(where: { $0.profile?.id.lowercased() == id })?.profile {
            let n = p.username.map { "@\($0)" } ?? p.display_name ?? "Your friend"
            nameCache[id] = n; return n
        }
        if let name = await SocialService.shared.friendNames()[id.lowercased()] {
            nameCache[id] = name
            return name
        }
        return "Your friend"
    }

    private func workoutLabel(_ type: String?) -> String {
        switch type {
        case "lift": return "Strength training"
        case "run":  return "Run"
        case "swim": return "Swim"
        default:     return "Workout"
        }
    }

    private func mealTypeLabel(_ type: String) -> String {
        switch type {
        case "breakfast":    return "breakfast"
        case "lunch":        return "lunch"
        case "dinner":       return "dinner"
        case "snack":        return "a snack"
        case "pre_workout":  return "a pre-workout meal"
        case "post_workout": return "a post-workout meal"
        default:             return "a meal"
        }
    }

    private func formatDuration(_ seconds: Int) -> String {
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        if h > 0 { return m > 0 ? "\(h)h \(m)m" : "\(h)h" }
        return "\(m)m"
    }
}
