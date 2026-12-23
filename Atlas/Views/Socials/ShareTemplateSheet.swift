import SwiftUI
import Auth
import Supabase

struct ShareTemplateSheet: View {

    let templateId: String
    let templateName: String

    init(templateId: String, templateName: String) {
        self.templateId = templateId
        self.templateName = templateName
    }

    @Environment(AuthViewModel.self) private var auth
    @Environment(\.dismiss) private var dismiss

    private var social = SocialService.shared

    @State private var selectedFriendId: String? = nil
    @State private var message = ""
    @State private var isSending = false
    @State private var sent = false
    @State private var error: String? = nil
    @State private var payload: TemplateSharePayload? = nil
    @State private var isLoading = true

    private var userId: String {
        guard case .authenticated(let user) = auth.authState else { return "" }
        return user.id.uuidString.lowercased()
    }

    var body: some View {
        NavigationStack {
            ZStack { Theme.background.ignoresSafeArea()
                if isLoading { ProgressView().tint(Theme.accent) }
                else { content }
            }
            .navigationTitle("Share Template")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.foregroundStyle(Theme.accent)
                }
            }
            .task { await loadTemplate() }
        }
    }

    private var content: some View {
        ScrollView {
            VStack(spacing: Theme.Spacing.lg) {
                // Preview
                if let p = payload {
                    VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                        HStack {
                            Image(systemName: "list.clipboard.fill").foregroundStyle(Theme.accent)
                            Text(p.name).font(Theme.Font.headline).foregroundStyle(Theme.textPrimary)
                        }
                        ForEach(p.exercises.prefix(5)) { ex in
                            Text("· \(ex.exercise_name) × \(ex.default_sets) sets")
                                .font(Theme.Font.micro).foregroundStyle(Theme.textSecondary)
                        }
                        if p.exercises.count > 5 {
                            Text("+\(p.exercises.count-5) more").font(Theme.Font.micro)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                    .padding(Theme.Spacing.md)
                    .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.Radius.md))
                }

                friendPicker
                notePicker

                if let err = error {
                    Text(err).font(Theme.Font.micro).foregroundStyle(Theme.readinessRed)
                }

                Button { Task { await send() } } label: {
                    Group {
                        if isSending { ProgressView().tint(.black) }
                        else if sent { Label("Sent!", systemImage: "checkmark").font(Theme.Font.rounded(16, weight: .bold)) }
                        else { Text("Share Template").font(Theme.Font.rounded(16, weight: .bold)) }
                    }
                }
                .foregroundStyle(.black).frame(maxWidth: .infinity).frame(height: 50)
                .background(canSend ? Theme.accent : Theme.textSecondary.opacity(0.3),
                            in: RoundedRectangle(cornerRadius: Theme.Radius.md))
                .disabled(!canSend || isSending || sent)
            }
            .padding(Theme.Spacing.md)
        }
    }

    private var friendPicker: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Text("Send To").font(Theme.Font.caption).fontWeight(.semibold)
                .foregroundStyle(Theme.textSecondary)
            ForEach(social.friends) { f in
                if let p = f.profile {
                    Button { selectedFriendId = p.id } label: {
                        HStack(spacing: Theme.Spacing.sm) {
                            Circle().fill(Theme.accent.opacity(0.2)).frame(width: 34, height: 34)
                                .overlay(Text(p.initial).font(Theme.Font.rounded(13, weight: .bold)).foregroundStyle(Theme.accent))
                            Text(p.displayTitle).font(Theme.Font.callout).foregroundStyle(Theme.textPrimary)
                            Spacer()
                            Image(systemName: selectedFriendId == p.id ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selectedFriendId == p.id ? Theme.accent : Theme.textSecondary)
                        }
                        .padding(Theme.Spacing.sm)
                        .background(selectedFriendId == p.id ? Theme.accent.opacity(0.08) : Theme.cardBackground,
                                    in: RoundedRectangle(cornerRadius: Theme.Radius.sm))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var notePicker: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Text("Note (optional)").font(Theme.Font.caption).fontWeight(.semibold)
                .foregroundStyle(Theme.textSecondary)
            TextField("e.g. Try this for your push days!", text: $message, axis: .vertical)
                .font(Theme.Font.callout).foregroundStyle(Theme.textPrimary)
                .padding(Theme.Spacing.sm)
                .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.Radius.md))
                .lineLimit(3, reservesSpace: true)
        }
    }

    private var canSend: Bool { selectedFriendId != nil && payload != nil }

    private func loadTemplate() async {
        let db = SupabaseService.shared.client
        struct TExRow: Codable {
            let display_order: Int; let default_sets: Int
            let exercise: ExRow
            struct ExRow: Codable { let name: String; let muscle_group: String?; let category: String? }
        }
        let rows: [TExRow] = (try? await db
            .from("template_exercises")
            .select("display_order, default_sets, exercise:exercises(name, muscle_group, category)")
            .eq("template_id", value: templateId)
            .order("display_order")
            .execute().value) ?? []

        payload = TemplateSharePayload(
            name: templateName,
            workout_type: "lift",
            exercises: rows.map {
                TemplateSharePayload.ShareTemplateExercise(
                    exercise_name: $0.exercise.name,
                    muscle_group: $0.exercise.muscle_group,
                    category: $0.exercise.category,
                    default_sets: $0.default_sets
                )
            }
        )
        isLoading = false
    }

    private func send() async {
        guard let p = payload, let toId = selectedFriendId else { return }
        isSending = true
        do {
            try await social.sendShare(toUserId: toId, fromUserId: userId,
                payload: .template(p), shareType: .template,
                message: message.isEmpty ? nil : message)
            sent = true
            try? await Task.sleep(for: .seconds(1.5))
            dismiss()
        } catch { self.error = "Failed to share." }
        isSending = false
    }
}
