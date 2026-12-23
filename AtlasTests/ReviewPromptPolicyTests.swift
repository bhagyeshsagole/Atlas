import Testing
@testable import Atlas

struct ReviewPromptPolicyTests {
    private let policy = ReviewPromptPolicy.atlas

    @Test func requiresEveryEngagementThreshold() {
        #expect(!policy.isEligible(sessions: 2, daysInstalled: 3, positiveMoments: 3, daysSinceLastAttempt: nil, attemptedCurrentVersion: false))
        #expect(!policy.isEligible(sessions: 3, daysInstalled: 2, positiveMoments: 3, daysSinceLastAttempt: nil, attemptedCurrentVersion: false))
        #expect(!policy.isEligible(sessions: 3, daysInstalled: 3, positiveMoments: 2, daysSinceLastAttempt: nil, attemptedCurrentVersion: false))
    }

    @Test func permitsFirstEligibleAttempt() {
        #expect(policy.isEligible(sessions: 3, daysInstalled: 3, positiveMoments: 3, daysSinceLastAttempt: nil, attemptedCurrentVersion: false))
    }

    @Test func enforcesVersionAndCooldown() {
        #expect(!policy.isEligible(sessions: 20, daysInstalled: 100, positiveMoments: 20, daysSinceLastAttempt: 100, attemptedCurrentVersion: true))
        #expect(!policy.isEligible(sessions: 20, daysInstalled: 100, positiveMoments: 20, daysSinceLastAttempt: 89, attemptedCurrentVersion: false))
        #expect(policy.isEligible(sessions: 20, daysInstalled: 100, positiveMoments: 20, daysSinceLastAttempt: 90, attemptedCurrentVersion: false))
    }
}
