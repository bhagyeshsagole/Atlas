import Foundation
import Testing
@testable import Atlas

@Suite struct GradeTests {
    /// Rows from the table on Mountain Project.
    @Test(arguments: [("V0", "4"), ("V3", "6A"), ("V6", "7A"), ("V8", "7B"), ("V10", "7C+"), ("V17", "9A")])
    func `Boulder grades convert`(v: String, font: String) {
        #expect(GradeScale.vScale.convert(v, to: .font).contains(font))
        #expect(GradeScale.font.convert(font, to: .vScale) == [v])
    }

    @Test(arguments: [("5.9", "5c", "17"), ("5.10a", "6a", "18"), ("5.11d", "7a", "24"), ("5.12a", "7a+", "25"), ("5.13b", "8a", "29"), ("5.14a", "8b+", "32"), ("5.15d", "9c", "39")])
    func `Route grades convert`(yds: String, french: String, ewbank: String) {
        #expect(GradeScale.yds.convert(yds, to: .french) == [french])
        #expect(GradeScale.yds.convert(yds, to: .ewbank) == [ewbank])
        #expect(GradeScale.french.convert(french, to: .yds).contains(yds))
    }

    @Test func `One grade can cover two and boulders never become routes`() {
        #expect(GradeScale.french.convert("6c", to: .yds) == ["5.11a", "5.11b"])
        #expect(GradeScale.vScale.convert("V5", to: .yds).isEmpty)
        #expect(GradeScale.vScale.convert("purple", to: .font).isEmpty)
        #expect(GradeScale(ClimbingGradeSystem.color) == nil)
        #expect(GradeScale.vScale.level(of: "V10")! > GradeScale.vScale.level(of: "V9")!)
    }

    private func climb(_ grade: String, _ place: ClimbPlace?, _ outcome: ClimbOutcome = .send, tries: Int = 1, scale: GradeScale = .vScale) -> ClimbEntry {
        ClimbEntry(id: UUID(), session: UUID(), date: at(2026, 12, 1), scale: scale, grade: grade, mode: .boulder, place: place, outcome: outcome, attempts: tries)
    }

    @Test func `Gym and rock have separate pyramids`() {
        let climbs = [climb("V6", .indoor), climb("V5", .indoor, .flash), climb("V5", .indoor, tries: 3), climb("V3", .outdoor), climb("V4", .outdoor, .attempt, tries: 9),
                      climb("7A", .indoor, scale: .font), climb("5.12a", .indoor, scale: .yds), climb("V8", nil)]
        let gym = ClimbPyramid(climbs, in: .vScale, place: .indoor), rock = ClimbPyramid(climbs, in: .vScale, place: .outdoor)
        #expect(gym.rows.map(\.grade) == ["V6", "V5"] && gym.rows.map(\.sends) == [2, 2])
        #expect(gym.hardest == "V6" && rock.hardest == "V3" && gym.firstTryShare == 0.25)
        // Old climbs without a place stay visible on their own.
        #expect(ClimbPyramid(climbs, in: .vScale, place: nil).hardest == "V8")
        #expect(gym.gap == "V5")
    }

    @Test func `An empty pyramid has no numbers`() {
        let empty = ClimbPyramid([climb("V9", .indoor, .attempt)], in: .vScale, place: .indoor)
        #expect(empty.rows.isEmpty && empty.hardest == nil && empty.firstTryShare == nil && empty.gap == nil)
    }

    @Test func `A project knows its tries, high point and reset day`() {
        let project = ClimbProject(name: "Blue arete", scale: .vScale, grade: "V7", place: .indoor, resetsOn: at(2026, 12, 25))
        let session = UUID()
        func go(_ day: Int, _ outcome: ClimbOutcome, _ tries: Int, _ high: Int?) -> ClimbEntry {
            ClimbEntry(id: UUID(), session: session, date: at(2026, 12, day), scale: .vScale, grade: "V7", mode: .boulder, place: .indoor, outcome: outcome, attempts: tries, project: project.id, highPoint: high)
        }
        let open = project.progress([go(10, .attempt, 4, 60), go(12, .attempt, 3, 80)], now: at(2026, 12, 20), calendar: chicago)
        #expect(open == .init(sessions: 1, tries: 7, highPoint: 80, lastTried: at(2026, 12, 12), sentOn: nil, daysLeft: 5))
        let sent = project.progress([go(12, .attempt, 3, 80), go(15, .send, 1, nil)], now: at(2026, 12, 20), calendar: chicago)
        #expect(sent.highPoint == 100 && sent.sentOn == at(2026, 12, 15) && sent.daysLeft == nil)
    }
}

