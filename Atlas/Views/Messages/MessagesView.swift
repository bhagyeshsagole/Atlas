import SwiftUI
import Auth

struct MessagesView: View {
    @Environment(AuthViewModel.self) private var auth
    @Environment(\.dismiss) private var dismiss
    private var service = MessagesService.shared
    private var userId: String { if case .authenticated(let user) = auth.authState { user.id.uuidString.lowercased() } else { "" } }

    var body: some View {
        let messages = service.messages.map { ($0, Timestamp.date($0.created_at) ?? .distantPast) }.sorted { $0.1 < $1.1 }
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: AtlasDesign.Space.related) {
                    if service.loadFailed {
                        LoadRetry("Couldn’t load messages.") {
                            guard !userId.isEmpty else { return }
                            await service.fetchMessages(userId: userId)
                            if !service.loadFailed { await service.markAllRead(userId: userId) }
                        }
                    }
                    if service.isLoading && messages.isEmpty { ProgressView("Loading messages") } else if messages.isEmpty && !service.loadFailed {
                        Text("Messages from your coach appear here.").font(.title3)
                    }
                    ForEach(messages.indices, id: \.self) { index in
                        let (message, date) = messages[index], isOwn = message.sender_id == userId
                        if index == 0 || !Calendar.current.isDate(messages[index - 1].1, inSameDayAs: date) {
                            Text(Words.day(date)).font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary).padding(.top, AtlasDesign.Space.related)
                        }
                        VStack(alignment: isOwn ? .trailing : .leading, spacing: 4) {
                            Text(message.content).foregroundStyle(isOwn ? AtlasDesign.Ink.onPrimary : AtlasDesign.Ink.primary).padding(.horizontal, 16).padding(.vertical, 10)
                                .background(isOwn ? AtlasDesign.Ink.primary : AtlasDesign.Paper.white(0.6), in: .rect(cornerRadius: 20))
                            Text((isOwn ? "You, " : "Coach, ") + date.formatted(date: .omitted, time: .shortened)).font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: isOwn ? .trailing : .leading).padding(isOwn ? .leading : .trailing, 48)
                    }
                }
                .padding(AtlasDesign.Space.gutter)
            }
            .defaultScrollAnchor(messages.count > 6 ? .bottom : .top)
            .foregroundStyle(AtlasDesign.Ink.primary).atlasRoom(calm: true)
            .navigationTitle("Messages").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .task { if !userId.isEmpty { await service.markAllRead(userId: userId) } }
        }
        .tint(AtlasDesign.Ink.primary)
    }
}

struct MessageBannerOverlay: View {
    let banner: MessagesService.Banner
    let onTap: () -> Void

    var body: some View {
        VStack {
            Button(action: onTap) {
                HStack(spacing: 12) {
                    Image(systemName: "message").font(.headline).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(banner.senderName).font(.subheadline.weight(.semibold))
                        Text(banner.content).font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary).lineLimit(1)
                    }
                    Spacer()
                }
                .foregroundStyle(AtlasDesign.Ink.primary).padding(.horizontal, 16).padding(.vertical, 12)
                .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 24))
            }
            .buttonStyle(.plain).padding(.horizontal, AtlasDesign.Space.inset).padding(.top, 8)
            Spacer()
        }
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}
