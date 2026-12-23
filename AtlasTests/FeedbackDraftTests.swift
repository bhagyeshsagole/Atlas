import Testing
@testable import Atlas

struct FeedbackDraftTests {
    @Test func messageValidationTrimsAndEnforcesLimits() {
        #expect(!FeedbackDraft(category: .general, rating: 3, message: "  no ").isValid)
        #expect(FeedbackDraft(category: .general, rating: 3, message: "  useful feedback  ").isValid)
        #expect(!FeedbackDraft(category: .general, rating: 3, message: String(repeating: "a", count: 4001)).isValid)
    }

    @Test func sentimentRoutesToReviewOrSupport() {
        #expect(FeedbackDraft(category: .praise, rating: 5, message: "Great app").suggestsReview)
        #expect(FeedbackDraft(category: .bug, rating: 1, message: "It crashed").suggestsSupportFollowUp)
        #expect(!FeedbackDraft(category: .general, rating: 3, message: "It is okay").suggestsReview)
    }
}
