import Foundation
import Testing
@testable import Atlas

@Suite("F-391…F-394 finding what was said")
struct EntitySearchTests {
    private func exercise(_ name: String, uses: Int = 0, daysAgo: Double? = nil) -> ExerciseEntity {
        .init(id: UUID(), name: name, muscleGroup: "Chest", category: "Compound", usageCount: uses, lastUsedAt: daysAgo.map { .now.addingTimeInterval(-$0 * 86_400) })
    }

    @Test("Every word has to appear, in any order, case or accent")
    func words() {
        let fields = ["Push day", "Strength Training", "Développé couché"]
        #expect(AtlasEntityStore.textMatches("DAY push", fields: fields))
        #expect(AtlasEntityStore.textMatches("developpe", fields: fields))
        #expect(AtlasEntityStore.textMatches("push-day!", fields: fields))
        #expect(!AtlasEntityStore.textMatches("push legs", fields: fields))
        #expect(AtlasEntityStore.textMatches("  ", fields: fields))
    }

    @Test("The exact name comes first, then names that start with it, then the most used")
    func exercises() {
        let all = [exercise("Incline Bench Press", uses: 40), exercise("Bench Press", uses: 2), exercise("Bench Press Close Grip", uses: 9), exercise("Squat", uses: 90)]
        #expect(AtlasEntityStore.fuzzyExerciseMatches(all, query: "bench press").map(\.name) == ["Bench Press", "Bench Press Close Grip", "Incline Bench Press"])
        #expect(AtlasEntityStore.fuzzyExerciseMatches(all, query: "deadlift").isEmpty)
        #expect(AtlasEntityStore.fuzzyExerciseMatches(all, query: "").first?.name == "Squat")
        let tied = [exercise("Dip", uses: 3, daysAgo: 9), exercise("Row", uses: 3, daysAgo: 1), exercise("Curl")]
        #expect(AtlasEntityStore.rankedExercises(tied).map(\.name) == ["Row", "Dip", "Curl"])
    }
}
