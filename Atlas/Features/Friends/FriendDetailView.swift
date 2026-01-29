import SwiftUI

struct FriendDetailView: View {
    let friend: AtlasFriend
    @EnvironmentObject private var authStore: AuthStore
    @EnvironmentObject private var friendsStore: FriendsStore
    @StateObject private var model: FriendDetailModel
    @AppStorage("weightUnit") private var weightUnit: String = "kg"
    @Environment(\.dismiss) private var dismiss
    @State private var showRemoveConfirm = false
    @State private var removalSuccessMessage: String?
    @State private var selectedSession: FriendRecentSessionDTO?
    private let sheetDetents: Set<PresentationDetent> = [.medium, .large]

    private var title: String {
        if let username = friend.username, username.isEmpty == false {
            return "@\(username)"
        }
        return "Friend \(friend.id.prefix(4))"
    }

    private var handle: String? {
        guard let username = friend.username, username.isEmpty == false else { return nil }
        return "@\(username)"
    }

    private var friendUUID: UUID? { UUID(uuidString: friend.id) }

    private var compareDisplay: CompareDisplay? {
        if let rpc = model.compare {
            return CompareDisplay(
                meSessions: rpc.viewerSessions,
                friendSessions: rpc.friendSessions,
                meVolumeKg: rpc.viewerVolumeKg,
                friendVolumeKg: rpc.friendVolumeKg,
                meSets: rpc.viewerSets,
                friendSets: rpc.friendSets,
                meReps: rpc.viewerReps,
                friendReps: rpc.friendReps,
                meStreak: rpc.viewerStreakDays,
                friendStreak: rpc.friendStreakDays,
                meLast: nil,
                friendLast: rpc.friendLastWorkoutAt
            )
        }
        return nil
    }

    private func friendStatusText(_ friend: AtlasFriend) -> String {
        let lastDate = model.compare?.friendLastWorkoutAt ?? friend.lastWorkoutAt
        let lastPart: String
        if let last = lastDate {
            lastPart = "last \(last.formatted(.dateTime.month().day()))"
        } else {
            lastPart = "no recent workouts"
        }
        if let count = friend.workouts7d, count > 0 {
            return "\(count) in 7d · \(lastPart)"
        }
        return lastPart
    }

    init(friend: AtlasFriend) {
        self.friend = friend
        let fid = UUID(uuidString: friend.id) ?? UUID()
        _model = StateObject(wrappedValue: FriendDetailModel(friendId: fid))
    }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color.white.opacity(0.12),
                    Color.white.opacity(0.04),
                    Color.black.opacity(0.28)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    recentSessionsSection

