import Foundation
import Testing
@testable import Atlas

/// The same numbers on every run.
struct Dice: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func normal() -> Double { (-2 * log(Double.random(in: 1e-12..<1, using: &self))).squareRoot() * cos(2 * .pi * Double.random(in: 0..<1, using: &self)) }
}

@Suite struct MuscleMarkTests {
    private let bench = UUID(uuidString: "00000000-0000-4000-8000-0000000000f1")!, press = UUID(uuidString: "00000000-0000-4000-8000-0000000000f2")!
    private let now = at(2026, 12, 14, 12)
    private var movements: [UUID: Movement] {
        [bench: Movement(name: "Bench Press", muscle: "chest", category: "compound"), press: Movement(name: "Overhead Press", muscle: "shoulders", category: "compound")]
    }

    private func sets(_ lift: UUID, _ sessions: [(daysAgo: Double, kg: Double)], reps: Int = 5) -> [StrengthSet] {
        sessions.flatMap { session in
            let workout = UUID(), date = now.addingTimeInterval(-session.daysAgo * 86_400)
            return (0..<3).map { _ in StrengthSet(id: UUID(), workout: workout, exercise: lift, date: date, kg: session.kg, reps: reps) }
        }
    }

    private func marks(_ sets: [StrengthSet]) -> [String: MuscleMark] {
        Dictionary(uniqueKeysWithValues: MuscleMark.all(StrengthLog(sets), sets: sets, movements: movements, names: [bench: "Bench Press", press: "Overhead Press"], now: now, calendar: chicago).map { ($0.muscle, $0) })
    }

    /// Two sessions a week with a steady gain and the noise of a normal body.
    private func share(gain: Double, weeks: Int, noise: Double = 0.042, spells: Double = 0, runs: Int = 1_500, seed: UInt64) -> (up: Double, down: Double) {
        var dice = Dice(state: seed), up = 0, down = 0
        for _ in 0..<runs {
            var last = noise * dice.normal()
            let points = (0...(weeks * 2)).map { index -> (week: Double, kg: Double) in
                if index > 0 { last = spells * last + (1 - spells * spells).squareRoot() * noise * dice.normal() }
                return (Double(index) / 2, 100 * exp(gain * Double(index) / 2 + last))
            }
            guard let fit = StrengthFit(points), let range = StrengthFit.together([(fit, 1)])?.range else { continue }
            if range.lowerBound > 0 { up += 1 }
            if range.upperBound < 0 { down += 1 }
        }
        return (Double(up) / Double(runs), Double(down) / Double(runs))
    }

    @Test func `Flat strength is called a trend in at most one of ten cases`() {
        for (index, weeks) in [8, 12, 16].enumerated() {
            let flat = share(gain: 0, weeks: weeks, seed: UInt64(index + 1))
            #expect(flat.up < 0.06 && flat.down < 0.06, "\(weeks) weeks: \(flat)")
        }
        // Good and bad days that come in spells look like a trend, and the correction keeps that rare.
        let spells = share(gain: 0, weeks: 12, spells: 0.3, seed: 9)
        #expect(spells.up < 0.09 && spells.down < 0.09, "\(spells)")
    }

    @Test func `A real gain of 1% a week shows in most cases after eight weeks and in few after four`() {
        let early = share(gain: 0.01, weeks: 4, seed: 11), later = share(gain: 0.01, weeks: 8, seed: 12), long = share(gain: 0.005, weeks: 16, seed: 13)
        #expect(early.up < 0.3 && early.down < 0.02, "\(early)")
        #expect((0.6...0.8).contains(later.up) && later.down < 0.01, "\(later)")
        #expect(long.up > 0.85, "\(long)")
    }

