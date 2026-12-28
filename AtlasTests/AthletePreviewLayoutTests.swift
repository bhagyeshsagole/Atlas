#if DEBUG
import SwiftUI
import XCTest
@testable import Atlas

@MainActor
final class AthletePreviewLayoutTests: XCTestCase {
    func testRecoveryPreview() async throws {
        for scene in [PreviewScene.multiSport, .missingSleep, .dayOne] {
            let stores = await scene.stores()
            defer { stores.close() }
            let vitals = stores.recovery.vitals
            func series(_ kind: Vital) -> [(date: Date, value: Double)] {
                vitals[kind]?.days.suffix(7).map { ($0.day, $0.value) } ?? []
            }
            func today(_ kind: Vital) -> Double? {
                series(kind).first { Calendar.current.isDate($0.date, inSameDayAs: PreviewScene.noon) }?.value
            }
            let sleep = today(.sleepHours), rhr = today(.restingHeartRate), hrv = today(.hrvSDNN)
            let metrics = HealthMetrics(date: PreviewScene.noon, restingHeartRate: rhr, hrvMS: hrv,
                                        sleepHours: sleep, sleepQuality: nil, steps: nil,
                                        readinessScore: .computeSimple(hrv: hrv, rhr: rhr, sleepHours: sleep))
            XCTAssertEqual(metrics.readiness != nil, scene == .multiSport, scene.rawValue)
            if scene == .missingSleep { XCTAssertNil(sleep) }
            let trends = ExtendedHealthMetrics(sleepTrend: series(.sleepHours), rhrTrend: series(.restingHeartRate),
                                              hrvTrend: series(.hrvSDNN))
            try await capture("recovery-\(scene.rawValue)") {
                RecoveryMetricsCubes(metrics: metrics, extended: trends, isLoading: false) {
                    XCTFail("A preview must never request Health access")
                }.padding()
            }
        }
    }

    func testLogLayouts() async throws {
        let logger = WorkoutLoggerService(name: "Push", workoutType: "lift")
        logger.startRest(seconds: 90)
        defer { logger.skipRest() }
        for scale in [DynamicTypeSize.large, .xxxLarge, .accessibility5] {
            try await capture("rest-\(scale)") {
                SessionRestControls(logger: logger).dynamicTypeSize(scale)
            }
            try await capture("meal-\(scale)") {
                MealLogSheet(userId: UUID()) { XCTFail("No meal should be saved") }
                    .dynamicTypeSize(scale)
            }
        }
    }

    private func capture(_ name: String, @ViewBuilder content: () -> some View) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: content().frame(maxWidth: .infinity).background(Theme.background))
        window.rootViewController = host
        window.overrideUserInterfaceStyle = .dark
        window.isHidden = false
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(350))
        let size = host.sizeThatFits(in: CGSize(width: window.bounds.width, height: window.bounds.height))
        XCTAssertGreaterThan(size.height, 44)
        XCTAssertLessThanOrEqual(size.width, window.bounds.width, name)
        let image = UIGraphicsImageRenderer(size: size).image { ctx in
            ctx.cgContext.translateBy(x: 0, y: (size.height - window.bounds.height) / 2)
            XCTAssertTrue(window.drawHierarchy(in: window.bounds, afterScreenUpdates: true))
        }
        let shot = XCTAttachment(image: image)
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
#endif
