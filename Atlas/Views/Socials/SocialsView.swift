import SwiftUI
import Auth

// MARK: - SocialsView

struct SocialsView: View {

    @Environment(AuthViewModel.self) private var auth
    private var social = SocialService.shared

    @State private var showUsernameSetup  = false
    @State private var showSearch         = false
    @State private var showMessages       = false
    @State private var selectedFriend: Friendship? = nil
    @State private var friendToRemove: Friendship? = nil
    @State private var selectedShare: SocialShare? = nil
    @State private var tab: SocialTab = .friends
    @State private var requestActionInFlight: Set<String> = []
    @State private var requestActionError: String? = nil
    @State private var lastActivity: [String: SocialService.LastActivity] = [:]
    @Namespace private var tabNS

    private var msgService = MessagesService.shared

    private var userId: String {
        guard case .authenticated(let user) = auth.authState else { return "" }
        return user.id.uuidString.lowercased()
    }

    enum SocialTab: String, CaseIterable, Identifiable {
        case friends, requests, shares
        var id: String { rawValue }
        var label: String {
            switch self {
            case .friends:  return "Friends"
            case .requests: return "Requests"
            case .shares:   return "Inbox"
            }
        }
    }

    // Sort friends by most recent activity (workout or meal).
    private var sortedFriends: [Friendship] {
        social.friends.sorted { a, b in
            let aDate = lastDate(for: a)
            let bDate = lastDate(for: b)
            switch (aDate, bDate) {
            case (let l?, let r?): return l > r
            case (.some, nil):     return true
            case (nil, .some):     return false
            default:               return false
            }
        }
    }

    private func lastDate(for f: Friendship) -> Date? {
        guard let p = f.profile else { return nil }
        let la = lastActivity[p.id]
        return [la?.workout, la?.meal].compactMap { $0 }.max()
    }

