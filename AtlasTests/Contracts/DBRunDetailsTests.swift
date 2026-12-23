import Foundation
import HealthKit
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-449, F-501…F-506 run details", .localDatabase)
struct DBRunDetailsTests {
    @Test func access() async throws {
        let circle = try await Circle()
        let workout = try await circle.athlete.client.add("workouts", ["user_id": circle.athlete.key, "workout_type": "run", "started_at": "2026-12-01T10:00:00Z"])
        let row = try await circle.athlete.client.add("run_details", ["workout_id": workout["id"]!, "distance_km": 10])
        try await Contract(table: "run_details", owner: "workout_id", friendReads: true, coachReads: true, change: ["avg_heart_rate": 150])
            .check(circle, row: row, match: ["id": try #require(row["id"]?.stringValue)])
    }

    @Test("The Health import saves a run once, joins a logged run and adds missing details")
    func app() async throws {
        let athlete = try await LocalDatabase.person()
        let ledger = HealthWorkoutLedger(supabase: athlete.client)
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        func run(_ id: UUID, km: Double = 10) -> HKWorkoutSummary {
            .init(hkUUID: id, workoutType: .running, startDate: start, endDate: start + 3000, durationSeconds: 3000, activeCalories: 600,
                  runDetails: .init(distanceKm: km, avgPaceSecPerKm: 300, avgHeartRate: 151.6, maxHeartRate: 176, elevationGainM: 80,
                                    splits: [.init(km: 1, paceSecPerKm: 301, heartRate: nil)]))
        }
        let first = UUID(), second = UUID()
        #expect(try await ledger.insert(run(first), for: athlete.id))
        #expect(try await !ledger.insert(run(first), for: athlete.id))
        #expect(try await ledger.savedIDs(for: athlete.id) == [first])
        try await ledger.complete(run(first, km: 10.5), for: athlete.id)

        let logged = try await athlete.client.add("workouts", ["user_id": athlete.key, "workout_type": "run", "started_at": .string((start + 60).ISO8601Format())])
        let unlinked = try await ledger.unlinked(from: start - 3600, to: start + 3600, for: athlete.id)
        #expect(unlinked.map(\.id.atlasId) == [logged["id"]?.stringValue])
        try await ledger.link(run(second), to: unlinked[0].id, for: athlete.id)
        await #expect(throws: HealthWorkoutLedger.Failure.self) { try await ledger.link(run(UUID()), to: unlinked[0].id, for: athlete.id) }
        #expect(try await ledger.count(for: athlete.id) == 2)
        let details = await athlete.client.visible("run_details", [:])
        #expect(Set(details.compactMap { $0["distance_km"]?.doubleValue ?? $0["distance_km"]?.intValue.map(Double.init) }) == [10, 10.5])
        #expect(details.allSatisfy { $0["splits_json"]?.arrayValue?.count == 1 })
    }

    @Test("F-167 and F-168: a run's tag and notes can be cleared, but only after they were shown")
    func notes() async throws {
        let athlete = try await LocalDatabase.person()
        let row = try await athlete.client.add("workouts", ["user_id": athlete.key, "workout_type": "run", "started_at": "2026-12-01T10:00:00Z"])
        let id = try #require(row["id"]?.stringValue.flatMap(UUID.init(uuidString:)))
        let run = WorkoutFeedItem(id: id, workoutType: "run", workoutSubtype: nil, title: "Run", startedAt: .now, endedAt: nil, durationSeconds: nil,
                                  caloriesBurned: nil, source: .atlas, runStats: nil, liftStats: nil, notes: nil, appleHealthId: nil)
        func saved() async throws -> [String?] {
            let workout = try await WorkoutDetails(account: athlete.id, client: athlete.client).workout(id)
            return [workout?.workout_subtype, workout?.notes]
        }
        let editor = WorkoutFeedService(supabase: athlete.client)
        try await editor.saveRunDetails(for: run, userId: athlete.id, workoutSubtype: "easy", notes: " Windy ")
        #expect(try await saved() == ["easy", "Windy"])

        // The form opened empty because the saved notes never loaded.
        try await editor.saveRunDetails(for: run, userId: athlete.id, workoutSubtype: nil, notes: "")
        #expect(try await saved() == ["easy", "Windy"])

        #expect(await editor.fetchRunDetailsContext(for: run, userId: athlete.id)?.notes == "Windy")
        try await editor.saveRunDetails(for: run, userId: athlete.id, workoutSubtype: "easy", notes: "")
        #expect(try await saved() == ["easy", nil])
    }
}