@Suite struct IntervalTests {
    private let start = Date(timeIntervalSince1970: 1_000_000)
    private func s(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }

    @Test func `Repeaters have the right phases`() {
        let phases = IntervalPlan.repeaters.phases
        #expect(phases.filter { $0.kind == .work }.count == 36)
        #expect(phases.filter { $0.kind == .setRest }.count == 5)
        // 15 to prepare, 6 sets of 6 × 7 and 5 × 3, and 5 rests of 180.
        let total = phases.map(\.seconds).reduce(0, +)
        #expect(total == 1_257)
        #expect(IntervalPlan(name: "", work: 0, rest: 1, reps: 1, sets: 1, setRest: 0).phases.isEmpty)
    }

    @Test func `Time asleep doesn't make the timer drift`() {
        let clock = IntervalClock(.repeaters, startedAt: start)
        #expect(clock.moment(at: s(0))?.phase.kind == .prepare && clock.moment(at: s(0))?.remaining == 15)
        #expect(clock.moment(at: s(15))?.phase.kind == .work && clock.moment(at: s(15))?.remaining == 7)
        // The phone slept through the first set and wakes in the second one: 15 + 57 + 180 + 8.
        let awake = clock.moment(at: s(260))
        #expect(awake?.phase == .init(kind: .rest, seconds: 3, rep: 2, set: 2) && awake?.remaining == 2)
        #expect(clock.moment(at: s(1_257)) == nil && clock.isFinished(at: s(5_000)))
        // A saved timer continues at the same place.
        let copy = try! JSONDecoder().decode(IntervalClock.self, from: JSONEncoder().encode(clock))
        #expect(copy.moment(at: s(260)) == awake)
    }

    @Test func `A pause moves the end and nothing else`() {
        var clock = IntervalClock(.maxHangs, startedAt: start)
        clock.pause(at: s(20))
        #expect(clock.moment(at: s(500))?.remaining == 5 && clock.moment(at: s(500))?.isPaused == true)
        #expect(clock.moment(at: s(500))?.endsAt == s(505))
        #expect(clock.cues(after: s(500)).isEmpty)
        clock.resume(at: s(500))
        #expect(clock.moment(at: s(500))?.remaining == 5 && clock.moment(at: s(505))?.phase.kind == .rest)
        #expect(clock.worked(at: s(502)) == 7)
    }

    @Test func `Rest can be adjusted and skipped`() {
        var clock = IntervalClock(.maxHangs, startedAt: start)
        // In the rest after the first hang: 15 + 10 + 5.
        clock.adjust(by: 15, at: s(30))
        #expect(clock.moment(at: s(30))?.remaining == 190)
        clock.adjust(by: -15, at: s(30))
        #expect(clock.moment(at: s(30))?.remaining == 175)
        clock.skip(at: s(30))
        #expect(clock.moment(at: s(30))?.phase == .init(kind: .work, seconds: 10, rep: 2, set: 1))
    }

    @Test func `Warnings come before each hang`() {
        let cues = IntervalClock(.maxHangs, startedAt: start).cues(after: start)
        #expect(cues.first.map { $0.date == s(5) && $0.cue == .warning } == true)
        #expect(cues.dropFirst().prefix(4).map(\.cue) == [.count(3), .count(2), .count(1), .start])
        #expect(cues.dropFirst().prefix(4).map(\.date) == [s(12), s(13), s(14), s(15)])
        #expect(cues.last?.cue == .finished && cues.count { $0.cue == .start } == 5)
        #expect(zip(cues, cues.dropFirst()).allSatisfy { $0.date <= $1.date })
        // Three seconds of rest are too short for a warning.
        #expect(!IntervalClock(.repeaters, startedAt: start).cues(after: s(15)).prefix(10).contains { $0.cue == .warning })
        #expect(IntervalClock(.maxHangs, startedAt: start).cues(after: s(13.5)).first?.cue == .count(1))
    }