                    if let error = model.errorMessage {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(error)
                                .appFont(.footnote)
                                .foregroundStyle(.red)
                            if error.contains("You can’t view this user’s workouts") {
                                AtlasPillButton("Back to Friends") {
                                    Haptics.playLightTap()
                                    dismiss()
                                }
                                .tint(.primary)
                            }
                        }
                    } else if let success = removalSuccessMessage {
                        Text(success)
                            .appFont(.footnote, weight: .semibold)
                            .foregroundStyle(.green)
                    }

                    comparisonCards

                    removeFriendButton
                }
                .padding(.horizontal, AppStyle.screenHorizontalPadding)
                .padding(.top, AppStyle.screenTopPadding + AppStyle.headerTopPadding)
                .padding(.bottom, AppStyle.settingsBottomPadding)
            }
            .scrollIndicators(.hidden)
            .disabled(showRemoveConfirm)

            if showRemoveConfirm {
                Color.black.opacity(0.35)
                    .ignoresSafeArea()
                    .onTapGesture {
                        Haptics.playLightTap()
                        withAnimation(AppMotion.primary) { showRemoveConfirm = false }
                    }
                VStack {
                    Spacer()
                    GlassCard(cornerRadius: AppStyle.glassCardCornerRadiusLarge, shadowRadius: AppStyle.glassShadowRadiusPrimary) {
                        VStack(alignment: .center, spacing: 12) {
                            Text("Remove friend?")
                                .appFont(.body, weight: .semibold)
                                .foregroundStyle(.primary)
                            Text("This removes you from each other’s friends list.")
                                .appFont(.footnote)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                            HStack(spacing: 12) {
                                Button {
                                    Haptics.playLightTap()
                                    withAnimation(AppMotion.primary) { showRemoveConfirm = false }
                                } label: {
                                    Text("Cancel")
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(PressableGlassButtonStyle())

                                Button(role: .destructive) {
                                    Haptics.playMediumImpact()
                                    Task { await removeFriend() }
                                } label: {
                                    Text("Remove")
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(PressableGlassButtonStyle())
                            }
                        }
                        .padding()
                    }
                    .padding(.horizontal, AppStyle.screenHorizontalPadding)
                    .padding(.bottom, 24)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .refreshable {
            await refresh()
        }
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if model.isLoading {
                    ProgressView()
                        .tint(.primary)
                } else {
                    Button {
                        Task { await refresh() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
        }
        .onAppear {
            #if DEBUG
            print("[FRIEND_DETAIL] appear friendId=\(friend.id)")
            #endif
            Task {
                await loadIfNeeded(myUserId: authStore.currentUserId)
            }
        }
        .sheet(item: $selectedSession) { session in
            FriendSessionDetailView(session: session, weightUnit: WorkoutUnits(from: weightUnit))
                .presentationDetents(sheetDetents)
        }
        .navigationTitle("Friend")
        .navigationBarTitleDisplayMode(.inline)
        .atlasBackground()
        .atlasBackgroundTheme(.friends)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .appFont(.title3, weight: .semibold)
                .foregroundStyle(.primary)
            if let handle {
                Text(handle)
                    .appFont(.footnote, weight: .semibold)
                    .foregroundStyle(.secondary)
            }
            Text(friendStatusText(friend))
                .appFont(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var recentSessionsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Recent Workouts")
                .appFont(.section, weight: .bold)
                .foregroundStyle(.primary)
            GlassCard(cornerRadius: AppStyle.glassCardCornerRadiusLarge, shadowRadius: AppStyle.glassShadowRadiusPrimary) {
                VStack(alignment: .leading, spacing: 10) {
                    let sortedSessions = model.sessions.sorted(by: { $0.endedAt > $1.endedAt })
                    if model.isLoading && model.sessions.isEmpty {
                        HStack {
                            ProgressView().tint(.primary)
                            Text("Loading workouts…")
                                .appFont(.footnote, weight: .semibold)
                                .foregroundStyle(.secondary)
                        }
                    } else if sortedSessions.isEmpty {
                        Text("No workouts yet")
                            .appFont(.footnote, weight: .semibold)
                            .foregroundStyle(.secondary)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 12) {
                                ForEach(sortedSessions) { session in
                                    FriendSessionPill(session: session, preferredUnit: WorkoutUnits(from: weightUnit))
                                        .onTapGesture {
                                            Haptics.playLightTap()
                                            selectedSession = session
                                        }
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
                .padding(AppStyle.glassContentPadding)
            }
        }
    }

    private var comparisonCards: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Compare (28d)")
                .appFont(.section, weight: .bold)
                .foregroundStyle(.primary)

            if model.isLoading && compareDisplay == nil {
                HStack(spacing: 8) {
                    ProgressView().tint(.primary)
                    Text("Loading comparison…")
                        .appFont(.footnote, weight: .semibold)
                        .foregroundStyle(.secondary)
                }
            } else if let compare = compareDisplay {
                GlassCard(cornerRadius: AppStyle.glassCardCornerRadiusLarge, shadowRadius: AppStyle.glassShadowRadiusPrimary) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("You vs \(friend.username.map { "@\($0)" } ?? "Friend")")
                            .appFont(.body, weight: .semibold)
                            .foregroundStyle(.primary)
                        compareRow(title: "Sessions", me: compare.meSessions, friend: compare.friendSessions, subtitle: "Last 28 days", delta: deltaText(me: compare.meSessions, friend: compare.friendSessions))
                        compareRow(title: "Volume", me: volumeText(compare.meVolumeKg), friend: volumeText(compare.friendVolumeKg), subtitle: "Last 28 days", delta: volumeDeltaText(meKg: compare.meVolumeKg, friendKg: compare.friendVolumeKg))
                        compareRow(title: "Sets", me: compare.meSets, friend: compare.friendSets, subtitle: "Last 28 days", delta: deltaText(me: compare.meSets, friend: compare.friendSets))
                        compareRow(title: "Reps", me: compare.meReps, friend: compare.friendReps, subtitle: "Last 28 days", delta: deltaText(me: compare.meReps, friend: compare.friendReps))
                        compareRow(title: "Streak", me: compare.meStreak, friend: compare.friendStreak, subtitle: "Consecutive days", delta: deltaText(me: compare.meStreak, friend: compare.friendStreak))
                        compareRow(title: "Friend last workout", meText: "—", friendText: formatDate(compare.friendLast), subtitle: "Most recent")
                    }
                    .padding(AppStyle.glassContentPadding)
                }
            } else if let err = model.compareError ?? model.errorMessage {
                GlassCard(cornerRadius: AppStyle.glassCardCornerRadiusLarge, shadowRadius: AppStyle.glassShadowRadiusPrimary) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Compare unavailable")
                            .appFont(.body, weight: .semibold)
                            .foregroundStyle(.primary)
                        Text(err)
                            .appFont(.footnote, weight: .semibold)
                            .foregroundStyle(.secondary)
                        Text("Pull to retry.")
                            .appFont(.caption, weight: .semibold)
                            .foregroundStyle(.secondary.opacity(0.8))
                    }
                    .padding(AppStyle.glassContentPadding)
                }
            } else {
                Text("No comparison data yet. Pull to refresh or ensure you’re friends.")
                    .appFont(.footnote, weight: .semibold)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func compareRow(title: String, me: Int, friend: Int, subtitle: String, delta: String? = nil) -> some View {
        compareRow(title: title, meText: "\(me)", friendText: "\(friend)", subtitle: subtitle, delta: delta)
    }

    private func compareRow(title: String, me: String, friend: String, subtitle: String, delta: String? = nil) -> some View {
        compareRow(title: title, meText: me, friendText: friend, subtitle: subtitle, delta: delta)
    }

    private func compareRow(title: String, meText: String, friendText: String, subtitle: String, delta: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .appFont(.caption, weight: .semibold)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(subtitle)
                    .appFont(.caption, weight: .semibold)
                    .foregroundStyle(.secondary.opacity(0.7))
            }
            HStack(spacing: 12) {
                statColumn(label: "You", value: meText)
                statColumn(label: friend.username.map { "@\($0)" } ?? "Friend", value: friendText)
                if let delta {
                    deltaBadge(delta)
                }
            }
        }
    }

    private func statColumn(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .appFont(.caption, weight: .semibold)
                .foregroundStyle(.secondary)
            Text(value)
                .appFont(.body, weight: .bold)
                .foregroundStyle(.primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func deltaBadge(_ text: String) -> some View {
        Text(text)
            .appFont(.caption, weight: .semibold)
            .foregroundStyle(.primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.white.opacity(0.08))
            .clipShape(Capsule(style: .continuous))
    }

    private func volumeText(_ volumeKg: Double) -> String {
        let unit = WorkoutUnits(from: weightUnit)
        let value = unit == .lb ? volumeKg * WorkoutSessionFormatter.kgToLb : volumeKg
        let formatted: String
        if value >= 1000 {
            formatted = String(format: "%.1fk", value / 1000)
        } else {
            formatted = String(format: "%.0f", value)
        }
        return "\(formatted) \(unit.label)"
    }

    private func formatStreak(_ days: Int, longest: Int) -> String {
        let clamped = max(0, days)
        let longestClamped = max(0, longest)
        return "\(clamped)d • best \(longestClamped)d"
    }

    private func deltaText(me: Int, friend: Int) -> String? {
        let diff = me - friend
        guard diff != 0 else { return nil }
        let sign = diff > 0 ? "+" : "-"
        return "\(sign)\(abs(diff))"
    }

    private func volumeDeltaText(meKg: Double, friendKg: Double) -> String? {
        let unit = WorkoutUnits(from: weightUnit)
        let diffKg = meKg - friendKg
        let converted = unit == .lb ? diffKg * WorkoutSessionFormatter.kgToLb : diffKg
        let absolute = abs(converted)
        guard absolute >= 0.5 else { return nil }
        let sign = converted > 0 ? "+" : "-"
        let formatted: String
        if absolute >= 1000 {
            formatted = String(format: "%.1fk", absolute / 1000)
        } else {
            formatted = String(format: "%.0f", absolute)
        }
        return "\(sign)\(formatted) \(unit.label)"
    }

    private func formatDate(_ date: Date?) -> String {
        guard let date else { return "—" }
        return date.formatted(.dateTime.month().day())
    }

    private var removeFriendButton: some View {
        VStack(alignment: .leading, spacing: 10) {
            if authStore.isReadyForFriends {
                AtlasPillButton("Remove Friend") {
                    Haptics.playLightTap()
                    withAnimation(AppMotion.primary) {
                        showRemoveConfirm = true
                    }
                }
                .tint(.red)
            }
        }
    }

    private func removeFriend() async {
        let success = await friendsStore.remove(friendIdString: friend.id)
        if success {
            await MainActor.run {
                removalSuccessMessage = "Friend removed."
                withAnimation(AppMotion.primary) {
                    showRemoveConfirm = false
                }
                dismiss()
            }
        } else {
            await MainActor.run {
                removalSuccessMessage = nil
                model.errorMessage = friendsStore.lastErrorMessage ?? "Could not remove friend."
            }
        }
    }

    private func refresh() async {
        #if DEBUG
        print("[FRIEND_DETAIL] refresh friendId=\(friend.id)")
        #endif
        await loadIfNeeded(force: true, myUserId: authStore.currentUserId)
    }

    private func loadIfNeeded(force: Bool = false, myUserId: UUID?) async {
        #if DEBUG
        print("[FRIEND_DETAIL] loadIfNeeded(force=\(force)) friendId=\(friend.id) sessionsEmpty=\(model.sessions.isEmpty)")
        #endif
        guard friendUUID != nil else {
            await MainActor.run { model.errorMessage = "Invalid friend." }
            return
        }
        guard let client = authStore.supabaseClient else {
            await MainActor.run { model.errorMessage = "Not signed in." }
            return
        }
        guard let myUserId else {
            await MainActor.run { model.errorMessage = "Not signed in." }
            return
        }
        model.setService(FriendHistoryService(client: client))
        if force || model.sessions.isEmpty || model.compare == nil {
            await model.refresh(myUserId: myUserId)
        } else if model.compare == nil {
            await model.refresh(myUserId: myUserId)
        }
    }

}

// MARK: - Compare Stat Card

private struct CompareStatCard: View {
    let title: String
    let myValue: String
    let friendValue: String
    let icon: String

    var body: some View {
        GlassCard(cornerRadius: AppStyle.glassCardCornerRadiusLarge, shadowRadius: AppStyle.glassShadowRadiusPrimary) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: icon)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(title)
                        .appFont(.caption, weight: .semibold)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("You")
                            .appFont(.caption, weight: .semibold)
                            .foregroundStyle(.secondary)
                        Text(myValue)
                            .appFont(.title3, weight: .bold)
                            .foregroundStyle(.primary)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Friend")
                            .appFont(.caption, weight: .semibold)
                            .foregroundStyle(.secondary)
                        Text(friendValue)
                            .appFont(.title3, weight: .bold)
                            .foregroundStyle(.primary.opacity(0.7))
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

}

// MARK: - Friend session list + detail

private struct FriendSessionPill: View {
    let session: FriendRecentSessionDTO
    let preferredUnit: WorkoutUnits

    private var endedText: String {
        session.endedAt.formatted(.dateTime.month().day())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(session.routineTitle.isEmpty ? "Workout" : session.routineTitle)
                    .appFont(.body, weight: .semibold)
                    .foregroundStyle(.primary)
                Spacer(minLength: 6)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            Text(endedText)
                .appFont(.caption, weight: .semibold)
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                statPill(title: "Sets", value: "\(session.totalSets)")
                statPill(title: "Reps", value: "\(session.totalReps)")
                statPill(title: "Volume", value: volumeText(session.volumeKg))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Color.white.opacity(0.08))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(Color.white.opacity(0.14), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func statPill(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .appFont(.caption, weight: .semibold)
                .foregroundStyle(.secondary)
            Text(value)
                .appFont(.caption, weight: .semibold)
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func volumeText(_ volumeKg: Double) -> String {
        let value = preferredUnit == .lb ? volumeKg * WorkoutSessionFormatter.kgToLb : volumeKg
        if value >= 1000 {
            return String(format: "%.1fk %@", value / 1000, preferredUnit.label)
        }
        return String(format: "%.0f %@", value, preferredUnit.label)
    }
}

private struct FriendSessionDetailView: View {
    let session: FriendRecentSessionDTO
    let weightUnit: WorkoutUnits

    private var endedText: String {
        session.endedAt.formatted(.dateTime.month().day().hour().minute())
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(session.routineTitle.isEmpty ? "Session" : session.routineTitle)
                        .appFont(.title3, weight: .bold)
                    Text(endedText)
                        .appFont(.footnote, weight: .semibold)
                        .foregroundStyle(.secondary)
                }

                GlassCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Summary")
                            .appFont(.footnote, weight: .semibold)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 12) {
                            summaryItem(title: "Sets", value: "\(session.totalSets)")
                            summaryItem(title: "Reps", value: "\(session.totalReps)")
                            summaryItem(title: "Volume", value: volumeText(session.volumeKg))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(AppStyle.glassContentPadding)
                }

                if let detail = session.detailText, detail.isEmpty == false {
                    GlassCard {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Detail")
                                .appFont(.footnote, weight: .semibold)
                                .foregroundStyle(.secondary)
                            Text(detail)
                                .appFont(.body)
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(AppStyle.glassContentPadding)
                    }
                } else {
                    GlassCard {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Summary text")
                                .appFont(.footnote, weight: .semibold)
                                .foregroundStyle(.secondary)
                            Text(defaultDetailText())
                                .appFont(.body)
                                .foregroundStyle(.primary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(AppStyle.glassContentPadding)
                    }
                }
            }
            .padding(AppStyle.contentPaddingLarge)
        }
        .atlasBackground()
        .atlasBackgroundTheme(.friends)
    }

    private func summaryItem(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .appFont(.caption, weight: .semibold)
                .foregroundStyle(.secondary)
            Text(value)
                .appFont(.body, weight: .semibold)
                .foregroundStyle(.primary)
        }
    }

    private func volumeText(_ volumeKg: Double) -> String {
        let value = weightUnit == .lb ? volumeKg * WorkoutSessionFormatter.kgToLb : volumeKg
        if value >= 1000 {
            return String(format: "%.1fk %@", value / 1000, weightUnit.label)
        }
        return String(format: "%.0f %@", value, weightUnit.label)
    }

    private func defaultDetailText() -> String {
        let volume = volumeText(session.volumeKg)
        return "Sets \(session.totalSets) · Reps \(session.totalReps) · Volume \(volume)"
    }
}

private struct CompareDisplay {
    let meSessions: Int
    let friendSessions: Int
    let meVolumeKg: Double
    let friendVolumeKg: Double
    let meSets: Int
    let friendSets: Int
    let meReps: Int
    let friendReps: Int
    let meStreak: Int
    let friendStreak: Int
    let meLast: Date?
    let friendLast: Date?
}

#if DEBUG
#Preview {
    let authStore = AuthStore()
    let friendsStore = FriendsStore(authStore: authStore)
    NavigationStack {
        FriendDetailView(
            friend: AtlasFriend(
                id: UUID().uuidString,
                username: "friend",
                lastWorkoutAt: nil,
                workouts7d: 0
            )
        )
        .environmentObject(authStore)
        .environmentObject(friendsStore)
    }
}
#endif
