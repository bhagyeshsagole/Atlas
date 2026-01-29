import XCTest
import SwiftData
@testable import Atlas

@MainActor
final class HistoryImportParserTests: XCTestCase {

    func testMultiDayCreatesTwoSessions() async throws {
        let input = """
        Mon Jan 20
        Bench Press: 135x6; 155x5
        Pull-ups: x8; x6

        Tue 1/21
        Squat 185x5x2
        """
        let result = await HistoryImportService.parseWorkoutHistory(rawText: input, preferredUnit: .lb)
        XCTAssertEqual(result.sessions.count, 2)
        XCTAssertGreaterThan(result.totalSets, 0)

        let (_, context) = makeContext()
        let importResult = HistoryImportService.importSessions(result, to: context)
        XCTAssertEqual(importResult.imported, 2)
    }

    func testBodyweightRepsOnlyParses() async throws {
        let input = "Pull-ups: x8; x6; x5"
        let result = await HistoryImportService.parseWorkoutHistory(rawText: input, preferredUnit: .kg)
        XCTAssertEqual(result.totalSets, 3)
        let pullups = result.sessions.first?.exercises.first
        XCTAssertEqual(pullups?.sets.count, 3)
        XCTAssertNil(pullups?.sets.first?.weightValue)
    }

    func testStandardWeightRepsPattern() async {
        let input = "Bench 135x6"
        let result = await HistoryImportService.parseWorkoutHistory(rawText: input, preferredUnit: .lb)
        XCTAssertEqual(result.totalSets, 1)
        XCTAssertEqual(result.sessions.first?.exercises.first?.sets.first?.reps, 6)
        XCTAssertEqual(result.sessions.first?.exercises.first?.sets.first?.weightValue, 135)
    }

    func testShorthandMultiplierParses() async {
        let input = "Lat Pulldown 160x8x3"
        let result = await HistoryImportService.parseWorkoutHistory(rawText: input, preferredUnit: .lb)
        XCTAssertEqual(result.totalSets, 3)
    }

    func testDropSetArrowOrder() async {
        let input = "Shoulder Press 120x6 -> 90x10"
        let result = await HistoryImportService.parseWorkoutHistory(rawText: input, preferredUnit: .lb)
        let sets = result.sessions.first?.exercises.first?.sets ?? []
        XCTAssertEqual(sets.count, 2)
        XCTAssertEqual(sets[0].tag, SetTag.S.rawValue)
        XCTAssertEqual(sets[1].tag, SetTag.DS.rawValue)
    }

    func testBulletsAndEmojiWithoutColons() async {
        let input = "• Deadlift 225x5 • Farmer Walk 50x30s 😊"
        let result = await HistoryImportService.parseWorkoutHistory(rawText: input, preferredUnit: .lb)
        XCTAssertGreaterThanOrEqual(result.totalExercises, 1)
        XCTAssertGreaterThan(result.totalSets, 0)
    }

    func testMissingUnitsAssumePreferred() async {
        let input = "Press 60x5 65x5"
        let result = await HistoryImportService.parseWorkoutHistory(rawText: input, preferredUnit: .kg)
        let units = result.sessions.first?.exercises.first?.sets.compactMap { $0.weightUnit }
        XCTAssertTrue(units?.allSatisfy { $0 == WorkoutUnits.kg.label } ?? false)
    }

    func testGarbageLineProducesWarningButContinues() async {
        let input = """
        Bench 135x5
        something that is not a set
        155x5
        """
        let result = await HistoryImportService.parseWorkoutHistory(rawText: input, preferredUnit: .lb)
        XCTAssertGreaterThan(result.warnings.count, 0)
        XCTAssertGreaterThan(result.totalSets, 1)
    }

    // MARK: - Helpers

    private func makeContext() -> (ModelContainer, ModelContext) {
        let schema = Schema([WorkoutSession.self, ExerciseLog.self, SetLog.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try! ModelContainer(for: schema, configurations: config)
        let context = ModelContext(container)
        return (container, context)
    }
}
