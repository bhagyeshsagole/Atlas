import OSLog
import Foundation
import Supabase
import UserNotifications

// MARK: - Model

struct CoachMessage: Codable, Identifiable, Equatable {
    let id: String
    let sender_id: String
    let recipient_id: String
    let content: String
    let read_at: String?
    let created_at: String
}

// MARK: - MessagesService

@MainActor
@Observable
final class MessagesService {

    static let shared = MessagesService()

    private let supabase: SupabaseClient
    private let setBadge: @MainActor (Int) -> Void

    init(supabase: SupabaseClient = SupabaseService.shared.client,
         setBadge: @escaping @MainActor (Int) -> Void = { UNUserNotificationCenter.current().setBadgeCount($0) }) {
        self.supabase = supabase
        self.setBadge = setBadge
    }

    var messages: [CoachMessage] = []
    /// Pushes set the app icon's badge. Only unread messages keep it there.
    var unreadCount: Int = 0 { didSet { setBadge(unreadCount) } }
    var isLoading = false
    private(set) var loadFailed = false

    struct Banner: Equatable {
        let senderName: String
        let content: String
    }

    var banner: Banner? = nil

    private var realtimeChannel: RealtimeChannelV2?
    private var liveTasks: [Task<Void, Never>] = []
    private var currentUserId: String?
    private var bannerTask: Task<Void, Never>?

    /// New messages arrive without a push while this is true.
    var isLive: Bool { realtimeChannel?.status == .subscribed }

    // MARK: - Start / Stop

    /// Safe to call again. The same account keeps its subscription.
    func start(userId: String) async {
        if currentUserId != userId { await stop() }
        follow(userId)
        await fetchMessages(userId: userId)
        guard currentUserId == userId, realtimeChannel == nil else { return }
        await subscribeRealtime(userId: userId)
    }

    /// Accepts events for this account only.
    func follow(_ account: String) { currentUserId = account }

    func stop() async {
        let channel = realtimeChannel
        // Clear first, because the next account can sign in before the server answers.
        realtimeChannel = nil
        liveTasks.forEach { $0.cancel() }
        liveTasks = []
        currentUserId = nil
        messages = []
        loadFailed = false
        unreadCount = 0
        bannerTask?.cancel()
        banner = nil
        if let channel { await supabase.removeChannel(channel) }
    }

    /// Adds a live message once, and only for the account that is signed in now.
    func receive(_ message: CoachMessage, for account: String) {
        guard currentUserId == account, message.recipient_id.lowercased() == account.lowercased(),
              !messages.contains(where: { $0.id == message.id }) else { return }
        messages.insert(message, at: 0)
        if message.read_at == nil {
            unreadCount += 1
            showBanner(message)
        }
    }

    // MARK: - Fetch

    func fetchMessages(userId: String) async {
        isLoading = true
        defer { isLoading = false }

        do {
            let fetched: [CoachMessage] = try await supabase
                .from("coach_messages")
                .select()
                .eq("recipient_id", value: userId)
                .order("created_at", ascending: false)
                .limit(100)
                .execute()
                .value
            guard supabase.isSignedIn(as: userId) else { return }
            messages = fetched
            loadFailed = false
        } catch {
            AppLogger.social.error("[Messages] fetchMessages failed: \(error)")
            if supabase.isSignedIn(as: userId), !error.isCancellation { loadFailed = true }
            return
        }
        recalcUnread(userId: userId)
    }

    // MARK: - Mark messages as read

    func markAllRead(userId: String) async {
        do {
            try await supabase
                .from("coach_messages")
                .update(["read_at": ISO8601DateFormatter().string(from: Date())])
                .eq("recipient_id", value: userId)
                .is("read_at", value: nil)
                .execute()
        } catch {
            // The server still counts them as unread, and so does the next load.
            AppLogger.social.error("[Messages] markAllRead failed: \(error)")
            return
        }
        guard supabase.isSignedIn(as: userId) else { return }

        for i in messages.indices {
            if messages[i].recipient_id == userId && messages[i].read_at == nil {
                messages[i] = CoachMessage(
                    id: messages[i].id,
                    sender_id: messages[i].sender_id,
                    recipient_id: messages[i].recipient_id,
                    content: messages[i].content,
                    read_at: ISO8601DateFormatter().string(from: Date()),
                    created_at: messages[i].created_at
                )
            }
        }
        unreadCount = 0
    }

    // MARK: - Realtime

    private func subscribeRealtime(userId: String) async {
        let channel = supabase.channel("coach_messages:\(userId)")
        realtimeChannel = channel

        let changes = channel.postgresChange(
            InsertAction.self,
            schema: "public",
            table: "coach_messages",
            filter: .eq("recipient_id", value: userId)
        )

        do {
            try await channel.subscribeWithError()
        } catch {
            AppLogger.social.error("[Messages] Realtime subscribe failed: \(error)")
            // Forget it, so the next start tries again.
            if realtimeChannel === channel { realtimeChannel = nil }
            await supabase.removeChannel(channel)
            return
        }
        guard realtimeChannel === channel else {
            await supabase.removeChannel(channel)
            return
        }

        liveTasks = [
            Task { [weak self] in
                for await change in changes {
                    guard let message = try? change.decodeRecord(as: CoachMessage.self, decoder: JSONDecoder()) else { continue }
                    self?.receive(message, for: userId)
                }
            },
            Task { [weak self] in
                var connection = Reconnection()
                for await status in channel.statusChange where connection.returned(connected: status == .subscribed) {
                    await self?.fetchMessages(userId: userId)
                }
            }
        ]
    }

    // MARK: - In-app banner

    private func showBanner(_ msg: CoachMessage) {
        let coachName = CoachService.shared.connection?.coach?.full_name ?? "Your Coach"
        banner = Banner(senderName: coachName, content: msg.content)
        bannerTask?.cancel()
        bannerTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            await MainActor.run { self.banner = nil }
        }
    }

    // MARK: - Helpers

    private func recalcUnread(userId: String) {
        unreadCount = messages.filter { $0.recipient_id == userId && $0.read_at == nil }.count
    }
}
