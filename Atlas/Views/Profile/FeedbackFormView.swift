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
        ScrollView {
            VStack(spacing: Theme.Spacing.lg) {
                sentimentCard
                categoryCard
                messageCard
                privacyCard
            }
            .padding(Theme.Spacing.md)
            .padding(.bottom, Theme.Spacing.xxl)
        }
        .atlasBackground()
        .navigationTitle("Send Feedback")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    Task { await submit() }
                } label: {
                    if isSubmitting { ProgressView() } else { Text("Send") }
                }
                .disabled(!draft.isValid || isSubmitting)
            }
        }
        .alert("Thanks for helping Atlas", isPresented: Binding(
            get: { successDraft != nil },
            set: { if !$0 { successDraft = nil } }
        )) {
            Button("Done") { finishSubmission() }
        } message: {
            if successDraft?.suggestsReview == true {
                Text("Your feedback was sent. If Atlas has been useful, you may also see a quick App Store review prompt.")
            } else if successDraft?.suggestsSupportFollowUp == true {
                Text("Your feedback was sent to the support queue with your account ID and app details so we can investigate.")
            } else {
                Text("Your feedback was sent securely. Thank you.")
            }
        }
        .alert("Couldn’t Send Feedback", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "Please try again.")
        }
    }

    private var sentimentCard: some View {
        VStack(spacing: Theme.Spacing.md) {
            Text("How is Atlas working for you?")
                .font(Theme.Font.headline)
                .foregroundStyle(Theme.textPrimary)

            HStack(spacing: Theme.Spacing.sm) {
                ForEach(1...5, id: \.self) { value in
                    Button {
                        Haptics.selection()
                        withAnimation(.snappy(duration: 0.2)) { rating = value }
                    } label: {
                        Image(systemName: sentimentSymbol(value))
                            .font(.system(size: 23, weight: .semibold))
                            .foregroundStyle(rating == value ? sentimentColor(value) : Theme.textTertiary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, Theme.Spacing.sm)
                            .background(
                                (rating == value ? sentimentColor(value).opacity(0.16) : Color.white.opacity(0.04)),
                                in: RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Rating \(value) of 5")
                    .accessibilityAddTraits(rating == value ? .isSelected : [])
                }
            }
        }
        .padding(Theme.Spacing.md)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
    }

    private var categoryCard: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Text("CATEGORY")
                .font(Theme.Font.micro)
                .foregroundStyle(Theme.textSecondary)

            Picker("Category", selection: $category) {
                ForEach(FeedbackCategory.allCases) { item in
                    Label(item.title, systemImage: item.symbol).tag(item)
                }
            }
            .pickerStyle(.menu)
            .tint(Theme.accent)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(Theme.Spacing.md)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
    }

    private var messageCard: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            HStack {
                Text("MESSAGE")
                    .font(Theme.Font.micro)
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                Text("\(draft.trimmedMessage.count)/4000")
                    .font(Theme.Font.micro)
                    .foregroundStyle(draft.trimmedMessage.count > 4000 ? Theme.readinessRed : Theme.textTertiary)
            }

            TextEditor(text: $message)
                .font(Theme.Font.bodyText)
                .foregroundStyle(Theme.textPrimary)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 150)
                .overlay(alignment: .topLeading) {
                    if message.isEmpty {
                        Text("Tell us what happened or what would make Atlas better…")
                            .font(Theme.Font.bodyText)
                            .foregroundStyle(Theme.textTertiary)
                            .padding(.top, 8)
                            .padding(.leading, 5)
                            .allowsHitTesting(false)
                    }
                }
        }
        .padding(Theme.Spacing.md)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
    }

    private var privacyCard: some View {
        Label {
            Text("Atlas sends your account ID, rating, message, app version, iOS version, and device type. Screenshots and health or profile data are not attached.")
                .font(Theme.Font.caption)
        } icon: {
            Image(systemName: "hand.raised.fill")
                .foregroundStyle(Theme.accent)
        }
        .foregroundStyle(Theme.textSecondary)
        .padding(Theme.Spacing.md)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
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
            Haptics.success()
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

    private func sentimentSymbol(_ value: Int) -> String {
        switch value {
        case 1: "face.dashed.fill"
        case 2: "cloud.rain.fill"
        case 3: "minus.circle.fill"
        case 4: "hand.thumbsup.fill"
        default: "heart.fill"
        }
    }

    private func sentimentColor(_ value: Int) -> Color {
        switch value {
        case 1...2: Theme.readinessRed
        case 3: Theme.readinessYellow
        default: Theme.readinessGreen
        }
    }
}
