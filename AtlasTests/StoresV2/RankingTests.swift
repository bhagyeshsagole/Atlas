import Foundation
import Testing
@testable import Atlas

@Suite struct LiftRankingTests {
    @Test func `The file in the app has its date and leaves small groups out`() throws {
        let table = try #require(LiftRankings.bundled)
        #expect(table.groups.count > 300 && table.groups.allSatisfy { $0.people >= 200 && $0.kg.count == table.shares.count && $0.kg == $0.kg.sorted() })
        #expect(table.asOf >= DayStamp(at(2026, 12, 1), calendar: chicago) && table.shares == table.shares.sorted())
        #expect(Set(table.groups.map(\.lift)) == Set(BigLift.allCases) && Set(table.groups.map(\.sex)) == [.male, .female])
        // Nobody under 18 is in it.
        #expect(table.groups.allSatisfy { $0.ages[0] >= 18 })
    }

    @Test func `A bench press of 205 pounds is ahead of about 4% of men at 20 to 23 and 182 to 198 pounds`() throws {
        let table = try #require(LiftRankings.bundled), kg = Units.kg(pounds: 205)
        let group = try #require(table.group(.bench, sex: .male, age: 21, bodyweight: 86))
        #expect(group.weight == [82.5, 90] && near(table.ahead(kg, in: group), 0.04, 0.006))
        let rank = try #require(table.rank(.bench, oneRepMax: kg, sex: .male, age: 21, bodyweight: 86, calendar: chicago))
        #expect(rank.ahead.lowerBound < 0.037 && rank.ahead.upperBound > 0.037 && rank.ahead.upperBound < 0.1)
        // The next step is 5%, and it is heavier.
        #expect(rank.next?.share == 0.05 && (rank.next?.kg ?? 0) > kg)
        #expect(rank.crowd.people == group.people && rank.crowd.ages == 20...23)
    }

    @Test func `The ends of the table claim nothing`() throws {
        let table = LiftRankings(asOf: DayStamp(at(2026, 12, 1), calendar: chicago), shares: [1, 5, 50, 99], groups: [.init(sex: .female, ages: [20, 23], weight: [56, 60], lift: .squat, people: 400, kg: [40, 60, 90, 150])])
        let group = table.groups[0]
        #expect(table.ahead(30, in: group) == 0 && table.ahead(40, in: group) == 0.01 && table.ahead(75, in: group) == 0.275 && table.ahead(500, in: group) == 0.99)
        #expect(table.rank(.squat, oneRepMax: 200, sex: .female, age: 22, bodyweight: 58)?.next == nil)
        // The upper edge of a class belongs to it, and the lower one doesn't.
        #expect(table.group(.squat, sex: .female, age: 23, bodyweight: 60) != nil && table.group(.squat, sex: .female, age: 23, bodyweight: 56) == nil)
        #expect(table.group(.squat, sex: .female, age: 24, bodyweight: 58) == nil && table.group(.squat, sex: .male, age: 22, bodyweight: 58) == nil)
    }
}

@MainActor @Suite struct RankingStoreTests {
    @Test func `A ranking asks for what it needs, and then gives a range`() async throws {
        let rig = Rig()
        await seedSquats(rig.backend, weeks: 8)
        let stores = rig.stores()
        await stores.refresh()
        #expect(stores.ranking(.squat) == .needs([.sex, .birthYear, .bodyweight]))
        #expect(stores.ranking(.bench) == .needs([.sex, .birthYear, .bodyweight, .sessions(left: 3)]))
        stores.preferences.change { ($0.sex, $0.birthYear) = (.other, 2003) }
        #expect(stores.ranking(.squat, among: .male) == .needs([.bodyweight]))
        stores.fuel.logWeight(kg: 88)
        guard case .ranked(let rank) = stores.ranking(.squat, among: .male) else { Issue.record("No ranking"); return }
        // 117.5 kilograms for eight.
        #expect(near(rank.oneRepMaxKg, 148.8, 0.1) && rank.crowd.bodyweight == 82.5...90 && rank.ahead.lowerBound < rank.ahead.upperBound && rank.next != nil)
        #expect(stores.ranking(.squat) == .needs([.sex]))
        stores.preferences.change { $0.birthYear = 2010 }
        #expect(stores.ranking(.squat, among: .male) == .needs([.under18]))
    }
}

@MainActor @Suite struct MuscleStoreTests {
    @Test func `Marks come from the log, and a tape measurement stays its own record`() async throws {
        let rig = Rig()
        await seedSquats(rig.backend, weeks: 14)
        let stores = rig.stores()
        await stores.refresh()
        let quads = try #require(stores.strength.marks.value?.first { $0.muscle == "quads" })
        // Two and a half kilograms more each week.
        #expect(quads.state == .stronger && quads.lifts.map(\.name) == ["Back Squat"])
        stores.strength.measure(.thighLeft, cm: 58)
        stores.strength.measure(.thighLeft, cm: 58.5)
        stores.strength.measure(.waist, cm: 900)
        #expect(stores.strength.tape.map(\.cm) == [58.5] && stores.strength.marks.value?.first { $0.muscle == "quads" } == quads)
        stores.strength.remove(stores.strength.tape[0])
        #expect(stores.strength.tape.isEmpty)
    }
}
