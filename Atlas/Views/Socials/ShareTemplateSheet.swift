import SwiftUI
import Auth

/// Sends one of the person's templates to a friend.
struct ShareTemplateSheet: View {
    let templateId: String
    let templateName: String
    @Environment(AuthViewModel.self) private var auth
    @State private var payload: TemplateSharePayload?
    @State private var isLoading = true
    @State private var issue: String?
    @State private var isMissing = false

    private var userId: String { if case .authenticated(let user) = auth.authState { user.id.uuidString.lowercased() } else { "" } }

    var body: some View {
        ShareSheet(title: "Share template", example: "Such as: try this for push days", userId: userId, payload: payload.map { .template($0) }, type: .template, allowsMany: false) {
            Section(payload?.name ?? templateName) {
                if isLoading { ProgressView("Loading the template") }
                if let issue { LoadRetry(issue) { await load() } } else if isMissing { Text("This template is no longer available.") }
                if let payload {
                    ForEach(payload.exercises.prefix(5)) { LabeledContent($0.exercise_name, value: TrendWords.count($0.default_sets, "set", "sets")) }
                    if payload.exercises.count > 5 { Text("And \(payload.exercises.count - 5) more").foregroundStyle(AtlasDesign.Ink.secondary) }
                }
            }
        }
        .task { await load() }
    }

    private func load() async {
        isLoading = payload == nil
        defer { isLoading = false }
        guard let id = UUID(uuidString: templateId) else { isMissing = true; return }
        do {
            let detail = try await ExerciseService.shared.template(id)
            payload = detail.map { TemplateSharePayload($0) }
            issue = nil
            isMissing = detail == nil
        } catch { issue = "Couldn’t load the template and its exercises." }
    }
}
