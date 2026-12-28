import Foundation
import Testing
@testable import Atlas

@Suite struct PlateTests {
    private let bar = BarKind.common[0], kiloBar = BarKind.common[1]

    @Test func `Common loads use the plates a lifter would pick`() {
        #expect(PlateLoad.solve(225, in: .lb, bar: bar, rack: .poundGym)?.plates == [45, 45])
        #expect(PlateLoad.solve(185, in: .lb, bar: bar, rack: .poundGym)?.plates == [45, 25])
        #expect(PlateLoad.solve(102.5, in: .kg, bar: kiloBar, rack: .kiloGym)?.plates == [25, 15, 1.25])
        #expect(PlateLoad.solve(45, in: .lb, bar: bar, rack: .poundGym)?.plates == [])
        #expect(PlateLoad.solve(40, in: .lb, bar: bar, rack: .poundGym) == nil)
    }

    @Test func `A home gym uses only what it owns`() {
        let home = PlateRack(unit: .lb, plates: [45: 2, 25: 2, 10: 4, 5: 1])
        let exact = PlateLoad.solve(195, in: .lb, bar: bar, rack: home)
        #expect(exact?.isExact == false && exact?.total == 185 && exact?.difference == -10)
        // The single 5 can't go on both sides.
        #expect(PlateLoad.solve(205, in: .lb, bar: bar, rack: home)?.plates == [45, 25, 10])
        #expect(PlateLoad.solve(55, in: .lb, bar: bar, rack: home)?.isExact == false)
        // Choosing the biggest plate first would fail here.
        let odd = PlateRack(unit: .kg, plates: [25: 2, 20: 4])
        #expect(PlateLoad.solve(100, in: .kg, bar: kiloBar, rack: odd)?.plates == [20, 20])
    }

    @Test func `More weight than the gym has gives the closest load`() {
        let home = PlateRack(unit: .lb, plates: [45: 2])
        let load = PlateLoad.solve(315, in: .lb, bar: bar, rack: home)
        #expect(load?.total == 135 && load?.difference == -180)
    }

    @Test func `Kilograms on pound plates report the difference`() {
        let load = PlateLoad.solve(100, in: .kg, bar: bar, rack: .poundGym)
        #expect(load?.total == 220 && near(load?.difference, -0.46, 0.01))
        #expect(near(PlateLoad.solve(100, in: .kg, bar: kiloBar, rack: .poundGym).map { Units.kg(pounds: $0.total) }, 100, 1.2))
    }

    @Test func `The next set says what to add on each side`() {
        let change = PlateLoad.change(from: [45, 25], to: [45, 25, 10])
        #expect(change.add == [10] && change.remove.isEmpty)
        // 45 and 25 to 45, 45: the 25 comes off first.
        #expect(PlateLoad.change(from: [45, 25, 5], to: [45, 45]) == .init(remove: [5, 25], add: [45]))
        // 205 can be built on 185 without touching the 25.
        #expect(PlateLoad.solve(205, in: .lb, bar: bar, rack: .poundGym, current: [45, 25])?.plates == [45, 25, 10])
        #expect(PlateLoad.change(from: [45], to: [45]).isEmpty)
    }

    @Test func `One-sided machines and tapped plates add up`() {
        let sled = BarKind(name: "Machine", weight: 0, unit: .lb)
        #expect(PlateLoad.solve(90, in: .lb, bar: sled, rack: .poundGym, sides: 1)?.plates == [45, 45])
        #expect(PlateLoad.total(of: [45, 25, 10], unit: .lb, bar: bar) == 205)
        #expect(near(PlateLoad.total(of: [20], unit: .kg, bar: bar, sides: 2), 60.41, 0.01))
    }

    @Test func `A warm-up climbs and lists each change`() {
        let ramp = WarmupRamp.build(for: 225, in: .lb, bar: bar, rack: .poundGym)!
        #expect(ramp.steps.map(\.weight) == [45, 110, 155, 190])
        #expect(ramp.steps.map(\.reps) == [10, 5, 3, 1])
        // Following the changes from an empty bar ends at the working weight.
        var stack: [Double] = []
        for change in ramp.steps.map(\.change) + [ramp.final] { stack = Array(stack.dropLast(change.remove.count)) + change.add }
        #expect(PlateLoad.total(of: stack, unit: .lb, bar: bar) == 225)
        #expect(WarmupRamp.build(for: 45, in: .lb, bar: bar, rack: .poundGym)?.steps.isEmpty == true)
    }

