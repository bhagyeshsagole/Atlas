import Foundation
import Testing
@testable import Atlas

@MainActor
@Suite struct PreferenceStoreTests {
    @Test func `The colors follow the sex, also on a new phone and at the next start`() async {
        let rig = Rig(), phone = rig.stores()
        #expect(phone.preferences.colors == .oceanCoral)
        phone.preferences.change { $0.sex = .female }
        #expect(phone.preferences.colors == .duskGold && PreferenceStore.lastColors(in: rig.defaults) == .duskGold)
        await phone.sync.settle()

        let settings = UserDefaults(suiteName: UUID().uuidString)!, clock = rig.clock
        let next = AthleteStores(account: me, backend: rig.backend, health: MemoryHealth(), directory: .temporaryDirectory.appending(path: UUID().uuidString), defaults: settings, calendar: chicago, now: { clock.now })
        await next.refresh()
        #expect(next.preferences.colors == .duskGold && !next.preferences.asksAboutPerson)
        #expect(PreferenceStore.lastColors(in: settings) == .duskGold)
        #expect(next.glance()?.colors == "duskGold")
        next.preferences.change { $0.sex = .male }
        #expect(next.preferences.colors == .oceanCoral)
        #expect([Sex.female, .male, .other, nil].map(ColorSet.assigned(to:)) == [.duskGold, .oceanCoral, .oceanCoral, .oceanCoral])
    }

    @Test func `Apple Health fills what is open and never replaces an answer`() async {
        let rig = Rig()
        func stores(_ facts: PersonFacts) -> AthleteStores {
            var health = MemoryHealth()
            health.facts = facts
            let clock = rig.clock
            return AthleteStores(account: me, backend: rig.backend, health: health, directory: .temporaryDirectory.appending(path: UUID().uuidString), defaults: UserDefaults(suiteName: UUID().uuidString)!, calendar: chicago, now: { clock.now })
        }
        let phone = stores(PersonFacts(sex: .female, birthYear: 2001, heightCm: 168))
        phone.preferences.change { $0.birthYear = 1999 }
        await phone.refresh()
        let choice = phone.preferences.current
        #expect(choice.sex == .female && choice.birthYear == 1999 && choice.heightCm == 168 && phone.preferences.colors == .duskGold)
        await phone.sync.settle()

        // Health without an answer changes nothing, and neither does another answer there.
        let revision = phone.records.revision
        await phone.preferences.fillFromHealth()
        #expect(phone.records.revision == revision)
        let other = stores(PersonFacts(sex: .male, birthYear: 1980, heightCm: 190))
        await other.refresh()
        #expect(other.preferences.current == choice)
    }

    @Test func `One change keeps the other choices, and nothing is sent without a change`() async {
        let rig = Rig(), stores = rig.stores()
        stores.preferences.change { $0.tracksFood = false }
        stores.preferences.change { $0.hidesGoal = true }
        stores.preferences.change { $0.sex = .other }
        let current = stores.preferences.current, revision = stores.records.revision
        #expect(!current.tracksFood && current.hidesGoal && current.sex == .other)
        stores.preferences.change { $0.sex = .other }
        #expect(stores.records.revision == revision)
        await stores.sync.settle()
        #expect(await rig.backend.count("athlete_records") == 1)
    }

    @Test func `Colors that someone picked in an earlier build no longer count, and an unknown answer opens as none`() throws {
        let read = try JSONDecoder().decode(AthletePreferences.self, from: Data(#"{"id":"00000000-0000-4000-8000-000000000001","colors":"duskGold","sex":"new","hidesGoal":true}"#.utf8))
        #expect(read.sex == nil && read.hidesGoal && read.tracksFood)
        #expect(ColorSet.assigned(to: read.sex) == .oceanCoral)
    }

    @Test func `The background follows the person to another phone, stays out until someone picks it, and an unknown one opens as none`() async throws {
        let rig = Rig(), phone = rig.stores()
        #expect(phone.preferences.background == nil && phone.preferences.isKnown)
        phone.preferences.change { $0.sex = .female }
        await phone.sync.settle()
        let saved = try JSONDecoder().decode([String: JSONValue].self, from: JSONEncoder().encode(phone.preferences.current))
        #expect(saved["background"] == nil, "Not chosen is no value")

        phone.preferences.change { $0.background = .obsidian }
        await phone.sync.settle()
        let clock = rig.clock
        let next = AthleteStores(account: me, backend: rig.backend, health: MemoryHealth(), directory: .temporaryDirectory.appending(path: UUID().uuidString), defaults: UserDefaults(suiteName: UUID().uuidString)!, calendar: chicago, now: { clock.now })
        await next.refresh()
        #expect(next.preferences.background == .obsidian && next.preferences.colors == .duskGold)
        #expect(next.glance()?.background == "obsidian", "The widgets follow")

        let id = #""id":"00000000-0000-4000-8000-000000000001""#
        func read(_ rest: String) throws -> AthletePreferences { try JSONDecoder().decode(AthletePreferences.self, from: Data("{\(id)\(rest)}".utf8)) }
        #expect(try read(#","sex":"male""#).background == nil, "A record from before there was a choice")
        let newer = try read(#","background":"plaid","sex":"male","birthYear":1999"#)
        #expect(newer.background == nil && newer.sex == .male && newer.birthYear == 1999)
        #expect(try read(#","background":"rust""#).background == .rust)
    }

    @Test func `A height can be typed in centimeters or in feet and inches`() {
        let us = Locale(identifier: "en_US")
        #expect(["175", "5'9\"", "5’9", "5 ft 9 in", "6'", "5'12"].map { ProfileInput.heightCm($0, locale: us) } == [175, 175.3, 175.3, 175.3, 182.9, nil])
        #expect(ProfileInput.heightCm("7", locale: us) == nil && ProfileInput.birthYear("2001") == 2001 && ProfileInput.birthYear("01") == nil && ProfileInput.birthYear("3000") == nil)
    }

    @Test func `An exercise goal from an older version is still found, and the next save replaces it`() async throws {
        let rig = Rig(), stores = rig.stores(), old = ExerciseGoal(id: squat.id, goal: .init(reps: 8...12), restSeconds: 90)
        let row = AthleteRecords.Row(id: squat.id, kind: "progression_goal", payload: JSONText(data: try RowCoder.encoder.encode(old)), happenedAt: noon.addingTimeInterval(-86_400), editedAt: noon.addingTimeInterval(-86_400))
        try await rig.backend.save(row, in: AthleteRecords.table)
        await stores.records.refresh()
        #expect(stores.strength.plan(for: squat.id).goal == old)
        stores.strength.save(ExerciseGoal(id: squat.id, goal: .init(reps: 3...5)))
        #expect(stores.strength.plan(for: squat.id).goal?.goal.reps == 3...5)
    }
}
