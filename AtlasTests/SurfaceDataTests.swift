import CoreSpotlight
import Foundation
import ImageIO
import Supabase
import SwiftUI
import Testing
import UIKit
import UserNotifications
@testable import Atlas

@MainActor
@Suite("Widgets, Lock Screen, Spotlight, links, reminders and exports")
struct SurfaceDataTests {
    private func session(_ scene: PreviewScene) async -> AthleteStores { await scene.stores() }

    @Test("Every place survives a trip through its link")
    func links() {
        let id = UUID()
        let places: [Route.Feature] = [.recovery, .journal, .timeline, .hangboard, .projects, .pyramid, .shoes, .gear, .swimTest, .season, .wrapped, .sharing, .whoop, .checkIn, .digest,
                                       .challenges, .strength, .sports, .goals, .goal(id), .project(id), .race(id), .checklist(id), .studio(workout: id), .studio(workout: nil), .challenge(id), .invite(id),
                                       .exercise(id), .friend(id), .log(.water), .log(.caffeine), .log(.electrolytes), .log(.supplement), .logWeight]
        for place in places { #expect(Route(place.url) == .feature(place)) }
        for text in ["atlas://go/unknown", "atlas://go/race", "atlas://go/race?id=1", "atlas://go/log/wine", "atlas://go/recovery?id=1"] { #expect(Route(URL(string: text)!) == nil) }
    }

    @Test("Every quick action with a link opens something Atlas knows")
    func actions() {
        let actions: [QuickAction] = [.resume, .logMeal, .logWater, .logCaffeine, .logWeight, .journal, .checklist(UUID()), .hangTimer] + Discipline.allCases.map(QuickAction.start)
        for action in actions { if let url = action.url { #expect(Route(url) != nil) } }
        #expect(QuickAction.start(.swimming).url == nil)
    }

    @Test("The widget gets numbers it can show, and nothing before the first load")
    func glance() async throws {
        let glance = try #require(await session(.multiSport).glance(at: PreviewScene.noon))
        #expect(glance.recovery?.score != nil)
        #expect(glance.hardestClimb == "V5" && glance.climbPlace == "indoor")
        #expect(!glance.muscles.isEmpty)
        #expect(!glance.actions.isEmpty)
        #expect(glance.waterMl == nil)
        #expect(glance.isCurrent(at: PreviewScene.noon) && !glance.isCurrent(at: PreviewScene.noon.addingTimeInterval(86_400)))
        let day = try #require(glance.day)
        #expect((3...5).contains(day.corners.count) && day.corners.first?.name == "sleep" && day.signs.allSatisfy { (0...1).contains($0.share) } && !day.signs.isEmpty)
        #expect(try JSONDecoder().decode(AthleteGlance.self, from: Data(#"{"asOf":0,"muscles":[],"actions":[]}"#.utf8)).day == nil)
        let new = try #require(await session(.dayOne).glance(at: PreviewScene.noon))
        #expect(new.recovery == nil && new.streakWeeks == nil && new.load == nil && new.muscles.isEmpty)
        #expect(await session(.halfTriathlon).glance(at: PreviewScene.noon)?.race?.name == "Lake 70.3")
        let unloaded = AthleteStores(account: UUID(), backend: MemoryBackend(), health: MemoryHealth(), directory: .temporaryDirectory.appending(path: UUID().uuidString))
        #expect(unloaded.glance() == nil)
    }

    @Test("A snapshot from an earlier version still opens")
    func oldSnapshot() throws {
        let old = WidgetSnapshot(generatedAt: .now, weeklyStreak: 2, last7Days: [], monthDays: [], templates: [], nutrition7d: [], nutrition30d: [])
        #expect(try JSONDecoder().decode(WidgetSnapshot.self, from: JSONEncoder().encode(old)).athlete == nil)
        let state = #"{"activityKind":"workout","currentExercise":"Squat","totalSets":1,"totalReps":5,"setsCompleted":1,"totalSetsPlanned":2,"currentExerciseSets":[],"exerciseLog":[],"climbSends":0,"climbAttempts":0,"recentClimbs":[]}"#
        #expect(try JSONDecoder().decode(WorkoutActivityAttributes.ContentState.self, from: Data(state.utf8)).timer == nil)
    }

    @Test("A widget wears the background that was picked, and the usual one for data without a name or with an unknown one")
    func widgetBackground() throws {
        let old = #"{"asOf":0,"actions":[],"muscles":[],"colors":"duskGold"}"#
        #expect(try JSONDecoder().decode(AthleteGlance.self, from: Data(old.utf8)).background == nil)
        #expect(GlanceRoom.tones("duskGold", nil) == Backdrop.dusk.tones && GlanceRoom.tones(nil, nil) == Backdrop.mist.tones)
        #expect(GlanceRoom.tones("duskGold", "rust") == Backdrop.rust.tones && GlanceRoom.tones("oceanCoral", "plaid") == Backdrop.mist.tones)

        var style = GlanceStyle(room: Backdrop.obsidian.tones)
        #expect(style.ink == .white && style.onArea == Tone.ink.color && style.words(.energy) == style.palette.text(.energy, on: Backdrop.obsidian.tones).color)
        // What the system draws on black, or in one color, doesn't change with the background.
        style.isOnBlack = true
        #expect(style.ink == .white && style.onArea == .white)
        #expect(GlanceStyle(room: Backdrop.sakura.tones).ink == Tone.ink.color)
        let live = GlanceStyle(room: Backdrop.obsidian.tones, isPlain: true)
        #expect(live.ink == .primary && live.onArea == .primary)
    }

    @Test("A widget says what it knows about this day, and nothing about it after midnight")
    func widgetWords() throws {
        let now = Date(timeIntervalSince1970: 1_797_000_000), next = now.addingTimeInterval(86_400)
        let day = AthleteGlance.Day(corners: [.init(name: "sleep", share: 0.9, isDone: true, isOver: false), .init(name: "energy", share: 1, isDone: false, isOver: true), .init(name: "protein", share: nil, isDone: false, isOver: false)], signs: [], isComplete: false)
        #expect(day.spoken == "Sleep done, Energy above the target, Protein not logged yet")
        #expect(day.sentence == "1 of 3 parts done.")
        var snapshot = WidgetSnapshot(generatedAt: now, weeklyStreak: 4, last7Days: [], monthDays: [], templates: [], nutrition7d: [], nutrition30d: [])
        #expect(snapshot.streak(at: next) == 4)
        snapshot.athlete = AthleteGlance(asOf: now, day: day, streakWeeks: 6)
        #expect(snapshot.today(at: now)?.day == day && snapshot.streak(at: now) == 6)
        #expect(snapshot.today(at: next) == nil && snapshot.streak(at: next) == nil)
        for name in DayShape.Kind.allCases.map(\.rawValue) + BodyResponse.Sign.allCases.map(\.rawValue) { #expect(DotRole(glance: name) != nil, "\(name) has no color in the widgets") }
        // The same picture whether or not there is something to light.
        #expect(DotPicture.glance(nil, palette: DotPalette(colors: .duskGold)).dots.allSatisfy { $0.lit == 0 })
    }

    @Test("The Lock Screen names the last set in the person's unit, and a timer it can't trust stays away")
    func liveSession() {
        typealias Row = WorkoutActivityAttributes.ContentState.SetRow
        var state = WorkoutActivityAttributes.ContentState(currentExercise: "Squat", totalSets: 1, totalReps: 5, setsCompleted: 1, totalSetsPlanned: 2, currentExerciseSets: [Row(setNumber: 1, weightLb: 220.46226, reps: 5, isDone: true), Row(setNumber: 2, isDone: false)],
                                                           exerciseLog: [.init(exerciseName: "Squat", sets: 1, reps: 5), .init(exerciseName: "Row", sets: 0, reps: 0)], timer: SessionTimer(kind: .rest, startedAt: .now, endsAt: .now.addingTimeInterval(60)))
        #expect(LiveSession(name: "Legs", startedAt: .now, state: state).lastSet == "220.5 lb, 5 reps")
        state.usesKilograms = true
        let session = LiveSession(name: "Legs", startedAt: .now, state: state)
        #expect(session.lastSet == "100 kg, 5 reps" && session.next == "Row" && session.totals == "1 set, 5 reps" && session.timer != nil)
        #expect(LiveSession(name: "Legs", startedAt: .now, state: state, isStale: true).timer == nil)
        state.currentExerciseSets = [Row(setNumber: 1, weightLb: nil, reps: 12, isDone: true)]
        #expect(LiveSession(name: "Legs", startedAt: .now, state: state).lastSet == "Body weight, 12 reps")
    }

    @Test("The hang timer on the Lock Screen ends when the clock says")
    func timer() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var clock = IntervalClock(.maxHangs, startedAt: start)
        let first = try #require(clock.timer(at: start.addingTimeInterval(16)))
        #expect(first.kind == .work && first.endsAt == start.addingTimeInterval(25) && first.startedAt == start.addingTimeInterval(15) && first.paused == nil)
        clock.pause(at: start.addingTimeInterval(20))
        #expect(clock.timer(at: start.addingTimeInterval(60))?.paused == 5)
        #expect(clock.timer(at: start.addingTimeInterval(60))?.interval.upperBound == start.addingTimeInterval(65))
    }

    @Test("A timer rings once for each end that is still ahead, and a tap returns to it")
    func timerAlerts() throws {
        let account = UUID(), now = Date(timeIntervalSince1970: 1_797_000_000)
        let clock = IntervalClock(.maxHangs, startedAt: now)
        let dates = clock.cues(after: now).filter { $0.cue == .warning }.map(\.date)
        #expect(dates.count == 5)
        let requests = TimerAlert.requests(.hangTimer, at: dates + [now.addingTimeInterval(-5)], words: .init(title: "Get ready", body: "Soon"), account: account, now: now)
        #expect(requests.count == 5)
        #expect(Set(requests.map(\.identifier)).count == 5)
        let first = try #require(requests.first)
        #expect((first.trigger as? UNTimeIntervalNotificationTrigger)?.timeInterval == 5)
        #expect(NotificationRoute(requestID: first.identifier, payload: first.content.userInfo, action: UNNotificationDefaultActionIdentifier)?.authorizedDestination(for: .signedIn(account)) == .feature(.hangboard))
        let rest = try #require(TimerAlert.requests(.restOver, at: [now.addingTimeInterval(90)], words: .init(title: "Rest is over", body: "Next set"), account: account, now: now).first)
        #expect(NotificationRoute(requestID: rest.identifier, payload: rest.content.userInfo, action: UNNotificationDefaultActionIdentifier)?.authorizedDestination(for: .signedIn(account)) == .resume)
        #expect(NotificationRoute(requestID: rest.identifier, payload: rest.content.userInfo, action: UNNotificationDefaultActionIdentifier)?.authorizedDestination(for: .signedIn(UUID())) == nil)
    }

    @Test("Spotlight items open their own project or race")
    func spotlight() async {
        let items = await session(.multiSport).searchItems + session(.halfTriathlon).searchItems
        #expect(items.count == 2)
        #expect(items.allSatisfy { URL(string: $0.uniqueIdentifier).flatMap(Route.init) != nil })
    }

    @Test("Spoken recovery gives a reason when there is no score")
    func spoken() async {
        #expect(RecoveryTodayIntent.answer(await session(.multiSport).recovery.score).contains("out of 100"))
        #expect(RecoveryTodayIntent.answer(.insufficientData(daysCollected: 13, required: 14)) == "I need 1 more day of sleep and heart data first.")
        #expect(RecoveryTodayIntent.answer(.insufficientData(daysCollected: 4, required: 14)) == "I need 10 more days of sleep and heart data first.")
        #expect(RecoveryTodayIntent.answer(.permissionDenied(.health)).contains("Health"))
    }

    @Test("Health numbers go to the AI only after a yes, and a no works at once")
    func consent() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!, account = UUID()
        #expect(!AIHealthConsent.isGiven(by: account, in: defaults) && !AIHealthConsent.isGiven(by: nil, in: defaults))
        AIHealthConsent.set(true, for: account, in: defaults)
        #expect(AIHealthConsent.isGiven(by: account, in: defaults) && !AIHealthConsent.isGiven(by: UUID(), in: defaults))
        #expect(AIHealthConsent.date(for: account, in: defaults) != nil)
        AIHealthConsent.set(false, for: account, in: defaults)
        #expect(!AIHealthConsent.isGiven(by: account, in: defaults))
    }

    @Test("Each picture has the size of its format, and a JPEG carries no metadata")
    func pictures() async throws {
        let renderer = StudioRenderer()
        for format in StudioFormat.allCases {
            let layer = renderer.layers(format) { Text("8 km").foregroundStyle(.white) }
            #expect(layer?.width == format.width && layer?.height == format.height)
            let data = try await renderer.compose(photo: nil, cutout: nil, behind: nil, front: layer, format: format, isTransparent: true)
            let image = try #require(UIImage(data: data)?.cgImage)
            #expect(image.width == format.width && image.height == format.height)
        }
        let picture = try await renderer.compose(photo: nil, cutout: nil, behind: nil, front: nil, format: .story)
        let jpeg = try #require(await renderer.jpeg(picture)), source = try #require(CGImageSourceCreateWithData(jpeg as CFData, nil))
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        #expect(properties?[kCGImagePropertyGPSDictionary] == nil)
        #expect((properties?[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFModel] == nil)
    }

    @Test("Photos of a studio project stay with one account and go with it")
    func photos() throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let mine = StudioPhotos(account: UUID(), directory: directory), other = StudioPhotos(account: UUID(), directory: directory)
        let name = try mine.save(Data([1, 2, 3]))
        #expect(mine.read(name) == Data([1, 2, 3]) && other.read(name) == nil)
        #expect(mine.read("../\(name)") == mine.read(name))
        mine.erase()
        #expect(mine.read(name) == nil)
    }

    @Test("Server errors become the reasons a screen can explain")
    func problems() {
        #expect(SupabaseBackend.problem(URLError(.notConnectedToInternet)) as? Problem == .offline)
        #expect(SupabaseBackend.problem(CancellationError()) is CancellationError)
        let codes: [(String, Problem)] = [("42P01", .notDeployed), ("PGRST202", .notDeployed), ("PGRST205", .notDeployed), ("42501", .notAllowed), ("PGRST301", .signedOut), ("57014", .tryLater), ("53300", .tryLater), ("23514", .other)]
        for (code, problem) in codes { #expect(SupabaseBackend.problem(PostgrestError(code: code, message: "")) as? Problem == problem) }
        let answers: [(Int, String, Problem)] = [(503, "needs_setup", .needsSetup("WHOOP")), (401, "needs_sign_in", .signedOut), (429, "daily_limit", .tryLater), (404, "", .notDeployed), (500, "", .tryLater)]
        for (status, code, problem) in answers {
            #expect(SupabaseBackend.problem(FunctionsError.httpError(code: status, data: Data(#"{"code":"\#(code)"}"#.utf8))) as? Problem == problem)
        }
    }
}
