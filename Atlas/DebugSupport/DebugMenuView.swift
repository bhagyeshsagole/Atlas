#if DEBUG
import Auth
import StoreKit
import SwiftUI

struct DebugMenuView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AuthViewModel.self) private var auth
    @Environment(\.requestReview) private var requestReview
    @State private var proxyLogs: [DebugClaudeProxyLog] = []
    @State private var actionStatus = ""
    @State private var clearingDefaults = false
    @State private var debugMilestone: Milestone?

    private var userId: UUID? {
        guard case .authenticated(let user) = auth.authState else { return nil }
        return user.id
    }

    private var authLabel: String {
        switch auth.authState {
        case .loading: "Loading"
        case .unauthenticated: "Unauthenticated"
        case .authenticated: "Authenticated"
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Session") {
                    LabeledContent("Auth", value: authLabel)
                    LabeledContent("atlasId", value: userId?.atlasId ?? "None")
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }

                Section("Data refresh") {
                    asyncButton("Force widget snapshot", systemImage: "widget.small") { id in
                        await DebugActions.refreshWidget(userId: id)
                        actionStatus = "Widget snapshot refreshed"
                    }
                    asyncButton("Reindex Spotlight", systemImage: "magnifyingglass") { id in
                        await DebugActions.reindexSpotlight(userId: id)
                        actionStatus = "Spotlight reindex finished"
                    }
                }

                Section("App Store review") {
                    LabeledContent("Eligibility", value: ReviewPromptManager.shared.debugSummary)
                        .font(.caption)
                    Button("Show review prompt") {
                        ReviewPromptManager.shared.debugRequest { requestReview() }
                    }
                    Button("Reset review counters", role: .destructive) {
                        ReviewPromptManager.shared.resetDebugState()
                        actionStatus = "Review counters reset"
                    }
                }

                Section("Milestones") {
                    LabeledContent(
                        "Unlocked",
                        value: "\(MilestoneTracker.shared.unlockedCount)/\(MilestoneTracker.shared.totalCount)"
                    )
                    .font(.caption)
                    Menu("Preview celebration") {
                        ForEach(Milestone.catalog) { milestone in
                            Button(milestone.title) { debugMilestone = milestone }
                        }
                    }
                    Button("Reset milestone progress", role: .destructive) {
                        MilestoneTracker.shared.resetAll()
                        actionStatus = "Milestone progress reset"
                    }
                }

                Section("Test notifications") {
                    ForEach(DebugNotificationKind.allCases) { kind in
                        Button(kind.rawValue) {
                            Task {
                                do {
                                    try await DebugActions.trigger(kind)
                                    actionStatus = "\(kind.rawValue) queued"
                                } catch {
                                    actionStatus = error.localizedDescription
                                }
                            }
                        }
                    }
                }

                Section("Claude proxy") {
                    if proxyLogs.isEmpty {
                        Text("No requests captured this launch").foregroundStyle(.secondary)
                    } else {
                        ForEach(proxyLogs) { entry in
                            NavigationLink {
                                DebugClaudeProxyDetailView(entry: entry)
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("HTTP \(entry.statusCode) · \(Int(entry.duration * 1_000)) ms")
                                    Text(entry.timestamp, style: .time)
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    Button("Clear Claude history", role: .destructive) {
                        Task {
                            await ClaudeProxyClient.shared.clearDebugHistory()
                            proxyLogs = []
                        }
                    }
                }

                Section("UserDefaults") {
                    ForEach(DebugActions.userDefaultsKeys, id: \.self) { key in
                        LabeledContent(key, value: UserDefaults.standard.object(forKey: key).map(String.init(describing:)) ?? "—")
                            .font(.caption)
                    }
                    Button("Clear Atlas preference keys", role: .destructive) {
                        clearingDefaults = true
                    }
                }

                if !actionStatus.isEmpty {
                    Section("Last action") { Text(actionStatus) }
                }
            }
            .navigationTitle("Atlas Debug")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task { proxyLogs = await ClaudeProxyClient.shared.debugHistory() }
            .refreshable { proxyLogs = await ClaudeProxyClient.shared.debugHistory() }
            .confirmationDialog("Clear Atlas preference keys?", isPresented: $clearingDefaults) {
                Button("Clear keys", role: .destructive) {
                    DebugActions.clearAtlasDefaults()
                    actionStatus = "Atlas preference keys cleared"
                }
            }
            .milestoneCelebration($debugMilestone)
        }
    }

    private func asyncButton(
        _ title: String,
        systemImage: String,
        action: @escaping @MainActor (UUID) async -> Void
    ) -> some View {
        Button {
            guard let userId else {
                actionStatus = "Sign in first"
                return
            }
            Task { await action(userId) }
        } label: {
            Label(title, systemImage: systemImage)
        }
        .disabled(userId == nil)
    }
}

private struct DebugClaudeProxyDetailView: View {
    let entry: DebugClaudeProxyLog

    var body: some View {
        List {
            Section("Transport") {
                LabeledContent("Status", value: String(entry.statusCode))
                LabeledContent("Duration", value: "\(Int(entry.duration * 1_000)) ms")
                LabeledContent("User JWT", value: entry.usedUserJWT ? "Yes" : "No")
            }
            Section("Request (sanitized)") {
                Text(entry.requestBody).font(.caption.monospaced()).textSelection(.enabled)
            }
            Section("Response") {
                Text(entry.responseBody).font(.caption.monospaced()).textSelection(.enabled)
            }
        }
        .navigationTitle("Claude request")
    }
}
#endif
