import AppIntentsTesting
import XCTest

/// These exercise the system registry from a separate UI testing process.
@available(iOS 27, *)
final class SiriIntegrationTests: XCTestCase {
    func testLastWorkoutSystemPath() async throws {
        let definitions = IntentDefinitions(bundleIdentifier: "com.bhagyesh.Atlas.dev")
        let intent = definitions.intents["LastWorkoutIntent"].makeIntent()
        _ = try await intent.run()
    }

    func testExerciseHistoryBenchResolution() async throws {
        let definitions = IntentDefinitions(bundleIdentifier: "com.bhagyesh.Atlas.dev")
        let matches = try await definitions.entities["ExerciseEntity"].entities(matching: "bench")
        let names: [String] = try matches.map { entity in
            let name: String = try entity.name
            return name
        }
        XCTAssertTrue(names.contains { $0.localizedCaseInsensitiveContains("bench") })
    }
}
