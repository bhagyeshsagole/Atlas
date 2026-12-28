import Foundation
import Testing
@testable import Atlas

/// Entries from a sentence or a photo, the pictures of an answer, and the questions to go on with.
@Suite struct AskLogTests {
    private let calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 12))! }
    private var data: AskData { AskData(now: now, calendar: calendar) }
    private let bench = UUID(), squat = UUID()

    private func quick(_ text: String, _ kind: LogKind? = nil) -> AskEntry.What? {
        LogReading.quick(text, kind: kind, exercises: [(bench, "Bench Press"), (squat, "Back Squat")], unit: .kg, miles: false, now: now, calendar: calendar)?.what
    }

    private func read(_ entries: String) throws -> LogReading.Reading { try #require(LogReading.entries(in: #"{"entries": [\#(entries)]}"#, data)) }

    // MARK: - Without the assistant

    @Test func `Short statements are read on the phone`() throws {
        #expect(quick("water 500 ml") == .drink(.water, amount: 500))
        #expect(quick("7 h 30", .sleep) == .night(hours: 7.5) && quick("7:30", .sleep) == .night(hours: 7.5) && quick("8", .sleep) == .night(hours: 8) && quick("6,5", .sleep) == .night(hours: 6.5))
        #expect(quick("81.4 kg", .weight) == .weight(kg: 81.4))
        guard case .workout(let run)? = quick("ran 5 km in 25:00") else { Issue.record("No run"); return }
        #expect(run.discipline == .running && run.meters == 5_000 && run.seconds == 1_500 && run.gap == nil)
        guard case .workout(let lift)? = quick("bench 3x8 at 60 kg") else { Issue.record("No lift"); return }
        #expect(lift.lifts.first?.exercise == bench && lift.lifts.first?.sets.count == 3 && lift.lifts.first?.sets.first?.kg == 60 && lift.gap == .duration)
    }

    @Test(arguments: ["bench 3x8 at 60 kg, squat 5x5 at 100 kg", "2 eggs and toast", "water 500 ml yesterday", "how much water did I drink?", "curl 3x8 at 20 kg", "why am I tired", "25 h"])
    func `Anything longer or unclear isn't guessed on the phone`(_ text: String) { #expect(quick(text) == nil) }

    @Test func `A kind that doesn't fit the words goes to the reader`() {
        #expect(quick("water 500 ml", .food) == nil && quick("30", .sleep) == nil)
    }

    @Test(arguments: [("had 2 eggs and toast", true), ("Slept 7 hours", true), ("bench 3x8 at 60", true), ("Did bench 3x8 at 60, then press 3x6 at 40", true), ("Did I run 5 km last week", false), ("Belt squat 3x5 at 100 kg, 50 min, felt good", true), ("easy 5 km in 25 min", true), ("I want to run 5 km in 25 min", false), ("Is 3x5 enough", false), ("How did I sleep?", false), ("why was my run so slow", false), ("should I train after I slept badly", false), ("my squat", false), ("What’s my protein", false)])
    func `Statements are told apart from questions`(_ text: String, _ isEntry: Bool) { #expect(LogKind.isEntry(text) == isEntry) }

    // MARK: - What the reader sends back

    @Test func `A whole evening becomes entries with their own units`() throws {
        let reading = try read("""
        {"kind": "food", "date": "2026-12-14", "time": "08:15", "meal": "breakfast", "name": "2 eggs", "calories": 143, "protein_g": 12.6, "carbs_g": 0.7, "fat_g": 9.5},
        {"kind": "workout", "date": "2026-12-14", "title": "Leg day", "sport": "lifting", "minutes": 55, "exercises": [{"name": "Back Squat", "muscle": "quads", "sets": [{"count": 5, "reps": 5, "weight": 225, "unit": "lb", "rir": 2}, {"count": 1, "seconds": 60}]}]},
        {"kind": "workout", "date": "2026-12-13", "title": "Easy run", "sport": "running", "distance": 3, "distance_unit": "mi"},
        {"kind": "sleep", "date": "2026-12-14"}
        """)
        #expect(reading.entries.count == 4 && reading.dropped == 0)
        #expect(reading.entries[0].minute == 495 && reading.entries[0].meal == "breakfast")
        guard case .workout(let legs) = reading.entries[1].what, case .workout(let run) = reading.entries[2].what else { Issue.record("No workouts"); return }
        let set = try #require(legs.lifts.first?.sets.first)
        #expect(legs.setCount == 6 && abs((set.kg ?? 0) - 102.06) < 0.01 && set.rir == 2 && legs.lifts[0].sets[5].seconds == 60 && legs.gap == nil)
        // Atlas asks how long the run took. It never fills that in.
        #expect(abs((run.meters ?? 0) - 4_828) < 1 && run.seconds == nil && run.gap == .duration)
        #expect(reading.entries[3].what == .night(hours: nil) && reading.entries[3].isOpen && reading.entries[2].isOpen && !reading.entries[1].isOpen)
    }

    @Test func `Climbs keep their scale and their result`() throws {
        let reading = try read(#"{"kind": "workout", "date": "2026-12-14", "title": "Gym", "sport": "bouldering", "minutes": 90, "climbs": [{"grade": "v4", "count": 3, "outcome": "flash"}, {"grade": "6A", "outcome": "attempt"}, {"grade": "pink"}]}"#)
        guard case .workout(let gym)? = reading.entries.first?.what else { Issue.record("No workout"); return }
        #expect(gym.climbs.map(\.count) == [3, 1] && gym.climbs[0].scale == .vScale && gym.climbs[0].grade == "V4" && gym.climbs[0].outcome == .flash && gym.climbs[1].scale == .font)
    }

    @Test func `Broken parts are dropped and counted, and nonsense is no reading`() throws {
        let reading = try read(#"{"kind": "food", "date": "2026-12-14", "name": "Soup", "calories": -5, "protein_g": 1, "carbs_g": 1, "fat_g": 1}, {"kind": "mystery", "date": "2026-12-14"}, {"kind": "caffeine", "date": "2026-12-14", "amount": 95}"#)
        #expect(reading.entries.map(\.what) == [.drink(.caffeine, amount: 95)] && reading.dropped == 2)
        #expect(LogReading.entries(in: "I can't do that.", data) == nil)
        #expect(LogReading.entries(in: "```json\n{\"entries\": []}\n```", data) == LogReading.Reading())
        // A future day is a mistake.
        #expect(try read(#"{"kind": "caffeine", "date": "2026-12-20", "amount": 95}"#).entries.isEmpty)
    }

    @Test func `A run that nobody can run is asked about`() {
        #expect(AskWorkout(discipline: .running, title: "Run", seconds: 60, meters: 5_000).gap == .tooFast)
        #expect(AskWorkout(discipline: .lifting, title: "Legs").gap == .empty)
        #expect(AskWorkout(discipline: .lifting, title: "Legs", seconds: 3_600, lifts: [.init(name: "Squat", sets: [.init(kg: 100)])]).gap == .reps)
    }

    @Test func `The message names the day, the units and the exercises, and the rules stay the same`() {
        let text = LogReading.message("squats", kind: .workout, exercises: ["Back Squat"], now: now, calendar: calendar, mass: .lb, miles: true)
        #expect(text.contains("Monday, 2026-12-14") && text.contains("weights are in lb and distances in mi") && text.contains("Back Squat") && text.hasSuffix("They wrote:\nsquats"))
        #expect(!LogReading.message("2 eggs", kind: .food, exercises: ["Back Squat"], now: now, calendar: calendar, mass: .kg, miles: false).contains("Back Squat"))
        #expect(!LogReading.instructions.contains("2026"))
    }

    // MARK: - The day and the introduction

    @Test func `Entries show how much of the day they fill`() {
        let shape = DayShape(day: now, corners: [.init(kind: .energy, value: 0.5, amount: 1_000, target: 2_000), .init(kind: .protein, value: 0, amount: 0, target: 150), .init(kind: .training, value: nil)], sentence: .nothingYet, isComplete: false)
        let added = shape.added(by: [AskEntry(what: .food(name: "Rice", kcal: 500, proteinG: 15, carbsG: 100, fatG: 1), day: now), AskEntry(what: .workout(.init(discipline: .running, title: "Run")), day: now), AskEntry(what: .drink(.water, amount: 500), day: now)])
        #expect(added == [.energy: 0.25, .protein: 0.1, .training: 1])
    }

    @Test func `The introduction only asks for what is missing`() {
        #expect(AskIntroStep.needed(hasSports: false, hasGoal: false, knowsPerson: false) == [.sports, .aim, .about, .sending])
        #expect(AskIntroStep.needed(hasSports: true, hasGoal: true, knowsPerson: true) == [.sending])
    }

    // MARK: - Pictures

    private func filled(_ metric: AskMetric, _ days: Int, value: (Int) -> Double) -> AskData {
        var data = data
        data.series[metric] = AskData.Series(days: Dictionary(uniqueKeysWithValues: (0..<days).map { (calendar.date(byAdding: .day, value: -$0, to: calendar.startOfDay(for: now))!, value($0)) }), since: calendar.date(byAdding: .day, value: -days + 1, to: calendar.startOfDay(for: now)))
        return data
    }

    private func fact(_ id: String, _ metric: AskMetric, _ figure: AskFact.Figure, _ value: Double, back: Int, to end: Int = 0) -> AskFact {
        let today = calendar.startOfDay(for: now)
        return AskFact(id: id, subject: .metric(metric), figure: figure, value: AskValue(amount: value, unit: metric.unit), days: DateInterval(start: calendar.date(byAdding: .day, value: -back, to: today)!, end: calendar.date(byAdding: .day, value: -end, to: today)!))
    }

    @Test func `A question about one metric shows its days`() throws {
        let data = filled(.sleep, 60) { $0 % 7 == 0 ? 6 : 8 }
        let pictures = AskPictures.make([fact("f1", .sleep, .mean, 7.7, back: 6)], question: "How did I sleep?", data: data)
        guard case .series(.sleep, let stretches, 0)? = pictures.first?.content else { Issue.record("\(pictures)"); return }
        #expect(pictures.count == 1 && stretches.map(\.points.count) == [14, 8, 6] && stretches[0].points.last?.value == 6 && stretches[0].points.last?.date == calendar.startOfDay(for: now))
        // Nothing was logged half a year ago, which isn't zero hours of sleep.
        #expect(stretches[2].points.first?.value == nil)
    }

    @Test func `Two periods become two bars, the earlier one first`() {
        let pictures = AskPictures.make([fact("f1", .sleep, .mean, 7, back: 6), fact("f2", .sleep, .mean, 8, back: 13, to: 7)], question: "", data: filled(.sleep, 30) { _ in 8 })
        guard case .versus(.sleep, let before, let after)? = pictures.first?.content else { Issue.record("\(pictures)"); return }
        #expect(before.id == "f2" && after.id == "f1")
    }

    @Test func `Several numbers of one day are the day itself, and never more than two pictures`() {
        let facts = [fact("f1", .sleep, .value, 7, back: 1, to: 1), fact("f2", .energy, .value, 2_100, back: 1, to: 1), fact("f3", .protein, .value, 120, back: 1, to: 1)]
        #expect(AskPictures.make(facts, question: "What did I do yesterday?", data: filled(.sleep, 30) { _ in 8 }).map(\.content) == [.day(facts[0].days!.start)])
        let many = [AskMetric.sleep, .protein, .energy].enumerated().map { fact("f\($0)", $1, .mean, 5, back: 6) }
        var data = filled(.sleep, 30) { _ in 8 }
        for metric in [AskMetric.protein, .energy] { data.series[metric] = data.series[.sleep] }
        #expect(AskPictures.make(many, question: "", data: data).count == AskPictures.most)
    }

    @Test func `One number of a target or of a day is enough for the whole picture`() {
        let goal = AskFact.Subject.target(.runTime), today = calendar.startOfDay(for: now)
        let target = AskFact(id: "f1", subject: goal, figure: .target, value: AskValue(amount: 120, unit: .minutes)), old = AskFact(id: "f2", subject: goal, figure: .now, value: AskValue(amount: 30, unit: .minutes)), new = AskFact(id: "f3", subject: goal, figure: .now, value: AskValue(amount: 90, unit: .minutes))
        #expect(AskPictures.make([target], read: [target, old, new], question: "How are my goals?", data: data).map(\.content) == [.share(now: new, of: target)])
        #expect(AskPictures.make([target], question: "How are my goals?", data: data).isEmpty)
        let day = [fact("f1", .sleep, .value, 7, back: 0), fact("f2", .protein, .value, 120, back: 0)]
        #expect(AskPictures.make([day[0]], read: day, question: "What did I do today?", data: data).map(\.content) == [.day(today)])
        guard case .series(.sleep, _, _)? = AskPictures.make([day[0]], read: day, question: "How did I sleep?", data: filled(.sleep, 20) { _ in 8 }).first?.content else { Issue.record("No nights"); return }
    }

    @Test func `An answer without numbers shows what the question named, and nothing when there is no data`() {
        #expect(AskPictures.make([], question: "Tips for better sleep?", data: filled(.sleep, 20) { _ in 8 }).count == 1)
        #expect(AskPictures.make([], question: "Tips for better sleep?", data: data).isEmpty)
        #expect(AskPictures.make([], question: "How do I tie my shoes?", data: filled(.sleep, 20) { _ in 8 }).isEmpty)
        #expect(AskMetric(in: "Did I sleep worse after coffee?") == .sleep && AskMetric(in: "How much protein is enough?") == .protein && AskMetric(in: "Hello") == nil)
    }

    @Test func `Suggestions only name what is in the log`() {
        #expect(!AskNext.first([:], mostTrained: nil).contains { $0.contains(" my ") })
        #expect(AskNext.first([.protein: 20, .sleep: 2], mostTrained: "Back Squat") == ["Is my Back Squat going up?", "How much protein did I eat last week?"])
        let answer = AskAnswer(question: "What changed with my sleep?", pieces: [], facts: [fact("f1", .sleep, .mean, 7, back: 6)])
        #expect(!AskNext.after(answer).contains(answer.question) && !AskNext.after(answer).isEmpty)
    }

    @Test func `An answer survives being written to disk`() throws {
        var answer = AskAnswer(question: "How?", pieces: [.text("You slept "), .fact(fact("f1", .sleep, .mean, 7, back: 6)), .day(now)], facts: [fact("f1", .sleep, .mean, 7, back: 6)])
        answer.entries = [AskEntry(what: .workout(.init(discipline: .lifting, title: "Legs", lifts: [.init(name: "Squat", exercise: squat, sets: [.init(reps: 5, kg: 100)])])), day: now, minute: 60)]
        answer.pictures = AskPictures.make(answer.facts, question: "", data: filled(.sleep, 20) { _ in 8 })
        answer.missing = [.noEntries(.hrv), .nothingToLog(.food), .partOfLog]
        #expect(try JSONDecoder().decode(AskAnswer.self, from: JSONEncoder().encode(answer)) == answer)
    }
}
