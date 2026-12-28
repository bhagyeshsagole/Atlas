import OSLog
import Foundation
import Supabase

@MainActor
@Observable
final class SocialService {

    static let shared = SocialService()

    private let db: SupabaseClient

    private let coachAPI: CoachAPI

    init(db: SupabaseClient = SupabaseService.shared.client, coachAPI: CoachAPI = CoachAPI()) {
        self.db = db
        self.coachAPI = coachAPI
    }

    // MARK: - State

    var myUsername: String? = nil
    var friends: [Friendship] = []
    var incomingRequests: [Friendship] = []
    var outgoingRequests: [Friendship] = []
    var pendingShares: [SocialShare] = []

    var isLoading = false
    var error: String? = nil

    enum Part { case username, friends, shares }
    private(set) var failed = LoadFailures<Part>()

    // Set by notification callbacks; consumed by SocialsView on appear
    var pendingDeepLink: SocialDeepLink? = nil
    /// A friend's link that came before the friend list did.
    private var waitingLink: SocialDeepLink?
    private var friendsLoaded = false

    /// Friend links wait for the friend list. The screen can only open someone who is on it.
    func open(_ link: SocialDeepLink) {
        switch link {
        case .friendWorkout, .friendNutrition:
            if friendsLoaded { pendingDeepLink = link } else { waitingLink = link }
        case .coachMessages, .friendRequests:
            waitingLink = nil
            pendingDeepLink = link
        }
    }

    func forget() {
        myUsername = nil
        friends = []
        incomingRequests = []
        outgoingRequests = []
        pendingShares = []
        pendingDeepLink = nil
        waitingLink = nil
        friendsLoaded = false
        error = nil
        failed = LoadFailures()
    }

    // MARK: - Load

    func load(userId: String) async {
        isLoading = true
        defer { isLoading = false }
        await withTaskGroup(of: Void.self) { g in
            g.addTask { await self.fetchUsername(userId: userId) }
            g.addTask { await self.fetchFriendships(userId: userId) }
            g.addTask { await self.fetchPendingShares(userId: userId) }
        }
    }

    // MARK: - Last activity dates per friend

    struct LastActivity {
        var workout: Date?
        var meal: Date?
    }

    /// Returns the most recent workout + food-log timestamps for a friend.
    func fetchLastActivity(friendId: String) async -> LastActivity {
        struct DateRow: Decodable { let started_at: String? }
        struct LogRow: Decodable { let logged_at: String? }
        let workoutRow: [DateRow] = (try? await db
            .from("workouts")
            .select("started_at")
            .eq("user_id", value: friendId)
            .order("started_at", ascending: false)
            .limit(1)
            .execute()
            .value) ?? []

        let mealRow: [LogRow] = (try? await db
            .from("food_logs")
            .select("logged_at")
            .eq("user_id", value: friendId)
            .order("logged_at", ascending: false)
            .limit(1)
            .execute()
            .value) ?? []

        let workout = workoutRow.first?.started_at.flatMap(Timestamp.date)
        let meal    = mealRow.first?.logged_at.flatMap(Timestamp.date)
        return LastActivity(workout: workout, meal: meal)
    }

    // MARK: - Username

    func fetchUsername(userId: String) async {
        do {
            let rows: [AtlasUsername] = try await db
                .from("usernames")
                .select()
                .eq("user_id", value: userId)
                .limit(1)
                .execute()
                .value
            guard db.isSignedIn(as: userId) else { return }
            myUsername = rows.first?.username
            failed.record(.username)
        } catch {
            // Without this, a lost connection asks the athlete to choose a username again.
            AppLogger.social.error("[Social] fetchUsername failed: \(error)")
            if db.isSignedIn(as: userId) { failed.record(.username, error) }
        }
    }

    enum UsernameError: LocalizedError {
        case taken
        case alreadySet
        case invalidFormat
        case serverError(String)
        var errorDescription: String? {
            switch self {
            case .taken: return "That username is taken. Try another."
            case .alreadySet: return "Username can only be set once."
            case .invalidFormat: return "Use 3–20 letters, numbers, or underscores."
            case .serverError(let msg): return msg
            }
        }
    }

