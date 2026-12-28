import SwiftUI
import Auth

/// Sends one of the person's workouts to friends.
struct ShareWorkoutSheet: View {
    var workoutId: String?
    var preselectedFriend: FriendProfile?
    @Environment(AuthViewModel.self) private var auth
    @State private var payload: WorkoutSharePayload?
    @State private var isLoading = true
    @State private var issue: String?
    @State private var isMissing = false

    private var userId: String { if case .authenticated(let user) = auth.authState { user.id.uuidString.lowercased() } else { "" } }

    var body: some View {
        ShareSheet(title: "Share workout", example: "Such as: that last set!", userId: userId, payload: payload.map { .workout($0) }, type: .workout, first: preselectedFriend?.id) {
            Section("Workout") {
                if isLoading { ProgressView("Loading the workout") }
                if let issue { LoadRetry(issue) { await load() } } else if isMissing { Text("This workout is no longer available.") }
                if let payload {
                    LabeledContent(payload.title ?? "Workout", value: payload.duration_seconds.map { Words.minutes($0 / 60) } ?? "")
                    ForEach(payload.exercises.prefix(4)) { LabeledContent($0.name, value: TrendWords.count($0.sets.count, "set", "sets")) }
                    if payload.exercises.count > 4 { Text("And \(payload.exercises.count - 4) more").foregroundStyle(AtlasDesign.Ink.secondary) }
                }
            }
        }
        .task { await load() }
    }

    private func load() async {
        isLoading = payload == nil
        defer { isLoading = false }
        guard let account = UUID(uuidString: userId), let workoutId, let id = UUID(uuidString: workoutId) else {
            isMissing = true
            return
        }
        do {
            payload = try await SharedItems(account: account, client: SupabaseService.shared.client).workout(id)
            issue = nil
            isMissing = payload == nil
        } catch { issue = "Couldn’t load the workout and its sets." }
    }
}

/// What to send, to whom, and a note.
struct ShareSheet<Preview: View>: View {
    let title: String
    let example: String
    let userId: String
    let payload: SharePayload?
    let type: SocialShare.ShareType
    var allowsMany = true
    var first: String?
    @ViewBuilder let preview: Preview
    @Environment(\.dismiss) private var dismiss
    @State private var friends = Set<String>()
    @State private var message = ""
    @State private var isSending = false
    @State private var isSent = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            AtlasForm {
                preview
                FriendPicker(chosen: $friends, allowsMany: allowsMany)
                Section("Note, if you like") { TextField(example, text: $message, axis: .vertical).lineLimit(2...6) }
                Section {
                    if let problem { Label(problem, systemImage: "exclamationmark.triangle").font(.subheadline) }
                    Button(isSent ? "Sent" : friends.count > 1 ? "Send to \(friends.count) friends" : "Send") { send() }
                        .buttonStyle(AtlasActionStyle(emphasis: .primary, showsProgress: isSending)).disabled(friends.isEmpty || payload == nil || isSending || isSent)
                }
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
            }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .tint(AtlasDesign.Ink.primary)
        .onAppear { if let first { friends.insert(first) } }
    }

    private func send() {
        guard let payload, !friends.isEmpty, !isSending else { return }
        isSending = true
        problem = nil
        Task {
            defer { isSending = false }
            do {
                for friend in friends {
                    try await SocialService.shared.sendShare(toUserId: friend, fromUserId: userId, payload: payload, shareType: type, message: message.trimmed.isEmpty ? nil : message.trimmed)
                    friends.remove(friend)
                }
                isSent = true
                HapticPlayer.shared.play(.success)
                try? await Task.sleep(for: .seconds(0.8))
                dismiss()
            } catch { problem = "Couldn’t send it. Try again." }
        }
    }
}
