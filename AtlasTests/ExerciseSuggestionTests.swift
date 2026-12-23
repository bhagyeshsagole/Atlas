import Foundation
import Testing
@testable import Atlas

struct ExerciseSuggestionTests {
    @Test("F-391: offline system discovery returns no suggestions without leaking transport metadata")
    func unavailable() async {
        let result = await ExerciseSuggestions.ranked {
            throw URLError(.notConnectedToInternet, userInfo: [NSUnderlyingErrorKey: NSObject()])
        }
        #expect(result.isEmpty)
    }

    @Test("Explicit queries report unavailable rather than silently claiming an empty history")
    func explicitLookup() async {
        await #expect(throws: EntityLookup.Failure.self) {
            try await EntityLookup.load { throw URLError(.timedOut) }
        }
        await #expect(throws: CancellationError.self) {
            try await EntityLookup.load { throw CancellationError() }
        }
    }

    @Test("Ranking retains frequently used exercises and remains bounded after recovery")
    func successfulRead() async throws {
        let records = (0..<12).map { index in
            ExerciseEntity(id: UUID(), name: "Exercise \(index)", muscleGroup: "Chest",
                           category: "Compound", usageCount: index)
        }
        let ordered = await ExerciseSuggestions.ranked { records }
        #expect(ordered.map(\.usageCount) == Array((2...11).reversed()))
        let explicit = try await EntityLookup.load { records }
        #expect(explicit.map(\.id) == records.map(\.id))
    }
}
