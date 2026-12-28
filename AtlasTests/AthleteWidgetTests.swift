#if DEBUG
import XCTest
import SwiftUI
@testable import Atlas

@MainActor
final class AthleteWidgetTests: XCTestCase {
    func testOpenControlsAndActionNames() async throws {
        let previous = OpenAtlasTool.open
        defer { OpenAtlasTool.open = previous }
        var opened: [Route] = []
        OpenAtlasTool.open = { url in
            if let route = Route(url) { opened.append(route) }
        }
        _ = try await OpenAtlasTool(.water).perform()
        _ = try await OpenAtlasTool(.hangboard).perform()
        XCTAssertEqual(opened, [.feature(.log(.water)), .feature(.hangboard)])
        let actions: [QuickAction] = [.resume, .logMeal, .logWater, .logCaffeine, .logWeight, .journal, .checklist(UUID()), .hangTimer] + Discipline.allCases.map(QuickAction.start)
        for url in actions.compactMap(\.url) { XCTAssertNotNil(TrainingGlanceView.actionName(url), url.absoluteString) }
    }

    func testSurfaces() async throws {
        let training = await PreviewScene.multiSport.stores()
        let racing = await PreviewScene.halfTriathlon.stores()
        let firstDay = await PreviewScene.dayOne.stores()
        defer { training.close(); racing.close(); firstDay.close() }
        let now = PreviewScene.noon
        let old = now.addingTimeInterval(86400)
        let data = try XCTUnwrap(training.glance(at: now))
        XCTAssertTrue(RecoveryTodayIntent.answer(.offline(training.recovery.score.value)).contains("refresh"))
        let lock = TrainingGlanceView(glance: data, date: now, size: .lock)
        let stale = TrainingGlanceView(glance: data, date: old, size: .lock)
        let out = TrainingGlanceView(glance: nil, date: now, size: .lock)
        let score = try XCTUnwrap(data.recovery?.score)
        XCTAssertTrue(lock.headline.contains(String(score)))
        XCTAssertEqual(stale.headline, "Update in Atlas")
        XCTAssertEqual(out.headline, "Open Atlas")
        try await render("athlete-widget-content", dark: false) {
            VStack(alignment: .leading, spacing: 20) {
                TrainingGlanceView(glance: data, date: now, size: .today)
                TrainingGlanceView(glance: data, date: now, size: .week)
                TrainingGlanceView(glance: racing.glance(at: now), date: now, size: .extended)
                TrainingGlanceView(glance: data, date: now, size: .extended)
                TrainingGlanceView(glance: firstDay.glance(at: now), date: now, size: .today)
                HStack {
                    TrainingGlanceView(glance: data, date: now, size: .circular)
                    lock
                }
                lock.redacted(reason: .privacy)
                stale
                out
            }.padding()
        }
        let rest = SessionTimer(kind: .rest, startedAt: .now, endsAt: .now.addingTimeInterval(100))
        let hang = SessionTimer(kind: .work, startedAt: .now, endsAt: .now.addingTimeInterval(20), set: 1, sets: 3)
        let hold = SessionTimer(kind: .rest, startedAt: .now, endsAt: .now, set: 2, sets: 3, paused: 7)
        try await render("athlete-activity-timers", dark: false) {
            VStack(spacing: 24) {
                SessionCountdown(timer: rest, allowsChanges: true)
                SessionCountdown(timer: hang)
                SessionCountdown(timer: hold)
                SessionCountdown(timer: hang, compact: true)
            }.frame(width: 315)
        }
    }
}
#endif