    @Test func `A large rack is solved at once`() {
        let big = PlateRack(unit: .kg, plates: [25: 40, 20: 40, 15: 40, 10: 40, 5: 40, 2.5: 40, 1.25: 40, 0.5: 40, 0.25: 40])
        let start = ContinuousClock.now
        #expect(PlateLoad.solve(487.5, in: .kg, bar: kiloBar, rack: big)?.isExact == true)
        #expect(ContinuousClock.now - start < .seconds(1))
    }
}

@Suite struct StrengthEngineTests {
    private let lift = UUID(), day = at(2026, 11, 2)
    private func set(_ workout: UUID, _ date: Date, _ kg: Double, _ reps: Int, rir: Double? = nil, kind: SetKind = .normal) -> StrengthSet {
        StrengthSet(workout: workout, exercise: lift, date: date, kg: kg, reps: reps, rir: rir, kind: kind)
    }
    private func session(_ kg: Double, _ reps: [Int], rir: Double? = nil) -> [StrengthSet] { let id = UUID(); return reps.map { set(id, day, kg, $0, rir: rir) } }

    @Test func `Both formulas match their definitions`() {
        #expect(near(OneRepMax.epley.estimate(kg: 100, reps: 10)?.kg, 133.33, 0.01))
        #expect(near(OneRepMax.brzycki.estimate(kg: 100, reps: 10)?.kg, 133.33, 0.01))
        #expect(OneRepMax.epley.estimate(kg: 100, reps: 1)?.kg == 100)
        #expect(OneRepMax.epley.estimate(kg: 100, reps: 20) == nil)
        #expect(near(OneRepMax.epley.estimate(kg: 100, reps: 4, rir: 2)?.kg, 120, 0.01))
        #expect(near(OneRepMax.brzycki.weight(max: 100, reps: 10), 75, 0.01))
        #expect(OneRepMax.epley.estimate(set(UUID(), day, 100, 5, kind: .drop)) == nil)
    }

    @Test func `DOTS matches its published formula`() {
        // 500 divided by the published polynomial at 100 kg, by hand: 812.327.
        #expect(near(RelativeStrength.dots(totalKg: 600, bodyweightKg: 100, female: false), 369.31, 0.05))
        #expect(RelativeStrength.dots(totalKg: 400, bodyweightKg: 150, female: true) == RelativeStrength.dots(totalKg: 400, bodyweightKg: 190, female: true))
        #expect(RelativeStrength.dots(totalKg: 0, bodyweightKg: 80, female: true) == nil)
    }

    @Test func `Reps go up first and then weight`() {
        let goal = Progression.Goal(reps: 6...10, rir: 2, step: 2.5)
        #expect(Progression.next(after: [session(100, [10, 10, 10], rir: 2)], goal: goal)?.kg == 102.5)
        let more = Progression.next(after: [session(100, [8, 8, 7], rir: 2)], goal: goal)
        #expect(more?.action == .addReps && more?.kg == 100 && more?.reps == 8...10)
        // At the limit of every set the weight stays.
        #expect(Progression.next(after: [session(100, [10, 10], rir: 0)], goal: goal)?.action == .addReps)
        #expect(Progression.next(after: [session(100, [7, 7], rir: 5)], goal: goal)?.reason == .easierThanPlanned)
    }

    @Test func `Misses hold once and reduce the second time`() {
        #expect(Progression.next(after: [session(100, [5, 4]), session(97.5, [10])])?.action == .hold)
        let twice = Progression.next(after: [session(100, [5, 4]), session(100, [5, 5])])
        #expect(twice?.action == .reduce && twice?.kg == 95)
        #expect(Progression.next(after: [session(100, [10, 10], rir: 3)], recovery: .easy)?.action == .hold)
        #expect(Progression.next(after: [session(100, [8])], plateau: true)?.kg == 90)
        #expect(Progression.next(after: []) == nil)
    }