    var body: some View {
        ZStack {
            // Gradient backdrop — inspired by the Stats green / Nutrition blue
            Color.black.ignoresSafeArea()
            LinearGradient(
                colors: [Color(hex: "1A3A5C"), Color(hex: "0B1E30").opacity(0.6),
                         Color(hex: "050E18").opacity(0.4), Color.black],
                startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                topBar
                tabPicker
                    .padding(.horizontal, 20)
                    .padding(.bottom, 12)

                ScrollView {
                    VStack(spacing: 14) {
                        if let err = requestActionError {
                            Text(err)
                                .font(Theme.Font.micro)
                                .foregroundStyle(Theme.readinessRed)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 20)
                        }
                        switch tab {
                        case .friends:  friendsList
                        case .requests: requestsList
                        case .shares:   sharesList
                        }
                        Spacer().frame(height: 100)
                    }
                    .padding(.horizontal, 20)
                }
                .scrollIndicators(.hidden)
                .refreshable { await reload() }
            }
        }
        .sheet(isPresented: $showUsernameSetup) {
            UsernameSetupSheet()
                .presentationBackground(Theme.background)
                .onDisappear { Task { await social.fetchUsername(userId: userId) } }
        }
        .sheet(isPresented: $showSearch) {
            FriendSearchView().presentationBackground(Theme.background)
        }
        .sheet(isPresented: $showMessages) {
            MessagesView().presentationBackground(Theme.background)
        }
        .sheet(item: $selectedFriend) { friendship in
            if let profile = friendship.profile,
               profile.username != nil || profile.display_name != nil {
                FriendProfileView(friend: profile, friendshipId: friendship.id)
                    .presentationBackground(Color.black)
            } else {
                BrokenFriendSheet(friendship: friendship, userId: userId)
                    .presentationBackground(Theme.background)
                    .presentationDetents([.fraction(0.35)])
            }
        }
        .confirmationDialog("Remove Friend?",
                            isPresented: Binding(
                                get: { friendToRemove != nil },
                                set: { if !$0 { friendToRemove = nil } }
                            ),
                            titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                guard let f = friendToRemove else { return }
                Task { try? await social.removeFriend(friendshipId: f.id, userId: userId) }
                friendToRemove = nil
            }
            Button("Cancel", role: .cancel) { friendToRemove = nil }
        } message: {
            Text("This will remove the connection. You can re-add them later.")
        }
        .sheet(item: $selectedShare) { share in
            ShareReviewRouter(share: share, userId: userId)
                .presentationBackground(Theme.background)
        }
        .task {
            await reload()
            if social.myUsername == nil && !userId.isEmpty { showUsernameSetup = true }
        }
        .onChange(of: social.pendingDeepLink) { _, link in
            guard let link else { return }
            consumeDeepLink(link)
        }
        .onAppear {
            if let link = social.pendingDeepLink { consumeDeepLink(link) }
        }
    }

    // MARK: - Top bar

    private var topBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Socials")
                    .font(.system(size: 26, weight: .bold, design: .serif))
                    .foregroundStyle(.white)
                if let un = social.myUsername {
                    Text(cleanDisplayName(un))
                        .font(Theme.Font.micro)
                        .foregroundStyle(.white.opacity(0.5))
                }
            }
            Spacer()

            // Coach messages
            Button { showMessages = true } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "message.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .contentShape(Circle())
                        .glassEffect(.regular.interactive(), in: Circle())
                    if msgService.unreadCount > 0 {
                        Circle().fill(Theme.readinessRed).frame(width: 8, height: 8)
                            .padding(4)
                    }
                }
            }
            .buttonStyle(.plain)

            // Add friend
            Button { showSearch = true } label: {
                Image(systemName: "person.badge.plus")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .contentShape(Circle())
                    .glassEffect(.regular.interactive(), in: Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 20)
        .padding(.top, 6)
        .padding(.bottom, 16)
    }

    // MARK: - Tab picker (sliding pill)

    @Namespace private var segNS

    private var tabPicker: some View {
        HStack(spacing: 4) {
            ForEach(SocialTab.allCases) { t in
                let on = tab == t
                let badge = badge(for: t)
                Button {
                    withAnimation(.snappy(duration: 0.25)) { tab = t }
                    Haptics.selection()
                } label: {
                    ZStack(alignment: .topTrailing) {
                        Text(t.label)
                            .font(Theme.Font.rounded(15, weight: .semibold))
                            .foregroundStyle(on ? Color(hex: "1E5FE0") : .white.opacity(0.8))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background {
                                if on {
                                    Capsule().fill(.white)
                                        .matchedGeometryEffect(id: "socialPill", in: tabNS)
                                }
                            }
                            .contentShape(Capsule())
                        if badge > 0 {
                            Circle().fill(Theme.readinessRed)
                                .frame(width: 8, height: 8)
                                .offset(x: -4, y: 4)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .glassEffect(.regular, in: Capsule())
    }

    private func badge(for t: SocialTab) -> Int {
        switch t {
        case .requests: return social.incomingRequests.count
        case .shares:   return social.pendingShares.count
        default:        return 0
        }
    }

    // MARK: - Friends list (sorted by last active)

    @ViewBuilder
    private var friendsList: some View {
        if social.isLoading {
            ProgressView().tint(.white).padding(.top, 40)
        } else if social.friends.isEmpty {
            socialEmptyState(icon: "person.2", text: "No friends yet",
                             sub: "Tap the person+ icon to find friends by username")
        } else {
            ForEach(sortedFriends) { friendship in
                friendCard(friendship)
            }
        }
    }

    private func friendCard(_ friendship: Friendship) -> some View {
        let profile = friendship.profile
        let isUnknown = profile.map { $0.username == nil && $0.display_name == nil && $0.email == nil } ?? true
        let la = profile.flatMap { lastActivity[$0.id] }

        return Button { selectedFriend = friendship } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    // Avatar circle
                    ZStack {
                        Circle()
                            .fill(Color(hex: "1E5FE0").opacity(0.25))
                            .glassEffect(.regular, in: Circle())
                        Text(isUnknown ? "?" : (profile?.initial ?? "?"))
                            .font(Theme.Font.rounded(17, weight: .bold))
                            .foregroundStyle(.white)
                    }
                    .frame(width: 46, height: 46)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(isUnknown ? "Unknown user" : (profile?.displayTitle ?? "Unknown"))
                            .font(Theme.Font.rounded(16, weight: .semibold))
                            .foregroundStyle(isUnknown ? .white.opacity(0.5) : .white)
                            .lineLimit(1)
                        if let streak = profile?.streak, streak > 0 {
                            Label("\(streak) wk streak", systemImage: "bolt.fill")
                                .font(Theme.Font.micro)
                                .foregroundStyle(Color(hex: "FFD60A"))
                        }
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.35))
                }

                // Last-active strip — shows workout + meal timings
                if !isUnknown, let la {
                    HStack(spacing: 8) {
                        if let w = la.workout {
                            activityBadge(icon: "dumbbell.fill", label: "Workout",
                                          ago: timeAgo(w), color: Color(hex: "30D158"))
                        }
                        if let m = la.meal {
                            activityBadge(icon: "fork.knife", label: "Meal",
                                          ago: timeAgo(m), color: Color(hex: "8FC0FF"))
                        }
                        if la.workout == nil && la.meal == nil {
                            Text("No recent activity")
                                .font(Theme.Font.micro)
                                .foregroundStyle(.white.opacity(0.35))
                        }
                    }
                }
            }
            .padding(16)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) {
                Task { try? await social.removeFriend(friendshipId: friendship.id, userId: userId) }
            } label: {
                Label("Remove", systemImage: "person.badge.minus")
            }
        }
    }

    private func activityBadge(icon: String, label: String, ago: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(color)
            Text("\(label) \(ago)")
                .font(Theme.Font.micro)
                .foregroundStyle(.white.opacity(0.7))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(color.opacity(0.12), in: Capsule())
        .overlay(Capsule().stroke(color.opacity(0.3), lineWidth: 0.5))
    }

    // MARK: - Requests

    @ViewBuilder
    private var requestsList: some View {
        if social.incomingRequests.isEmpty && social.outgoingRequests.isEmpty {
            socialEmptyState(icon: "person.crop.circle.badge.questionmark",
                             text: "No pending requests",
                             sub: "Friend requests will appear here")
        } else {
            if !social.incomingRequests.isEmpty {
                sectionLabel("Incoming")
                ForEach(social.incomingRequests) { req in requestCard(req, incoming: true) }
            }
            if !social.outgoingRequests.isEmpty {
                sectionLabel("Sent")
                ForEach(social.outgoingRequests) { req in requestCard(req, incoming: false) }
            }
        }
    }

    private func requestCard(_ req: Friendship, incoming: Bool) -> some View {
        let isBusy = requestActionInFlight.contains(req.id)
        return HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color(hex: "1E5FE0").opacity(0.25))
                    .glassEffect(.regular, in: Circle())
                Text(req.profile?.initial ?? "?")
                    .font(Theme.Font.rounded(17, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 46, height: 46)

            VStack(alignment: .leading, spacing: 3) {
                Text(req.profile?.displayTitle ?? "Unknown")
                    .font(Theme.Font.rounded(16, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(incoming ? "Wants to be your friend" : "Request sent")
                    .font(Theme.Font.micro)
                    .foregroundStyle(.white.opacity(0.55))
            }
            Spacer()
            if incoming {
                HStack(spacing: 8) {
                    requestActionButton(label: "Accept", icon: "checkmark", color: Theme.readinessGreen, busy: isBusy) {
                        handleRequest(friendshipId: req.id, accept: true)
                    }
                    .disabled(isBusy)
                    requestActionButton(label: "Decline", icon: "xmark", color: Theme.readinessRed, busy: isBusy) {
                        handleRequest(friendshipId: req.id, accept: false)
                    }
                    .disabled(isBusy)
                }
            } else {
                Text("Sent").font(Theme.Font.micro).fontWeight(.semibold)
                    .foregroundStyle(.white.opacity(0.4))
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(.white.opacity(0.08), in: Capsule())
            }
        }
        .padding(16)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    // MARK: - Inbox

    @ViewBuilder
    private var sharesList: some View {
        if social.pendingShares.isEmpty {
            socialEmptyState(icon: "tray", text: "Nothing in your inbox",
                             sub: "When friends share workouts, templates, or meals they'll appear here")
        } else {
            ForEach(social.pendingShares) { share in shareCard(share) }
        }
    }

    private func shareCard(_ share: SocialShare) -> some View {
        let color = shareColor(share.share_type)
        return Button { selectedShare = share } label: {
            HStack(spacing: 14) {
                Image(systemName: shareIcon(share.share_type))
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(color)
                    .frame(width: 36, height: 36)
                    .background(color.opacity(0.15), in: Circle())

                VStack(alignment: .leading, spacing: 3) {
                    Text(shareTitle(share))
                        .font(Theme.Font.rounded(15, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text("From \(share.sender?.displayTitle ?? "someone")")
                        .font(Theme.Font.micro)
                        .foregroundStyle(.white.opacity(0.55))
                    if let msg = share.message {
                        Text("\"\(msg)\"")
                            .font(Theme.Font.micro)
                            .foregroundStyle(Color(hex: "8FC0FF"))
                            .lineLimit(1)
                    }
                }
                Spacer()
                Text("Review")
                    .font(Theme.Font.rounded(13, weight: .bold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(color, in: Capsule())
            }
            .padding(16)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Helpers

    private func sectionLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .bold, design: .rounded))
            .foregroundStyle(.white.opacity(0.45))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 4)
    }

    private func requestActionButton(label: String, icon: String, color: Color, busy: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                if busy {
                    ProgressView().scaleEffect(0.65).tint(.white)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 17, weight: .bold))
                }
            }
            .foregroundStyle(.white)
            .frame(width: 46, height: 46)
            .background(color, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func cleanDisplayName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let withoutHandle = trimmed.hasPrefix("@") ? String(trimmed.dropFirst()) : trimmed
        guard let first = withoutHandle.first else { return trimmed }
        return String(first).uppercased() + String(withoutHandle.dropFirst())
    }

    private func socialEmptyState(icon: String, text: String, sub: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(.white.opacity(0.4))
            Text(text)
                .font(Theme.Font.rounded(17, weight: .semibold))
                .foregroundStyle(.white)
            Text(sub)
                .font(Theme.Font.caption)
                .foregroundStyle(.white.opacity(0.5))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
    }

    private func shareIcon(_ type: SocialShare.ShareType) -> String {
        switch type {
        case .workout:   "dumbbell.fill"
        case .template:  "list.clipboard.fill"
        case .nutrition: "fork.knife"
        }
    }

    private func shareColor(_ type: SocialShare.ShareType) -> Color {
        switch type {
        case .workout:   Theme.metricSleep
        case .template:  Color(hex: "8FC0FF")
        case .nutrition: Theme.metricHRV
        }
    }

    private func shareTitle(_ share: SocialShare) -> String {
        switch share.payload {
        case .workout(let w):   return w.title ?? "Workout"
        case .template(let t):  return t.name
        case .nutrition(let n): return n.description
        }
    }

    // MARK: - Time ago formatter

    private func timeAgo(_ date: Date) -> String {
        let secs = Int(Date().timeIntervalSince(date))
        if secs < 60            { return "just now" }
        if secs < 3600          { return "\(secs / 60)m ago" }
        if secs < 86400         { return "\(secs / 3600)h ago" }
        if secs < 86400 * 2     { return "yesterday" }
        if secs < 86400 * 7     { return "\(secs / 86400)d ago" }
        if secs < 86400 * 14    { return "last week" }
        if secs < 86400 * 60   {
            let weeks = secs / (86400 * 7)
            return "\(weeks)w ago"
        }
        let f = DateFormatter.cached("MMMM")
        return f.string(from: date)
    }

    // MARK: - Data

    private func reload() async {
        guard !userId.isEmpty else { return }
        await social.load(userId: userId)
        // Fetch last-activity for every friend in parallel
        await withTaskGroup(of: (String, SocialService.LastActivity).self) { g in
            for f in social.friends {
                guard let pid = f.profile?.id else { continue }
                g.addTask {
                    let la = await social.fetchLastActivity(friendId: pid)
                    return (pid, la)
                }
            }
            for await (pid, la) in g {
                lastActivity[pid] = la
            }
        }
    }

    private func consumeDeepLink(_ link: SocialDeepLink) {
        social.pendingDeepLink = nil
        switch link {
        case .coachMessages:
            showMessages = true
        case .friendRequests:
            tab = .requests
        case .friendWorkout(let friendId, _), .friendNutrition(let friendId):
            if let f = social.friends.first(where: { $0.profile?.id.lowercased() == friendId.lowercased() }) {
                selectedFriend = f
            }
        }
    }

    private func handleRequest(friendshipId: String, accept: Bool) {
        requestActionError = nil
        requestActionInFlight.insert(friendshipId)
        Task {
            defer { requestActionInFlight.remove(friendshipId) }
            do {
                try await social.respondToRequest(friendshipId: friendshipId, accept: accept, userId: userId)
                if accept { withAnimation { tab = .friends } }
            } catch {
                requestActionError = error.localizedDescription
            }
        }
    }
}

// MARK: - BrokenFriendSheet (unchanged)

struct BrokenFriendSheet: View {
    let friendship: Friendship
    let userId: String

    @Environment(\.dismiss) private var dismiss
    @State private var isRemoving = false

    var body: some View {
        VStack(spacing: Theme.Spacing.lg) {
            Image(systemName: "person.crop.circle.badge.exclamationmark")
                .font(.system(size: 40))
                .foregroundStyle(Theme.textSecondary)
                .padding(.top, Theme.Spacing.lg)

            VStack(spacing: Theme.Spacing.sm) {
                Text("Profile unavailable")
                    .font(Theme.Font.headline)
                    .foregroundStyle(Theme.textPrimary)
                Text("This friend's account data couldn't be loaded. They may have deleted their account or there was a sync error.")
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
            }

            Button {
                isRemoving = true
                Task {
                    try? await SocialService.shared.removeFriend(friendshipId: friendship.id, userId: userId)
                    isRemoving = false
                    dismiss()
                }
            } label: {
                HStack(spacing: Theme.Spacing.sm) {
                    if isRemoving { ProgressView().tint(.black).scaleEffect(0.8) }
                    Text(isRemoving ? "Removing…" : "Remove from friends")
                        .font(Theme.Font.rounded(16, weight: .bold))
                }
                .foregroundStyle(.black)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(Theme.readinessRed, in: RoundedRectangle(cornerRadius: Theme.Radius.md))
            }
            .buttonStyle(.plain)
            .disabled(isRemoving)
            .padding(.horizontal, Theme.Spacing.md)

            Button("Cancel") { dismiss() }
                .font(Theme.Font.caption)
                .foregroundStyle(Theme.textSecondary)

            Spacer()
        }
        .padding(Theme.Spacing.md)
    }
}

// MARK: - ShareReviewRouter (unchanged)

struct ShareReviewRouter: View {
    let share: SocialShare
    let userId: String

    var body: some View {
        switch share.payload {
        case .workout(let payload):
            WorkoutShareReviewSheet(share: share, payload: payload, userId: userId)
        case .template(let payload):
            TemplateShareReviewSheet(share: share, payload: payload, userId: userId)
        case .nutrition(let payload):
            NutritionShareReviewSheet(share: share, payload: payload, userId: userId)
        }
    }
}
