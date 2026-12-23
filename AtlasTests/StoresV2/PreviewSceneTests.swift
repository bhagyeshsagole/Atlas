import Foundation
import Testing
@testable import Atlas

@MainActor
@Suite("Preview scenes")
struct PreviewSceneTests {
    private func stores(_ scene: PreviewScene) async -> AthleteStores { await scene.stores(now: noon, calendar: chicago) }

    @Test("Several sports, with climbs, a project that resets soon and a trained week")
    func multiSport() async {
        let stores = await stores(.multiSport)
        #expect(Set(stores.history.current.facts.map(\.discipline)) == [.lifting, .bouldering, .running])
        #expect(stores.climbing.pyramid(.vScale, place: .indoor).value?.hardest == "V5")
        #expect(stores.climbing.projects.first?.progress.daysLeft == 5)
        #expect(stores.recovery.score.value != nil && stores.history.load.value != nil)
        #expect(stores.strength.plan(for: PreviewScene.squat.id).last.count == 3)
        #expect(!stores.today.timeline(on: noon).events.isEmpty)
        #expect(stores.strength.muscles.value?.isEmpty == false)
        #expect(!stores.today.quickActions().isEmpty)
    }

    @Test("A marathon block has a prediction from a race, a countdown and worn shoes")
    func marathon() async {
        let stores = await stores(.marathonPrep)
        #expect(stores.endurance.nextRace?.days == 56)
        #expect(stores.endurance.predict(meters: 42_195).value != nil && stores.endurance.paces != nil)
        #expect(stores.endurance.shoes.count == 2)
        #expect(stores.endurance.shoes.allSatisfy { $0.wear(stores.endurance.runs).runs > 0 })
    }

    @Test("A swimmer has a pace, a better one than before and a stroke report")
    func swimmer() async throws {
        let stores = await stores(.swimmer)
        #expect(stores.endurance.swimTests.count == 2)
        let pace = try #require(stores.endurance.swimPace.value?.pace)
        #expect(near(pace, 97, 0.01))
        #expect(stores.endurance.strokes(PreviewScene.workout, .free)?.lengths == 40)
        #expect(stores.endurance.sendOff(reps: 10, distance: 100, rest: 15) != nil)
    }

    @Test("A 70.3 has every part of race day")
    func half() async throws {
        let stores = await stores(.halfTriathlon)
        let race = try #require(stores.endurance.nextRace?.race)
        #expect(stores.endurance.budget(for: race) != nil && stores.endurance.fuel(for: race)?.legs.isEmpty == false)
        #expect(stores.endurance.checklist(for: race).items.isEmpty == false)
        #expect(stores.endurance.bricks.count == 1 && stores.endurance.gear.count == 1)
        #expect(stores.endurance.phase == .peak || stores.endurance.phase == .taper || stores.endurance.phase == .build)
    }

    @Test("Food has what is left today, a template and an expenditure")
    func food() async {
        let stores = await stores(.food)
        #expect(stores.fuel.remaining != nil && stores.fuel.templates.count == 1)
        #expect(stores.fuel.expenditure.value != nil)
        #expect(stores.fuel.total(.water) == 500 && stores.fuel.caffeine(at: noon) != nil)
    }

    @Test("A friend shares two things and hasn't answered about a third")
    func friendScope() async throws {
        let stores = await stores(.friendScope)
        let friend = try #require(stores.sharing.friend)
        #expect(friend.person == PreviewScene.friend)
        #expect(stores.sharing.status(of: .recoverySummary, from: PreviewScene.friend) == .pending)
        #expect(!stores.sharing.scope.allows(.recoverySummary) && stores.sharing.scope.allows(.sleepSummary))
    }

    @Test("Studio starts from a template that has its numbers")
    func studio() async throws {
        let stores = await stores(.studio)
        let project = try #require(stores.studio.projects.first)
        #expect(!project.layers.isEmpty && !stores.studio.values(for: PreviewScene.workout).isEmpty)
    }

    @Test("Day one asks for access and has no invented number")
    func dayOne() async {
        let stores = await stores(.dayOne)
        #expect(stores.recovery.score.value == nil && stores.history.current.workouts.isEmpty)
        #expect(stores.recovery.score == .permissionDenied(.health) || stores.recovery.score == .empty)
        #expect(stores.fuel.expenditure.value == nil && stores.endurance.paces == nil)
    }

    @Test("A night without a measurement isn't a night of zero hours")
    func missingSleep() async {
        let stores = await stores(.missingSleep)
        #expect(!stores.recovery.nights.contains { chicago.isDate($0.day, inSameDayAs: noon) })
        #expect(stores.recovery.sleep.value?.missingNights ?? 0 >= 1)
    }

    @Test("Offline shows yesterday's data and the new session, which waits")
    func offlineGym() async {
        let stores = await stores(.offlineGym)
        #expect(stores.sync.waiting > 0 && stores.sync.isOffline)
        #expect(stores.history.current.workouts.contains { $0.startedAt == noon.addingTimeInterval(-3_600) })
    }

    @Test("Every state has a sample")
    func states() {
        #expect(ViewState.previews(1).count == 12)
    }
}