    @Test func `The point of the t distribution agrees with the printed table`() {
        for (freedom, value) in [(1.0, 6.314), (2, 2.920), (3, 2.353), (5, 2.015), (8, 1.860), (10, 1.812), (20, 1.725), (30, 1.697)] { #expect(near(StudentT.point95(freedom), value, value * 0.013)) }
    }

    @Test func `The states follow the number of sessions and the weeks`() {
        #expect(marks([]).isEmpty)
        #expect(marks(sets(bench, [(7, 80)]))["chest"]?.state == .learning(sessionsLeft: 2))
        #expect(marks(sets(bench, [(14, 80), (7, 80), (2, 82.5)]))["chest"]?.state == .startingMark)
        // Ten sessions in five weeks are too few weeks.
        let quick = marks(sets(bench, (0..<10).map { (Double($0) * 3.5 + 1, 90 - Double($0)) }))["chest"]
        #expect(quick?.state == .startingMark && quick?.percent == nil && quick?.change == nil)
        // A long set says too little about a maximum.
        #expect(marks(sets(bench, (0..<20).map { (Double($0) * 4 + 1, 60) }, reps: 15))["chest"]?.state == .learning(sessionsLeft: 3))
    }

    @Test func `A steady gain is stronger, a steady loss weaker, and a mix too close to call`() throws {
        let wobble = [0.0, 1.5, -1, 0.5, -1.5, 1]
        func run(_ change: Double) -> [(daysAgo: Double, kg: Double)] { (0..<24).map { (Double($0) * 4 + 1, 80 - change * Double($0) + wobble[$0 % 6]) } }
        let up = try #require(marks(sets(bench, run(0.5)))["chest"]), down = try #require(marks(sets(bench, run(-0.5)))["chest"]), flat = try #require(marks(sets(bench, run(0)))["chest"])
        #expect(up.state == .stronger && down.state == .weaker && flat.state == .tooClose)
        // From 68.5 to 80 in thirteen weeks.
        #expect(near(up.percent, 0.168, 0.03) && (up.change?.low ?? 0) > 0 && (up.change?.low ?? 1) < up.percent! && (up.change?.high ?? 0) > up.percent!)
        #expect((flat.change?.low ?? 0) < 0 && (flat.change?.high ?? 0) > 0)
        #expect(up.lifts.first?.name == "Bench Press" && up.lifts.first?.sessions == 24 && near(up.lifts.first?.change, up.percent!, 0.001))
    }

    @Test func `A supporting muscle counts half, and the lift with more sets counts more`() throws {
        let presses: [(daysAgo: Double, kg: Double)] = (0..<10).map { (Double($0) * 8 + 2, 40 + 0.1 * Double($0)) }
        let benches: [(daysAgo: Double, kg: Double)] = (0..<20).map { (Double($0) * 4 + 1, 80 - 0.5 * Double($0)) }
        let both = sets(bench, benches) + sets(press, presses), marks = marks(both)
        let shoulders = try #require(marks["shoulders"]), chest = try #require(marks["chest"])
        // Two sessions of bench press this week with three sets each, and one of overhead press.
        #expect(chest.hardSets == 7.5 && shoulders.hardSets == 6)
        // Sixty sets of bench press count 60 for the chest, and thirty of overhead press count 15.
        #expect(chest.lifts.map(\.exercise) == [bench, press])
        let gain = try #require(chest.percent), bench = try #require(chest.lifts.first?.change), press = try #require(chest.lifts.last?.change)
        #expect(press < 0 && gain < bench && gain > (bench + press) / 2)
        #expect((0...1).contains(shoulders.rested) && chest.rested < 1)
        #expect(MuscleMark.all(StrengthLog(both), sets: both, movements: movements, names: [:], now: now.days(30), calendar: chicago).allSatisfy { $0.hardSets == 0 && $0.rested == 1 })
    }

    @Test func `Equal weights every time don't look more exact than a body is`() {
        // The same weight for weeks and one step up at the end.
        let steps = marks(sets(bench, (0..<12).map { (Double($0) * 6 + 1, $0 == 0 ? 82.5 : 80) }))["chest"]
        #expect(steps?.state == .tooClose)
    }
}