    @Test func `Hangs compare with body weight`() {
        let hang = HangSet(date: start, grip: .halfCrimp, edge: 20, addedKg: 14, seconds: 10, reps: 5)
        #expect(near(hang.share(bodyweight: 70), 1.2, 0.0001))
        #expect(hang.share(bodyweight: nil) == nil && hang.share(bodyweight: 0) == nil)
    }

    @Test func `One tap logs a try and starts the rest`() {
        var counter = BurnCounter()
        #expect(counter.rest(at: start) == nil && counter.isRested(at: start))
        counter.log(.attempt, at: start)
        #expect(counter.rest(at: s(100)) == 100 && !counter.isRested(at: s(100)) && counter.isRested(at: s(240)))
        counter.log(.send, at: s(300))
        #expect(counter.isRested(at: s(420)))
        counter.undo()
        #expect(counter.burns.count == 1)
    }

    @Test func `Sore fingers ask for rest`() {
        func check(_ back: Double, fingers: Int?, skin: Int? = nil) -> HandCheck { HandCheck(date: s(-back * 86_400), skin: skin, fingers: fingers) }
        #expect(HandCheck.advice([check(0, fingers: 4)], now: start) == .restFingers)
        #expect(HandCheck.advice([check(3, fingers: 1), check(0, fingers: 3)], now: start) == .restFingers)
        #expect(HandCheck.advice([check(0, fingers: 3)], now: start) == .easierGrips)
        #expect(HandCheck.advice([check(0, fingers: 1, skin: 5)], now: start) == .easierGrips)
        #expect(HandCheck.advice([check(0, fingers: 1)], now: start) == .fine)
        #expect(HandCheck.advice([check(9, fingers: 5)], now: start) == nil)
    }
}

@Suite struct ConditionsTests {
    private let now = Date(timeIntervalSince1970: 1_797_760_800)

    /// One hour per entry, newest last. The last one started 20 minutes ago.
    private func hours(_ rain: [Double]) -> [CragHour] {
        rain.enumerated().map { CragHour(date: now.addingTimeInterval(-1_200 - Double(rain.count - 1 - $0) * 3_600), celsius: 8, humidity: 40, windKph: 5, rainMm: $1) }
    }
    private func reading(_ rain: [Double]) -> CragConditions? {
        CragConditions(place: "Red Rock", found: "Red Rock Canyon", date: now, hours: hours(rain), credit: nil)
    }

    @Test func `A reading uses the hour that holds the time`() throws {
        let later = CragHour(date: now.addingTimeInterval(2_400), celsius: 30, humidity: 90, windKph: 50, rainMm: 9)
        let reading = try #require(CragConditions(place: "Red Rock", found: nil, date: now, hours: hours([0, 0]) + [later], credit: nil))
        #expect(reading.celsius == 8 && reading.humidity == 40 && reading.windKph == 5 && !reading.isManual)
        #expect(CragConditions(place: "Red Rock", found: nil, date: now, hours: [later], credit: nil) == nil)
        #expect(CragConditions(place: "Red Rock", found: nil, date: now, hours: [], credit: nil) == nil)
    }

    @Test func `Rain counts for a day, and dry needs every hour`() {
        let dry = Array(repeating: 0.0, count: 24)
        #expect(reading(dry)?.rainedWithinADay == false)
        #expect(reading(dry.dropLast() + [0.1])?.rainedWithinADay == false)
        #expect(reading([1] + dry.dropFirst())?.rainedWithinADay == true)
        #expect(reading([1, 0] + dry)?.rainedWithinADay == false)
        #expect(reading([0, 0, 0])?.rainedWithinADay == nil)
        #expect(reading([0, 2, 0])?.rainedWithinADay == true)
    }

    @Test func `A note never holds the provider's numbers`() {
        var reading = reading(Array(repeating: 0, count: 24))
        reading?.friction = .good
        #expect(reading?.note == CragConditions(date: now, place: "Red Rock", friction: .good))
        let typed = CragConditions(date: now, place: "Red Rock", celsius: 12, friction: .fair)
        #expect(typed.note == typed)
    }
}