    @Test func `Records name what they beat`() {
        let a = UUID(), b = UUID(), c = UUID()
        let log = StrengthLog([set(a, day, 100, 5), set(b, day.days(7), 100, 7), set(c, day.days(14), 105, 5), set(c, day.days(14), 150, 1, kind: .warmup)])
        let records = log.records[lift]!
        #expect(!records.contains { $0.workout == a })
        #expect(records.first { $0.kind == .reps && $0.workout == b }.map { $0.value == 7 && $0.previous == 5 && $0.kg == 100 } == true)
        #expect(records.first { $0.kind == .weight }.map { $0.value == 105 && $0.previous == 100 } == true)
        #expect(records.contains { $0.kind == .volume && $0.workout == b && $0.value == 700 })
    }

    @Test func `Editing or deleting a workout corrects everything after it`() {
        let ids = (0..<6).map { _ in UUID() }
        var sets = ids.enumerated().flatMap { index, id in [set(id, day.days(index * 3), 100 + Double(index) * 2.5, 6), set(id, day.days(index * 3), 90, 8)] }
        var log = StrengthLog(sets)
        // A typo made the second session look like 1,000 kg.
        sets[2].kg = 1_000
        log.update([lift], with: sets)
        #expect(log.records[lift]!.last { $0.kind == .weight }?.value == 1_000)
        sets[2].kg = 102.5
        log.update([lift], with: sets)
        #expect(log == StrengthLog(sets))
        sets.removeAll { $0.workout == ids[5] }
        log.update([lift], with: sets)
        #expect(log == StrengthLog(sets) && log.points[lift]?.count == 5)
        log.update([lift], with: [])
        #expect(log.points[lift] == nil && log.records[lift] == nil)
    }

    @Test func `A plateau needs time and asks for rest only with tiredness`() {
        func points(_ values: [Double]) -> [StrengthPoint] {
            values.enumerated().map { StrengthPoint(id: UUID(), date: day.days($0.offset * 7), topKg: 100, topReps: 5, oneRepMax: $0.element, volume: 1, confidence: .high) }
        }
        #expect(Plateau.find(points([110, 118, 117, 116, 118]), tiredDays: 0, soreDays: 0, calendar: chicago)?.suggestsDeload == false)
        #expect(Plateau.find(points([110, 118, 117, 116, 118]), tiredDays: 4, soreDays: 0, calendar: chicago)?.suggestsDeload == true)
        #expect(Plateau.find(points([110, 112, 114, 117, 121]), tiredDays: 5, soreDays: 5, calendar: chicago) == nil)
        #expect(Plateau.find(points([110, 110]), tiredDays: 5, soreDays: 5, calendar: chicago) == nil)
    }

    @Test func `Muscle sets count helpers as half`() {
        let bench = Movement(name: "Barbell Bench Press", muscle: "chest", category: "barbell")
        #expect(bench.pattern == .horizontalPush && bench.primary == "chest" && bench.secondary == ["triceps", "shoulders"])
        let sets = (0..<4).map { _ in set(UUID(), day, 100, 8) } + [set(UUID(), day, 60, 8, kind: .warmup)]
        let week = MuscleWeek.all(sets, movements: [lift: bench], now: day.addingTimeInterval(3_600), calendar: chicago)
        #expect(week.first { $0.muscle == "chest" }?.sets == 4)
        #expect(week.first { $0.muscle == "triceps" }?.sets == 2)
        #expect(week.first { $0.muscle == "chest" }!.rested < week.first { $0.muscle == "triceps" }!.rested)
        #expect(MuscleWeek.all(sets, movements: [lift: bench], now: day.days(4), calendar: chicago).allSatisfy { $0.rested == 100 })
    }
}

@Suite struct GymTests {
    private func movement(_ name: String, _ muscle: String, _ category: String) -> SwapCandidate {
        SwapCandidate(id: UUID(), name: name, movement: Movement(name: name, muscle: muscle, category: category))
    }

    @Test func `Swaps keep the movement and fit the gym`() {
        let bench = movement("Barbell Bench Press", "chest", "barbell")
        let library = [bench, movement("Dumbbell Bench Press", "chest", "dumbbell"), movement("Push-Up", "chest", "bodyweight"), movement("Leg Press", "quads", "machine"), movement("Machine Chest Press", "chest", "machine")]
        let travel = GymProfile.preset(.travel, name: "Hotel", unit: .lb)
        #expect(Swaps.options(for: bench, in: library, gym: travel).map(\.name) == ["Dumbbell Bench Press", "Push-Up"])
        #expect(Swaps.options(for: bench, in: library, gym: travel, known: [library[2].id: 9]).first?.name == "Push-Up")
        #expect(!travel.allows(bench.movement))
    }