    func setUsername(_ username: String, userId: String) async throws {
        guard !userId.isEmpty else {
            throw UsernameError.serverError("Please sign in again and retry.")
        }

        let lower = username.lowercased()
            .trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: " ", with: "_")
        let isValid = lower.range(of: "^[a-z0-9_]{3,20}$", options: .regularExpression) != nil
        guard isValid else { throw UsernameError.invalidFormat }

        // If already set, enforce one-time behavior.
        let mine: AtlasUsername? = try? await db
            .from("usernames")
            .select()
            .eq("user_id", value: userId)
            .single()
            .execute()
            .value
        if let mine {
            if mine.username == lower {
                myUsername = lower
                return
            }
            throw UsernameError.alreadySet
        }

        // Check if taken by someone else before upserting
        struct Row: Codable { let user_id: String }
        let existing: [Row] = (try? await db
            .from("usernames")
            .select("user_id")
            .eq("username", value: lower)
            .limit(1)
            .execute()
            .value) ?? []
        if let found = existing.first, found.user_id != userId {
            throw UsernameError.taken
        }

        do {
            // Ensure users row exists so FK(usernames.user_id -> users.id) passes.
            try await db
                .from("users")
                .upsert(["id": userId], onConflict: "id")
                .execute()

            try await db
                .from("usernames")
                .insert(["user_id": userId, "username": lower])
                .execute()
        } catch let e as PostgrestError {
            let detail = (e.detail ?? "").lowercased()
            if e.code == "23505" {
                if detail.contains("(username)") { throw UsernameError.taken }
                if detail.contains("(user_id)") { throw UsernameError.alreadySet }
            }
            if e.code == "42501" || e.message.lowercased().contains("row-level security") {
                throw UsernameError.serverError("Permission denied. Please sign in again.")
            }
            if e.code == "42P01" {
                throw UsernameError.serverError("Username feature is not available yet.")
            }
            let messageLower = e.message.lowercased()
            let detailLower = (e.detail ?? "").lowercased()
            if e.code == "PGRST204"
                || (messageLower.contains("schema cache") && messageLower.contains("usernames"))
                || (detailLower.contains("schema cache") && detailLower.contains("usernames")) {
                throw UsernameError.serverError("Username setup is still provisioning. Please retry in a moment.")
            }
            if e.code == "23503" {
                throw UsernameError.serverError("Profile setup incomplete. Please sign in again.")
            }
            AppLogger.social.debug("[Social] setUsername unexpected PostgrestError code=\(e.code ?? "nil") message=\(e.message) detail=\(e.detail ?? "nil")")
            throw UsernameError.serverError("Couldn't save username right now. Please try again.")
        } catch {
            throw UsernameError.serverError("Couldn't save username. Check your connection.")
        }
        myUsername = lower
    }

    /// Nil when nobody has this username. Throws when that isn't known.
    func searchUser(username: String) async throws -> FriendProfile? {
        struct Row: Codable {
            let user_id: String
            let username: String
        }
        let rows: [Row] = try await db
            .from("usernames")
            .select("user_id, username")
            .eq("username", value: username.trimmed.lowercased())
            .limit(1)
            .execute()
            .value
        guard let row = rows.first else { return nil }

        // Only the username is public. A name appears once there is a request between them.
        return FriendProfile(id: row.user_id, username: row.username,
                             display_name: await friendNames()[row.user_id.lowercased()], email: nil, streak: nil)
    }

    /// Names of friends and of people with a pending request, keyed by lowercase ID.
    func friendNames() async -> [String: String] {
        struct Row: Decodable { let id: UUID; let display_name: String? }
        do {
            let rows: [Row] = try await db.rpc("friend_names").execute().value
            return Dictionary(rows.compactMap { row in row.display_name.map { (row.id.atlasId, $0) } },
                              uniquingKeysWith: { first, _ in first })
        } catch {
            AppLogger.social.error("[Social] Could not load friend names: \(error)")
            return [:]
        }
    }

    // MARK: - Friendships

    func fetchFriendships(userId: String) async {
        let currentUserId = userId.lowercased()
        struct Row: Codable {
            let id: String
            let from_user: String
            let to_user: String
            let status: Friendship.FriendshipStatus
            let created_at: String
        }
        let rows: [Row]
        do {
            rows = try await db
                .from("friendships")
                .select()
                .or("from_user.eq.\(userId),to_user.eq.\(userId)")
                .execute()
                .value
        } catch {
            AppLogger.social.error("[Social] fetchFriendships failed: \(error)")
            if db.isSignedIn(as: userId) { failed.record(.friends, error) }
            return
        }

        var accepted: [Friendship] = []
        var incoming: [Friendship] = []
        var outgoing: [Friendship] = []

        for row in rows {
            let toUser = row.to_user.lowercased()
            let f = Friendship(id: row.id, from_user: row.from_user,
                               to_user: row.to_user, status: row.status,
                               created_at: row.created_at)
            switch row.status {
            case .accepted:
                accepted.append(f)
            case .pending:
                if toUser == currentUserId { incoming.append(f) }
                else { outgoing.append(f) }
            case .declined:
                break
            }
        }

        // Enrich with profiles
        let allIds = Set(rows.flatMap { [$0.from_user.lowercased(), $0.to_user.lowercased()] })
            .filter { $0 != currentUserId }
        let profiles = await fetchProfiles(ids: Array(allIds))

        func enrich(_ f: Friendship) -> Friendship {
            let fromUser = f.from_user.lowercased()
            let otherId = fromUser == currentUserId ? f.to_user.lowercased() : fromUser
            var copy = f
            copy.profile = profiles[otherId]
            return copy
        }

        guard db.isSignedIn(as: userId) else { return }
        friends = accepted.map(enrich)
        incomingRequests = incoming.map(enrich)
        outgoingRequests = outgoing.map(enrich)
        friendsLoaded = true
        failed.record(.friends)
        if let link = waitingLink {
            waitingLink = nil
            pendingDeepLink = link
        }
        await SocialNotificationService.shared.refreshSubscriptions()
    }

    private func fetchProfiles(ids: [String]) async -> [String: FriendProfile] {
        guard !ids.isEmpty else { return [:] }

        struct UsernameRow: Codable { let user_id: String; let username: String }
        async let names = friendNames()
        async let usernames: [UsernameRow] = (try? await db
            .from("usernames")
            .select("user_id, username")
            .in("user_id", values: ids)
            .execute()
            .value) ?? []

        let (nameMap, rows) = await (names, usernames)
        let usernameMap = Dictionary(rows.map { ($0.user_id.lowercased(), $0.username) }, uniquingKeysWith: { first, _ in first })

        // Ensure every requested ID gets at least a placeholder so callers never
        // receive a nil profile — they can then offer a Remove option instead of
        // silently doing nothing.
        return Dictionary(ids.map { id in
            let key = id.lowercased()
            return (key, FriendProfile(id: id, username: usernameMap[key], display_name: nameMap[key], email: nil, streak: nil))
        }, uniquingKeysWith: { first, _ in first })
    }

    func sendFriendRequest(to userId: String, fromUserId: String) async throws {
        // Remove any stale row (declined, old remove) in either direction before inserting.
        struct IdRow: Codable { let id: String }
        let stale: [IdRow] = (try? await db
            .from("friendships")
            .select("id")
            .or("and(from_user.eq.\(fromUserId),to_user.eq.\(userId)),and(from_user.eq.\(userId),to_user.eq.\(fromUserId))")
            .execute()
            .value) ?? []
        for row in stale {
            _ = try? await db.from("friendships").delete().eq("id", value: row.id).execute()
        }
        try await db
            .from("friendships")
            .insert(["from_user": fromUserId, "to_user": userId, "status": "pending"])
            .execute()
        await fetchFriendships(userId: fromUserId)
        Task { await notifyFriendRequest(toUserId: userId) }
    }

    private func notifyFriendRequest(toUserId: String) async {
        guard let username = myUsername, let token = try? await db.auth.session.accessToken else { return }
        await coachAPI.send(.friendRequest, to: toUserId, from: username, token: token)
    }

    func respondToRequest(friendshipId: String, accept: Bool, userId: String) async throws {
        // Optimistic update so UI reflects immediately
        if let idx = incomingRequests.firstIndex(where: { $0.id == friendshipId }) {
            let req = incomingRequests.remove(at: idx)
            if accept {
                let accepted = Friendship(id: req.id, from_user: req.from_user,
                                         to_user: req.to_user, status: .accepted,
                                         created_at: req.created_at, profile: req.profile)
                friends.append(accepted)
            }
        }
        try await db
            .from("friendships")
            .update(["status": accept ? "accepted" : "declined"])
            .eq("id", value: friendshipId)
            .execute()
        // Small pause so DB write is visible to the read replica, then hard refresh.
        try? await Task.sleep(for: .milliseconds(300))
        await fetchFriendships(userId: userId)
    }

    func removeFriend(friendshipId: String, userId: String) async throws {
        try await db
            .from("friendships")
            .delete()
            .eq("id", value: friendshipId)
            .execute()
        await fetchFriendships(userId: userId)
    }

    // MARK: - Shares

    func fetchPendingShares(userId: String) async {
        struct Row: Codable {
            let id: String
            let from_user_id: String
            let to_user_id: String
            let share_type: SocialShare.ShareType
            let message: String?
            let status: SocialShare.ShareStatus
            let created_at: String
        }
        struct Payload<Content: Decodable>: Decodable { let payload: Content }
        // The type is stored beside the payload. A run or a climb has no exercises to guess from.
        func payload(_ type: SocialShare.ShareType, _ data: Data) throws -> SharePayload {
            let decoder = JSONDecoder()
            return switch type {
            case .workout: .workout(try decoder.decode(Payload<WorkoutSharePayload>.self, from: data).payload)
            case .template: .template(try decoder.decode(Payload<TemplateSharePayload>.self, from: data).payload)
            case .nutrition: .nutrition(try decoder.decode(Payload<NutritionSharePayload>.self, from: data).payload)
            }
        }
        let data: Data
        do {
            data = try await db
                .from("social_shares")
                .select()
                .eq("to_user_id", value: userId)
                .eq("status", value: "pending")
                .order("created_at", ascending: false)
                .execute()
                .data
        } catch {
            AppLogger.social.error("[Social] fetchPendingShares failed: \(error)")
            if db.isSignedIn(as: userId) { failed.record(.shares, error) }
            return
        }

        var rows: [(row: Row, payload: SharePayload)] = []
        if let json = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            let decoder = JSONDecoder()
            for item in json {
                guard let rowData = try? JSONSerialization.data(withJSONObject: item) else { continue }
                if let decoded = try? decoder.decode(Row.self, from: rowData),
                   let content = try? payload(decoded.share_type, rowData) {
                    rows.append((decoded, content))
                } else {
                    let shareId = item["id"] as? String ?? "unknown"
                    let shareType = item["share_type"] as? String ?? "unknown"
                    AppLogger.social.warning("[Social] Skipping malformed share row id=\(shareId, privacy: .private) type=\(shareType, privacy: .public)")
                }
            }
        }

        let senderIds = Array(Set(rows.map(\.row.from_user_id)))
        let profiles = await fetchProfiles(ids: senderIds)

        guard db.isSignedIn(as: userId) else { return }
        failed.record(.shares)
        pendingShares = rows.map { row, payload in
            SocialShare(
                id: row.id,
                from_user_id: row.from_user_id,
                to_user_id: row.to_user_id,
                share_type: row.share_type,
                payload: payload,
                message: row.message,
                status: row.status,
                created_at: row.created_at,
                sender: profiles[row.from_user_id.lowercased()]
            )
        }
    }

    func sendShare(toUserId: String, fromUserId: String, payload: SharePayload,
                   shareType: SocialShare.ShareType, message: String?) async throws {
        struct Insert: Encodable {
            let from_user_id: String
            let to_user_id: String
            let share_type: String
            let payload: SharePayload
            let message: String?
        }
        try await db
            .from("social_shares")
            .insert(Insert(
                from_user_id: fromUserId,
                to_user_id: toUserId,
                share_type: shareType.rawValue,
                payload: payload,
                message: message
            ))
            .execute()
        // Fire-and-forget push notification
        Task { await notifyShareRecipient(toUserId: toUserId, shareType: shareType.rawValue) }
    }

    private func notifyShareRecipient(toUserId: String, shareType: String) async {
        guard let token = try? await db.auth.session.accessToken else { return }
        await coachAPI.send(.share(shareType), to: toUserId, from: myUsername ?? "someone", token: token)
    }

    func respondToShare(shareId: String, accept: Bool, userId: String) async throws {
        try await db
            .from("social_shares")
            .update(["status": accept ? "accepted" : "declined",
                     "responded_at": Date().formatted(.iso8601)])
            .eq("id", value: shareId)
            .execute()
        pendingShares.removeAll { $0.id == shareId }
    }

    /// Saves what was shared, with the athlete's edits, and then marks the share as accepted. If either step
    /// fails, accepting again finishes the work without a second copy.
    func accept(_ share: SocialShare, as edited: SharePayload? = nil, userId: UUID,
                nutrition: NutritionService = .shared) async throws {
        let items = SharedItems(account: userId, client: db)
        switch edited ?? share.payload {
        case .workout(let workout):
            try await items.save(workout, from: share.id)
        case .template(let template):
            try await items.save(template, from: share.id)
        case .nutrition(let meal):
            try await nutrition.logMeal(
                id: SharedItems.id(share.id, userId), userId: userId, mealType: meal.meal_type, description: meal.description,
                calories: meal.calories, proteinG: meal.protein_g, carbsG: meal.carbs_g, fatG: meal.fat_g, fiberG: meal.fiber_g,
                aiAnalysis: nil
            )
        }
        try await respondToShare(shareId: share.id, accept: true, userId: userId.atlasId)
        guard db.isSignedIn(as: userId) else { return }
        switch share.share_type {
        case .workout:
            await WorkoutFeedService.shared.refresh(userId: userId)
            await WidgetSnapshotBuilder.shared.refresh(userId: userId)
        case .template: await ExerciseService.shared.loadTemplates(userId: userId)
        case .nutrition: break
        }
    }

    // MARK: - Friend stats fetching

    // The lists for the old friend screen, which shows a failure as an empty list. Use `FriendDetail` instead.

    func fetchFriendWorkouts(friendId: String) async -> [FriendWorkout] {
        (try? await FriendDetail(friend: friendId, client: db).workouts()) ?? []
    }

    func fetchWorkoutDetail(workoutId: String) async -> [FriendWorkoutSet] {
        // Two-step fetch so exercises RLS doesn't break the entire query
        struct SetRow: Codable {
            let exercise_id: String
            let set_number: Int
            let weight_lb: Double?
            let reps: Int?
            let is_warmup: Bool
        }
        struct ExRow: Codable { let id: String; let name: String }

        let sets: [SetRow] = (try? await db
            .from("workout_sets")
            .select("exercise_id, set_number, weight_lb, reps, is_warmup")
            .eq("workout_id", value: workoutId)
            .order("set_number")
            .execute()
            .value) ?? []

        guard !sets.isEmpty else { return [] }

        let exerciseIds = Array(Set(sets.map(\.exercise_id)))
        let exercises: [ExRow] = (try? await db
            .from("exercises")
            .select("id, name")
            .in("id", values: exerciseIds)
            .execute()
            .value) ?? []

        let nameMap = Dictionary(exercises.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        return sets.map { s in
            FriendWorkoutSet(exercise_name: nameMap[s.exercise_id] ?? "Exercise",
                             set_number: s.set_number,
                             weight_lb: s.weight_lb,
                             reps: s.reps,
                             is_warmup: s.is_warmup)
        }
    }

    func fetchFriendFoodLogs(friendId: String) async -> [FriendFoodLog] {
        (try? await FriendDetail(friend: friendId, client: db).meals()) ?? []
    }

    func fetchFriendHealthMetrics(friendId: String) async -> [FriendHealthMetric] {
        (try? await FriendDetail(friend: friendId, client: db).sleep()) ?? []
    }
}
