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
    @State private var failedRemoval: Friendship?
    @State private var removingFriend = false
    @State private var friendToRemove: Friendship? = nil
    @State private var selectedShare: SocialShare? = nil
    @State private var tab: SocialTab = .friends
    @State private var requestActionInFlight: Set<String> = []
    @State private var requestActionError: String? = nil
    @State private var lastActivity: [String: SocialService.LastActivity] = [:]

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
        AtlasPage(spacing: AtlasDesign.Space.group) {
            Picker("Show", selection: $tab) {
                ForEach(SocialTab.allCases) { choice in
                    let waiting = badge(for: choice)
                    Text(waiting > 0 ? "\(choice.label), \(waiting)" : choice.label).tag(choice)
                }
            }
            .pickerStyle(.segmented)
            if let failedRemoval { LoadRetry("Couldn’t remove this friend.") { await remove(failedRemoval) } }
            if !social.failed.isEmpty {
                let parts = [
                    social.failed.contains(.username) ? "your username" : nil,
                    social.failed.contains(.friends) ? "friends and requests" : nil,
                    social.failed.contains(.shares) ? "your inbox" : nil
                ].compactMap { $0 }
                LoadRetry("Couldn’t load \(parts.formatted(.list(type: .and))).") { await reload() }
            }
            if let requestActionError { Label(requestActionError, systemImage: "exclamationmark.triangle").font(.subheadline) }
            switch tab {
            case .friends: friendsList
            case .requests: requestsList
            case .shares: sharesList
            }
        }
        .navigationTitle("Friends").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { showMessages = true } label: { Label(msgService.unreadCount > 0 ? "Messages, \(msgService.unreadCount) unread" : "Messages", systemImage: msgService.unreadCount > 0 ? "message.badge" : "message") }
            }
            ToolbarItem(placement: .primaryAction) { Button("Find a friend", systemImage: "person.badge.plus") { showSearch = true } }
        }
        .refreshable { await reload() }
        .sheet(isPresented: $showUsernameSetup) {
            UsernameSetupSheet()
                .presentationBackground { AtlasRoom(isCalm: true) }
                .onDisappear { Task { await social.fetchUsername(userId: userId) } }
        }
        .sheet(isPresented: $showSearch) {
            FriendSearchView().presentationBackground { AtlasRoom(isCalm: true) }
        }
        .sheet(isPresented: $showMessages) {
            MessagesView().presentationBackground { AtlasRoom() }
        }
        .sheet(item: $selectedFriend) { friendship in
            if let profile = friendship.profile,
               profile.username != nil || profile.display_name != nil {
                FriendProfileView(friend: profile, friendshipId: friendship.id)
                    .presentationBackground { AtlasRoom() }
            } else {
                BrokenFriendSheet(friendship: friendship, userId: userId)
                    .presentationBackground { AtlasRoom(isCalm: true) }
                    .presentationDetents([.medium])
            }
        }
        .confirmationDialog("Remove this friend?",
                            isPresented: Binding(
                                get: { friendToRemove != nil },
                                set: { if !$0 { friendToRemove = nil } }
                            ),
                            titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                guard let f = friendToRemove else { return }
                Task { await remove(f) }
                friendToRemove = nil
            }
            Button("Cancel", role: .cancel) { friendToRemove = nil }
        } message: {
            Text("You stop sharing with each other. You can add this person again later.")
        }
        .sheet(item: $selectedShare) { share in
            ShareReviewRouter(share: share, userId: userId)
                .presentationBackground { AtlasRoom(isCalm: true) }
        }
        .task {
            await reload()
        }
        .onChange(of: social.pendingDeepLink) { _, link in
            guard let link else { return }
            consumeDeepLink(link)
        }
        .onAppear {
            if let link = social.pendingDeepLink { consumeDeepLink(link) }
        }
    }

    private func badge(for t: SocialTab) -> Int {
        switch t {
        case .requests: return social.incomingRequests.count
        case .shares:   return social.pendingShares.count
        default:        return 0
        }
    }

    // MARK: - Friends, the most recently active first

    @ViewBuilder private var friendsList: some View {
        if social.isLoading && social.friends.isEmpty {
            ProgressView("Loading friends")
        } else if social.friends.isEmpty && !social.failed.contains(.friends) {
            EmptyPicture(picture: .weeks(Array(repeating: 0, count: 7), palette: Look.shared.palette), sentence: "Add a friend by username to train together and compare weeks.", action: "Find a friend") { showSearch = true }
        } else {
            VStack(spacing: 0) {
                ForEach(sortedFriends) { friendship in
                    Button { selectedFriend = friendship } label: { row(friendship) }
                        .contextMenu { Button("Remove friend", systemImage: "person.badge.minus", role: .destructive) { friendToRemove = friendship } }
                }
            }
            .buttonStyle(PressStyle())
        }
        if let stores = AthleteSession.shared.stores, stores.account.atlasId == userId {
            NavigationLink { CommunityPage(stores: stores) } label: { AtlasRow("Friend activity", detail: "Invites, challenges, stories and nudges", opens: true) }.buttonStyle(PressStyle())
        }
        if let name = social.myUsername { Text("Friends find you as @\(name.trimmingCharacters(in: CharacterSet(charactersIn: "@ ")))").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary) }
    }

    private func row(_ friendship: Friendship) -> some View {
        let person = friendship.profile, isUnknown = person.map { $0.username == nil && $0.display_name == nil && $0.email == nil } ?? true, last = person.flatMap { lastActivity[$0.id] }
        let did = [last?.workout.map { "Trained \(ago($0))" }, last?.meal.map { "ate \(ago($0))" }].compactMap(\.self)
        return AtlasRow(isUnknown ? "Unknown person" : person?.displayTitle ?? "Unknown person", detail: isUnknown ? nil : did.isEmpty ? "Nothing shared lately" : did.joined(separator: ", ").capitalizedFirst,
                        value: person?.streak.flatMap { $0 > 0 ? TrendWords.count($0, "week", "weeks") : nil }, opens: true) { PersonBadge(initial: isUnknown ? "?" : person?.initial ?? "?") }
    }

    // MARK: - Requests

    @ViewBuilder private var requestsList: some View {
        if social.incomingRequests.isEmpty && social.outgoingRequests.isEmpty {
            if !social.failed.contains(.friends) && !social.isLoading { EmptyPicture(picture: .weeks(Array(repeating: 0, count: 7), palette: Look.shared.palette), sentence: "No friend requests right now.") }
        } else {
            if !social.incomingRequests.isEmpty {
                AtlasSection("Want to be friends") {
                    VStack(spacing: AtlasDesign.Space.related) {
                        ForEach(social.incomingRequests) { request in
                            HStack {
                                PersonBadge(initial: request.profile?.initial ?? "?")
                                Text(request.profile?.displayTitle ?? "Unknown person").frame(maxWidth: .infinity, alignment: .leading)
                                if requestActionInFlight.contains(request.id) { ProgressView() } else {
                                    Button("Accept") { handleRequest(friendshipId: request.id, accept: true) }.buttonStyle(ChipStyle(isOn: true))
                                    Button("Decline") { handleRequest(friendshipId: request.id, accept: false) }.buttonStyle(ChipStyle())
                                }
                            }
                        }
                    }
                }
            }
            if !social.outgoingRequests.isEmpty {
                AtlasSection("Sent") {
                    VStack(spacing: 0) { ForEach(social.outgoingRequests) { request in AtlasRow(request.profile?.displayTitle ?? "Unknown person", value: "Waiting") { PersonBadge(initial: request.profile?.initial ?? "?") } } }
                }
            }
        }
    }

    // MARK: - Inbox

    @ViewBuilder private var sharesList: some View {
        if social.pendingShares.isEmpty {
            if !social.failed.contains(.shares) && !social.isLoading { EmptyPicture(picture: .weeks(Array(repeating: 0, count: 7), palette: Look.shared.palette), sentence: "Workouts, templates and meals that friends send you appear here.") }
        } else {
            VStack(spacing: 0) {
                ForEach(social.pendingShares) { share in
                    Button { selectedShare = share } label: {
                        AtlasRow(shareTitle(share), detail: "\(share.share_type.rawValue.athleteTitle) from \(share.sender?.displayTitle ?? "a friend")" + (share.message.map { ": \($0)" } ?? ""), value: "Review", opens: true) {
                            Image(systemName: shareIcon(share.share_type)).font(.title3).frame(width: 32).accessibilityHidden(true)
                        }
                    }
                }
            }
            .buttonStyle(PressStyle())
        }
    }

    // MARK: - Helpers

    private func shareIcon(_ type: SocialShare.ShareType) -> String {
        switch type {
        case .workout: "dumbbell"
        case .template: "list.clipboard"
        case .nutrition: "fork.knife"
        }
    }

    private func shareTitle(_ share: SocialShare) -> String {
        switch share.payload {
        case .workout(let w):   return w.title ?? "Workout"
        case .template(let t):  return t.name
        case .nutrition(let n): return n.description
        }
    }

    private func ago(_ date: Date) -> String { Date.now.timeIntervalSince(date) < 60 ? "just now" : date.formatted(.relative(presentation: .named)) }

    // MARK: - Data

    private func reload() async {
        guard !userId.isEmpty else { return }
        await social.load(userId: userId)
        if !social.failed.contains(.username), social.myUsername == nil { showUsernameSetup = true }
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

    private func remove(_ friendship: Friendship) async {
        guard !removingFriend else { return }
        removingFriend = true
        defer { removingFriend = false }
        do {
            try await social.removeFriend(friendshipId: friendship.id, userId: userId)
            failedRemoval = nil
        } catch { failedRemoval = friendship }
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

/// A friend whose account no longer loads.
struct BrokenFriendSheet: View {
    let friendship: Friendship
    let userId: String
    @Environment(\.dismiss) private var dismiss
    @State private var isRemoving = false
    @State private var removalFailed = false

    var body: some View {
        AtlasSheet("Profile unavailable", done: "Close") {
            Text("This account couldn’t be loaded. It may have been deleted.")
            if removalFailed { Label("Couldn’t remove this friend. Try again.", systemImage: "exclamationmark.triangle").font(.subheadline) }
            Button("Remove from friends", role: .destructive) {
                isRemoving = true
                Task {
                    defer { isRemoving = false }
                    do {
                        try await SocialService.shared.removeFriend(friendshipId: friendship.id, userId: userId)
                        dismiss()
                    } catch { removalFailed = true }
                }
            }
            .buttonStyle(AtlasActionStyle(emphasis: .primary, showsProgress: isRemoving)).disabled(isRemoving)
        }
    }
}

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