    @Test(arguments: [("Romanian Deadlift", "hamstrings", MovementPattern.hinge), ("Lat Pulldown", "back", .verticalPull), ("Seated Cable Row", "back", .horizontalPull),
                      ("Leg Curl", "hamstrings", .kneeCurl), ("Bulgarian Split Squat", "quads", .lunge), ("Triceps Pushdown", "triceps", .elbowExtension),
                      ("Overhead Press", "shoulders", .verticalPush), ("Hammer Curl", "biceps", .elbowCurl), ("Plank", "core", .core), ("Close Grip Bench Press", "triceps", .horizontalPush)])
    func `Names give the movement`(name: String, muscle: String, pattern: MovementPattern) {
        #expect(Movement(name: name, muscle: muscle, category: "barbell").pattern == pattern)
    }

    @Test func `Deadlifts load the grip and presses don't`() {
        #expect(Movement(name: "Deadlift", muscle: "back", category: "barbell").regions == [.legs, .core, .grip])
        #expect(!Movement(name: "Bench Press", muscle: "chest", category: "barbell").regions.contains(.grip))
    }

    @Test func `A spoken set becomes a draft`() {
        let set = SetPhrase("185 for 6 at RPE 8", defaultUnit: .lb)
        #expect(set?.weight == 185 && set?.reps == 6 && set?.rir == 2 && set?.unit == .lb && set?.sets == 1)
        let kilos = SetPhrase("3x5 at 100 kg", defaultUnit: .lb)
        #expect(kilos?.sets == 3 && kilos?.reps == 5 && kilos?.weight == 100 && kilos?.unit == .kg)
        #expect(SetPhrase("100x5", defaultUnit: .kg)?.weight == 100)
        #expect(SetPhrase("bodyweight for 12", defaultUnit: .kg).map { $0.weight == nil && $0.reps == 12 } == true)
        #expect(SetPhrase("22,5 kilos 8 reps with 2 in the tank", defaultUnit: .lb).map { $0.weight == 22.5 && $0.rir == 2 && $0.reps == 8 } == true)
        #expect(SetPhrase("225 x 5 x 3", defaultUnit: .lb)?.sets == 3)
        #expect(SetPhrase("225 x 5 rir 2", defaultUnit: .lb).map { $0.weight == 225 && $0.rir == 2 && $0.reps == 5 } == true)
        #expect(SetPhrase("225 x 5 2 rir", defaultUnit: .lb).map { $0.weight == 225 && $0.rir == 2 && $0.reps == 5 } == true)
    }

    @Test(arguments: ["", "heavy", "185", "185 for 600", "for 6", "185 6 12 9", "100 kg for 5 at RPE 14"])
    func `Unclear phrases give nothing`(phrase: String) { #expect(SetPhrase(phrase, defaultUnit: .lb) == nil) }

    @Test func `Tempo reads four numbers`() {
        #expect(Tempo("3-1-X-0")?.secondsPerRep == 5)
        #expect(Tempo("3-1") == nil && Tempo("3-1-a-0") == nil)
    }

    @Test func `A short session keeps the main lifts`() {
        func item(_ name: String, _ compound: Bool, _ sets: Int, key: Bool = false) -> SessionCompressor.Item {
            .init(id: UUID(), name: name, isCompound: compound, sets: sets, rest: compound ? 150 : 60, isKey: key)
        }
        let all = [item("Curl", false, 4), item("Squat", true, 5), item("Row", true, 4), item("Calf raise", false, 3, key: true)]
        let short = SessionCompressor.fit(all, into: 25)
        #expect(short.minutes <= 25)
        #expect(short.kept.map(\.name).contains("Calf raise") && short.kept.map(\.name).contains("Squat"))
        #expect(short.dropped.map(\.name).contains("Curl"))
        #expect(SessionCompressor.fit(all, into: 500).kept == all)
        #expect(SessionCompressor.fit(all, into: 0).kept.isEmpty)
    }
}
