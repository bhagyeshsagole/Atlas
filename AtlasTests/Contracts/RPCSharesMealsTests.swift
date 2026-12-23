import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-557 meals sharing flag", .localDatabase)
struct RPCSharesMealsTests {
    @Test("It is off until the athlete turns on meals, and other choices don't affect it")
    func flag() async throws {
        let athlete = try await LocalDatabase.person(), stranger = try await LocalDatabase.person()
        func shares(_ id: UUID) async throws -> Bool {
            try await stranger.client.rpc("shares_meals", params: ["target": id.atlasId]).execute().value
        }
        #expect(try await !shares(athlete.id))
        try await Circle.share(athlete, workouts: true, meals: false, sleep: true)
        #expect(try await !shares(athlete.id))
        try await Circle.share(athlete, workouts: false, meals: true, sleep: false)
        #expect(try await shares(athlete.id))
        #expect(try await !shares(UUID()))
        await #expect(throws: PostgrestError.self) {
            let _: Bool = try await LocalDatabase.client().rpc("shares_meals", params: ["target": athlete.id.atlasId]).execute().value
        }
    }
}
