import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-559 workouts sharing flag", .localDatabase)
struct RPCSharesWorkoutsTests {
    @Test("It is off until the athlete turns on workouts, and other choices don't affect it")
    func flag() async throws {
        let athlete = try await LocalDatabase.person(), stranger = try await LocalDatabase.person()
        func shares(_ id: UUID) async throws -> Bool {
            try await stranger.client.rpc("shares_workouts", params: ["target": id.atlasId]).execute().value
        }
        #expect(try await !shares(athlete.id))
        try await Circle.share(athlete, workouts: false, meals: true, sleep: true)
        #expect(try await !shares(athlete.id))
        try await Circle.share(athlete, workouts: true, meals: false, sleep: false)
        #expect(try await shares(athlete.id))
        #expect(try await !shares(UUID()))
        await #expect(throws: PostgrestError.self) {
            let _: Bool = try await LocalDatabase.client().rpc("shares_workouts", params: ["target": athlete.id.atlasId]).execute().value
        }
    }
}
