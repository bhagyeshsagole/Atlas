import StoreKit
import SwiftUI

struct FeedbackFormView: View {
    let userId: UUID

    @Environment(\.dismiss) private var dismiss
    @Environment(\.requestReview) private var requestReview

    @State private var rating = 3
    @State private var category: FeedbackCategory = .general
    @State private var message = ""
    @State private var isSubmitting = false
    @State private var successDraft: FeedbackDraft?
    @State private var errorMessage: String?

    private var draft: FeedbackDraft {
        FeedbackDraft(category: category, rating: rating, message: message)
    }

    var body: some View {
        AtlasForm {
            Section("How is Atlas working for you?") {
                VStack(alignment: .leading, spacing: AtlasDesign.Space.tight) {
                    HStack(spacing: AtlasDesign.Space.tight) {
                        ForEach(1...5, id: \.self) { value in
                            Button {
                                rating = value
                                HapticPlayer.shared.play(.tick)
                            } label: { DotView(picture: .bar(value <= rating ? 1 : 0, .goalStep, dots: 5, rows: 5, palette: Look.shared.palette)).frame(maxWidth: .infinity).frame(height: 44).contentShape(Rectangle()) }
                                .buttonStyle(PressStyle()).accessibilityElement(children: .ignore).accessibilityLabel("\(value) of 5").accessibilityAddTraits(rating == value ? [.isButton, .isSelected] : .isButton)
                        }
                    }
                    Text(["Badly", "Not well", "It’s okay", "Well", "Very well"][rating - 1]).font(.subheadline)
                }
            }
            Section {
                Picker("About", selection: $category) { ForEach(FeedbackCategory.allCases) { Text($0.title).tag($0) } }
                TextField("What happened, or what would make Atlas better?", text: $message, axis: .vertical).lineLimit(5...12)
            } footer: { if draft.trimmedMessage.count > 3_600 { Text("\(draft.trimmedMessage.count) of 4,000 letters") } }
            Section {} footer: { Text("Atlas sends your account ID, rating, message, app version, iOS version and device type. Screenshots, health data and your profile are not attached.") }
        }
        .navigationTitle("Send feedback").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if isSubmitting { ProgressView() } else { Button("Send") { Task { await submit() } }.disabled(!draft.isValid) }
            }
        }
        .alert("Thanks for helping Atlas", isPresented: Binding(get: { successDraft != nil }, set: { if !$0 { successDraft = nil } })) {
            Button("Done") { finishSubmission() }
        } message: {
            if successDraft?.suggestsReview == true {
                Text("Your feedback was sent. If Atlas has been useful, you may also see a short App Store review prompt.")
            } else if successDraft?.suggestsSupportFollowUp == true {
                Text("Your feedback was sent to support with your account ID and app details, so the problem can be looked into.")
            } else {
                Text("Your feedback was sent.")
            }
        }
        .alert("Couldn’t send feedback", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(errorMessage ?? "Please try again.") }
    }

    private func submit() async {
        let submittedDraft = draft
        guard submittedDraft.isValid else { return }
        isSubmitting = true
        defer { isSubmitting = false }

        do {
            try await FeedbackService.shared.submit(submittedDraft, userId: userId)
            if submittedDraft.suggestsReview {
                ReviewPromptManager.shared.record(.positiveFeedback)
            }
            HapticPlayer.shared.play(.confirm)
            successDraft = submittedDraft
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func finishSubmission() {
        let shouldRouteToReview = successDraft?.suggestsReview == true
        successDraft = nil
        if shouldRouteToReview {
            ReviewPromptManager.shared.requestIfEligible { requestReview() }
        }
        dismiss()
    }
}
