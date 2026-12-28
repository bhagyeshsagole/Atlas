import Foundation
import Testing
@testable import Atlas

@Suite struct ThenAndNowTests {
    private let bench = UUID(uuidString: "00000000-0000-4000-8000-0000000000f1")!, curl = UUID(uuidString: "00000000-0000-4000-8000-0000000000f2")!, once = UUID(uuidString: "00000000-0000-4000-8000-0000000000f3")!
    private let now = at(2026, 12, 14, 12)

    private func sets(_ lift: UUID, _ sessions: [(daysAgo: Double, kg: Double)], reps: Int = 5) -> [StrengthSet] {
        sessions.map { StrengthSet(id: UUID(), workout: UUID(), exercise: lift, date: now.addingTimeInterval(-$0.daysAgo * 86_400), kg: $0.kg, reps: reps) }
    }

    private func all(_ sets: [StrengthSet]) -> [ThenAndNow] {
        ThenAndNow.all(StrengthLog(sets), names: [bench: "Bench Press", curl: "Hammer Curl", once: "Squat"], now: now, calendar: chicago)
    }

    @Test func `A lift goes from its first session to the best of the last four weeks`() throws {
        let found = all(sets(bench, [(90, 60), (40, 85), (20, 80), (3, 75)]))
        let lift = try #require(found.first)
        let max = OneRepMax.epley.estimate(kg: 80, reps: 5)
        #expect(found.count == 1 && lift.sessions == 4)
        #expect(chicago.isDate(lift.first.date, inSameDayAs: now.addingTimeInterval(-90 * 86_400)) && chicago.isDate(lift.now.date, inSameDayAs: now.addingTimeInterval(-20 * 86_400)))
        #expect(abs(lift.now.kg - (max?.kg ?? 0)) < 0.01 && lift.gained > 0)
    }

    @Test func `After a break the last session counts, also when it was weaker`() throws {
        let lift = try #require(all(sets(bench, [(200, 80), (100, 70)])).first)
        #expect(lift.gained < 0 && chicago.isDate(lift.now.date, inSameDayAs: now.addingTimeInterval(-100 * 86_400)))
    }

    @Test func `One day alone shows nothing, and the big lifts come first`() {
        let found = all(sets(curl, [(30, 14), (20, 14), (10, 16)]) + sets(bench, [(30, 60), (2, 65)]) + sets(once, [(1, 100)]))
        #expect(found.map(\.name) == ["Bench Press", "Hammer Curl"])
    }

    @Test func `Sets of many reps say nothing about a maximum`() {
        #expect(all(sets(bench, [(30, 40), (2, 45)], reps: 25)).isEmpty)
    }
}
