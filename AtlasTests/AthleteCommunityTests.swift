#if DEBUG
import SwiftUI
import XCTest
@testable import Atlas

@MainActor
final class AthleteCommunityTests: XCTestCase {
    func testPrivacyExplanations() {
        XCTAssertEqual(Set(SharedMetric.allCases.map(\.accessTitle)).count, 7)
        XCTAssertFalse(SharedMetric.allCases.contains { $0.explanation.trimmed.isEmpty })
        XCTAssertEqual(Set(SharedMetric.allCases.filter(\.isHealth)), [.bodyMetrics, .recoverySummary, .sleepSummary])
    }

    func testLocalDigestAndInvite() async throws {
        try XCTSkipUnless(LocalDatabase.isRunning, "Needs the local database")
        let people = try await Circle()
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let owner = people.athlete
        let stores = AthleteStores(account: owner.id, backend: SupabaseBackend(client: owner.client), health: MemoryHealth(),
                                   directory: directory, defaults: try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)))
        defer { stores.close(); try? FileManager.default.removeItem(at: directory) }
        try await stores.crew.invite(people.friend.id, to: .bouldering, at: .now.addingTimeInterval(86400), place: nil, note: nil)
        await stores.coaching.loadDigest(of: owner.id, week: .now)
        XCTAssertEqual(stores.coaching.digest.value?.athlete, owner.id)
        for dark in [true, false] {
            try await render("athlete-local-digest", dark: dark) { DigestPage(stores: stores) }
            try await render("athlete-local-invite", dark: dark) { CommunityPage(stores: stores) }
        }
    }

    func testFriendReadOnly() async throws {
        let stores = await PreviewScene.friendScope.stores()
        defer { stores.close() }
        let friend = PreviewScene.friend
        let before = stores.sharing.state.value
        XCTAssertFalse(stores.sharing.scope.canEdit)
        for dark in [true, false] {
            try await render("athlete-friend", dark: dark) { FriendSummaryPage(stores: stores, person: friend) }
            stores.sharing.open(.selfAccount(stores.account))
            try await render("athlete-share", dark: dark) { SharingPage(stores: stores) }
            try await render("athlete-access", dark: dark) { AccessEditor(stores: stores, person: friend) }
            try await render("athlete-social", dark: dark) { CommunityPage(stores: stores) }
            try await render("athlete-invite", dark: dark) { FriendActions(stores: stores, person: friend) }
            try await render("athlete-blocks", dark: dark) { BlockedPage(stores: stores) }
            try await render("athlete-challenges", dark: dark) { ChallengeList(stores: stores) }
            try await render("athlete-newchallenge", dark: dark) { ChallengeForm(stores: stores) }
            try await render("athlete-digest", dark: dark) { DigestPage(stores: stores) }
        }
        try await render("athlete-access-AX5", dark: true, size: .accessibility5) { AccessEditor(stores: stores, person: friend) }
        try await render("athlete-social-XXXL", dark: false, size: .xxxLarge) { CommunityPage(stores: stores) }
        stores.sharing.open(.selfAccount(stores.account))
        XCTAssertNil(stores.sharing.friend)
        XCTAssertEqual(stores.sharing.state.value, before)
    }
}
#endif
