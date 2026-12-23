import SwiftUI
import Auth

struct MessagesView: View {

    @Environment(AuthViewModel.self) private var auth
    private var msgService = MessagesService.shared

    private var orderedMessages: [CoachMessage] {
        msgService.messages.sorted { lhs, rhs in
            parseISODate(lhs.created_at) < parseISODate(rhs.created_at)
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()

                if msgService.isLoading && msgService.messages.isEmpty {
                    ProgressView()
                        .tint(Theme.accent)
                } else if msgService.messages.isEmpty {
                    emptyState
                } else {
                    messageList
                }
            }
            .navigationTitle("Messages")
            .navigationBarTitleDisplayMode(.large)
            .task {
                guard case .authenticated(let user) = auth.authState else { return }
                await msgService.markAllRead(userId: user.id.uuidString.lowercased())
            }
        }
    }

    // MARK: - Message List

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    inboxSummaryCard

                    ForEach(Array(orderedMessages.enumerated()), id: \.element.id) { index, msg in
                        if shouldShowDayDivider(at: index, in: orderedMessages) {
                            DayDivider(label: dayLabel(for: msg.created_at))
                                .id("day-\(msg.id)")
                        }

                        MessageRow(
                            msg: msg,
                            currentUserId: currentUserId,
                            senderInitial: "C"
                        )
                        .id(msg.id)
                    }

                    Spacer().frame(height: Theme.Spacing.xl)
                }
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.top, Theme.Spacing.sm)
                .padding(.bottom, Theme.Spacing.md)
            }
            .onAppear {
                if let last = orderedMessages.last {
                    proxy.scrollTo(last.id, anchor: .bottom)
                }
            }
            .onChange(of: orderedMessages.count) { _, _ in
                if let last = orderedMessages.last {
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }
        }
    }

    private var inboxSummaryCard: some View {
        HStack(spacing: Theme.Spacing.sm) {
            ZStack {
                Circle()
                    .fill(Theme.accent.opacity(0.18))
                    .frame(width: 38, height: 38)
                Image(systemName: "message.badge.waveform.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.accent)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Coach Inbox")
                    .font(Theme.Font.headline)
                    .foregroundStyle(Theme.textPrimary)
                Text("Private messages from your coach")
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.textSecondary)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text("\(orderedMessages.count)")
                    .font(Theme.Font.rounded(20, weight: .bold))
                    .foregroundStyle(Theme.textPrimary)
                Text("total")
                    .font(Theme.Font.micro)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(Theme.Spacing.md)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                .fill(Theme.cardBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                        .stroke(Theme.textSecondary.opacity(0.2), lineWidth: 1)
                )
        )
    }

    // MARK: - Empty state

    private var emptyState: some View {
        VStack(spacing: Theme.Spacing.md) {
            Image(systemName: "message.badge")
                .font(.system(size: 44))
                .foregroundStyle(Theme.textSecondary)
            Text("No messages yet")
                .font(Theme.Font.headline)
                .foregroundStyle(Theme.textPrimary)
            Text("Coach updates and check-ins will appear here.")
                .font(Theme.Font.callout)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(Theme.Spacing.xl)
    }

    private var currentUserId: String {
        guard case .authenticated(let user) = auth.authState else { return "" }
        return user.id.uuidString.lowercased()
    }

    // MARK: - Helpers

    private func shouldShowDayDivider(at index: Int, in messages: [CoachMessage]) -> Bool {
        guard index > 0 else { return true }
        return !isSameDay(messages[index - 1].created_at, messages[index].created_at)
    }

    private func dayLabel(for raw: String) -> String {
        let date = parseISODate(raw)
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }

        let formatter = DateFormatter.cached("EEE, MMM d")
        return formatter.string(from: date)
    }

    private func parseISODate(_ raw: String) -> Date {
        if let d = ISO8601DateFormatter.atlasPrimary.date(from: raw) { return d }
        if let d = ISO8601DateFormatter.atlasFallback.date(from: raw) { return d }
        return Date.distantPast
    }

    private func isSameDay(_ lhs: String, _ rhs: String) -> Bool {
        let calendar = Calendar.current
        return calendar.isDate(parseISODate(lhs), inSameDayAs: parseISODate(rhs))
    }
}

// MARK: - Message Row

private struct MessageRow: View {

    let msg: CoachMessage
    let currentUserId: String
    let senderInitial: String

    private var isMe: Bool { msg.sender_id == currentUserId }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.timeStyle = .short
        f.dateStyle = .none
        return f
    }()

    var body: some View {
        HStack(alignment: .bottom, spacing: Theme.Spacing.xs) {
            if isMe {
                Spacer(minLength: 46)
            } else {
                Circle()
                    .fill(Theme.accent.opacity(0.2))
                    .frame(width: 26, height: 26)
                    .overlay(
                        Text(senderInitial)
                            .font(Theme.Font.micro)
                            .fontWeight(.semibold)
                            .foregroundStyle(Theme.accent)
                    )
            }

            VStack(alignment: isMe ? .trailing : .leading, spacing: 4) {
                Text(msg.content)
                    .font(Theme.Font.callout)
                    .foregroundStyle(isMe ? Color.black : Theme.textPrimary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(isMe ? Theme.accent : Theme.cardBackground)
                            .overlay(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .stroke(isMe ? Color.clear : Theme.textSecondary.opacity(0.2), lineWidth: 1)
                            )
                    )

                HStack(spacing: 4) {
                    if !isMe {
                        Text("Coach")
                            .font(Theme.Font.micro)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    Text(formattedTime)
                        .font(Theme.Font.micro)
                        .foregroundStyle(Theme.textSecondary)
                }
                .padding(.horizontal, 4)
            }

            if !isMe {
                Spacer(minLength: 46)
            }
        }
        .padding(.vertical, 2)
    }

    private var formattedTime: String {
        guard let date = ISO8601DateFormatter.atlasPrimary.date(from: msg.created_at)
            ?? ISO8601DateFormatter.atlasFallback.date(from: msg.created_at) else { return "" }
        return Self.timeFormatter.string(from: date)
    }
}

private struct DayDivider: View {
    let label: String

    var body: some View {
        HStack {
            Rectangle()
                .fill(Theme.textSecondary.opacity(0.2))
                .frame(height: 1)
            Text(label)
                .font(Theme.Font.micro)
                .foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, Theme.Spacing.xs)
            Rectangle()
                .fill(Theme.textSecondary.opacity(0.2))
                .frame(height: 1)
        }
        .padding(.vertical, Theme.Spacing.xs)
    }
}

@MainActor
private extension ISO8601DateFormatter {
    static let atlasPrimary: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    static let atlasFallback: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()
}

// MARK: - In-App Banner

struct MessageBannerOverlay: View {

    let banner: MessagesService.Banner
    let onTap: () -> Void

    var body: some View {
        VStack {
            Button(action: onTap) {
                HStack(spacing: 12) {
                    Image(systemName: "message.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(banner.senderName)
                            .font(Theme.Font.caption)
                            .fontWeight(.semibold)
                            .foregroundStyle(Theme.textPrimary)
                        Text(banner.content)
                            .font(Theme.Font.micro)
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer()
                }
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.vertical, Theme.Spacing.sm)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                                .stroke(Theme.accent.opacity(0.3), lineWidth: 1)
                        )
                        .shadow(color: .black.opacity(0.3), radius: 12, y: 4)
                )
            }
            .buttonStyle(.plain)
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.top, 8)
            Spacer()
        }
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}
