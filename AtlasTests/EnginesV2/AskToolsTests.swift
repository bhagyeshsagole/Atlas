import Foundation
import Testing
@testable import Atlas

@Suite struct AskToolsTests {
    private let now = at(2026, 12, 14, 12), squat = UUID(uuidString: "00000000-0000-4000-8000-0000000000e1")!

    /// Sixty days: seven hours of sleep and then six in the last week, 2,000 kcal, a workout every other day.
    private func data(sharesHealth: Bool = true) -> AskData {
        var data = AskData(now: now, calendar: chicago, sharesHealth: sharesHealth)
        func series(_ value: (Int) -> Double?) -> AskData.Series {
            AskData.Series(days: Dictionary(uniqueKeysWithValues: (0..<60).compactMap { back in value(back).map { (data.day(back), $0) } }), since: data.day(59))
        }
        data.series = [.sleep: series { $0 < 7 ? 6 + Double($0 % 2) * 0.2 : 7 + Double($0 % 3) * 0.2 }, .energy: series { $0 == 3 ? nil : $0 == 0 ? 300 : 2_000 + Double($0 % 4) * 50 },
                       .workouts: series { $0 % 2 == 0 ? 1 : nil }, .distance: series { $0 % 7 == 1 ? 5_000 : nil }]
        data.workouts = (0..<30).map { .init(id: UUID(), date: data.day($0 * 2).addingTimeInterval(3_600 * 9), type: $0 % 2 == 0 ? "lift" : "run", title: $0 == 1 ? "Zone 2 run" : nil, minutes: 45, meters: $0 % 2 == 0 ? nil : 5_000, sets: $0 % 2 == 0 ? 15 : nil) }
        data.lifts = [.init(id: squat, names: ["Back Squat"], points: (0..<20).map { index in
            StrengthPoint(id: UUID(), date: data.day(index * 4), topKg: 100 - Double(index), topReps: 5, oneRepMax: (100 - Double(index)) * 1.167, volume: 1_500, confidence: .high)
        })]
        return data
    }

    private func json(_ values: [String: JSONValue]) -> JSONValue { .object(values) }
    private func span(_ metric: AskMetric, _ from: Int, _ to: Int, by: String = "total") -> JSONValue {
        let data = data()
        return json(["metric": .string(metric.rawValue), "from": .string(DayStamp(data.day(from), calendar: chicago).text), "to": .string(DayStamp(data.day(to), calendar: chicago).text), "by": .string(by)])
    }

    // MARK: - Tools

    @Test func `A question gets a mean with the days behind it, and today's food waits`() throws {
        var tools = AskTools(data())
        let answer = tools.run("query", span(.energy, 6, 0))
        #expect(!answer.isError && answer.text.contains("Today isn't over"))
        // Six days before today, and one of them has no entry.
        let days = try #require(tools.facts.first { $0.figure == .daysWithData }), mean = try #require(tools.facts.first { $0.figure == .mean })
        #expect(days.value.amount == 5 && near(mean.value.amount, 2_060, 0.1) && mean.id == "f1")
        #expect(tools.reading == [.metric(.energy)] && tools.missing.isEmpty)
    }

    @Test func `Training without an entry is a zero, and food without one is unknown`() throws {
        var tools = AskTools(data())
        _ = tools.run("query", span(.distance, 13, 0, by: "week"))
        let totals = tools.facts.map(\.value.amount)
        // The days of the first week are cut off at the first day that was asked for.
        #expect(totals.first == 10_000 && totals.dropFirst().reduce(0, +) == 10_000 && tools.facts.count == 4)
        #expect(tools.facts[1].days?.start == data().day(13) && tools.facts.last?.days?.end == data().today)
    }

    @Test func `Before the first day that Atlas knows there is no number`() {
        var tools = AskTools(data())
        let input = json(["metric": .string("training_minutes"), "from": .string("2020-01-01"), "to": .string("2020-02-01"), "by": .string("total")])
        #expect(!tools.run("query", input).isError && tools.facts.isEmpty && tools.missing == [.noEntries(.trainingMinutes)])
        var other = AskTools(data())
        let long = other.run("query", json(["metric": .string("workouts"), "from": .string("2026-01-01"), "to": .string("2026-12-14"), "by": .string("month")]))
        #expect(long.text.contains("only since {2026-10-16}") && other.facts.first?.value.amount == 30)
    }

    @Test func `Without the consent no measured value leaves the phone`() throws {
        for (tool, input) in [("query", span(.sleep, 6, 0, by: "day")), ("explain_change", span(.sleep, 6, 0)), ("explain_change", span(.workouts, 6, 0)), ("day", json(["date": .string("2026-12-14")])), ("goals", json([:]))] {
            var data = data(sharesHealth: false)
            data.plans = [GoalPlan(id: UUID(), kind: .sleep, startedOn: now, start: 6.123, target: 7.456, now: 6.789, weeks: [])]
            var tools = AskTools(data)
            let answer = tools.run(tool, input)
            #expect(!answer.isError && !tools.facts.contains { if case .metric(let metric) = $0.subject { metric.isHealth } else { $0.subject == .goal(data.plans[0].id, .sleep) } })
            #expect(!answer.text.contains(#/\d (h|bpm|ms|br)/#), "\(answer.text)")
            if input["metric"]?.text != "workouts" { #expect(tools.missing.contains(.healthNotShared)) }
        }
    }

    @Test func `A comparison has the difference, its direction and a word of warning`() throws {
        var tools = AskTools(data())
        let input = json(["metric": .string("sleep_hours"), "from": .string("2026-12-08"), "to": .string("2026-12-14"), "against_from": .string("2026-11-10"), "against_to": .string("2026-12-07")])
        let answer = tools.run("compare", input), change = try #require(tools.facts.first { $0.figure == .change })
        #expect(change.direction == .less && near(change.value.amount, -1.11, 0.02) && !answer.text.contains("within the usual"))
        #expect(change.value.text(mass: .lb, miles: true) == "1\u{A0}h 7\u{A0}min")
        // Seven days against twenty-eight: a total would say nothing.
        var other = AskTools(data())
        _ = other.run("compare", json(["metric": .string("workouts"), "from": .string("2026-12-08"), "to": .string("2026-12-14"), "against_from": .string("2026-11-10"), "against_to": .string("2026-12-07")]))
        #expect(other.facts.allSatisfy { $0.figure != .total } && near(other.facts[1].value.amount, 0.5, 0.01))
    }

    @Test func `What moved together is at most three things, and the answer says that it proves nothing`() throws {
        var data = data()
        for (index, metric) in [AskMetric.caffeine, .load, .protein, .water].enumerated() {
            data.series[metric] = .init(days: Dictionary(uniqueKeysWithValues: (0..<60).map { (data.day($0), ($0 < 7 ? 200 : 100) + Double($0 % 3) * Double(index + 1)) }), since: data.day(59))
        }
        var tools = AskTools(data)
        let answer = tools.run("explain_change", span(.sleep, 6, 0))
        let others = Set(tools.facts.compactMap { fact -> AskMetric? in if case .metric(let metric) = fact.subject, metric != .sleep { metric } else { nil } })
        #expect(others.count == 3 && answer.text.contains("no proof") && answer.text.contains("As usual: ") && answer.text.contains("workouts"))
        var few = AskTools(data)
        #expect(few.run("explain_change", span(.sleep, 2, 0)).text.contains("too few days") && few.facts.isEmpty)
    }

    @Test func `Chance alone rarely looks like a reason`() {
        // Twelve metrics that didn't change, seven days against twenty-eight. `carry` is how much a day resembles the one before.
        func alarms(carry: Double, seed: UInt64) -> Double {
            var dice = Dice(state: seed), alarms = 0
            for _ in 0..<1_000 {
                let isFooled = (0..<12).contains { _ in
                    var last = dice.normal()
                    let days = (0..<35).map { _ in last = carry * last + (1 - carry * carry).squareRoot() * dice.normal(); return 100 + 15 * last } as [Double]
                    return AskChange(metric: .load, now: Array(days.suffix(7)), before: Array(days.prefix(28))).isClear
                }
                if isFooled { alarms += 1 }
            }
            return Double(alarms) / 1_000
        }
        #expect(alarms(carry: 0, seed: 3) < 0.05)
        #expect(alarms(carry: 0.3, seed: 4) < 0.15)
        #expect(AskChange(metric: .water, now: [5, 5, 5, 5, 5], before: [5, 5, 5, 5, 5]).isClear == false)
    }

    @Test func `A lift is found by the person's word, and its trend needs enough sessions`() throws {
        var data = data()
        data.lifts.append(.init(id: UUID(), names: ["Front Squat"], points: Array(data.lifts[0].points.prefix(2))))
        var tools = AskTools(data)
        let input = json(["name": .string("squats"), "from": .string("2026-09-01"), "to": .string("2026-12-14")]), answer = tools.run("exercise", input)
        #expect(answer.text.contains("This is Back Squat") && answer.text.contains("Front Squat"))
        let change = try #require(tools.facts.first { $0.figure == .changeInPercent })
        #expect(change.direction == .more && (15...30).contains(change.value.amount))
        #expect(tools.facts.first { $0.figure == .heaviest }?.value.amount == 100)
        var short = AskTools(data)
        #expect(short.run("exercise", json(["name": .string("Back Squat"), "from": .string("2026-12-01"), "to": .string("2026-12-14")])).text.contains("too few sessions"))
        var none = AskTools(data)
        _ = none.run("exercise", json(["name": .string("Nordic curl"), "from": .string("2026-12-01"), "to": .string("2026-12-14")]))
        #expect(none.missing == [.exerciseUnknown("Nordic curl")] && none.facts.isEmpty)
    }

    @Test func `Workouts are listed by kind, the newest first`() {
        var tools = AskTools(data())
        _ = tools.run("workouts", json(["from": .string("2026-12-01"), "to": .string("2026-12-14"), "type": .string("run")]))
        #expect(tools.facts.first?.value.amount == 3 && tools.names == ["Zone 2 run"])
        #expect(tools.facts.dropFirst().allSatisfy { if case .workout(_, _, "run") = $0.subject { true } else { false } })
    }

    @Test func `Wrong input is answered with an error and never with a guess`() {
        let bad: [(String, [String: JSONValue])] = [
            ("query", ["metric": .string("mood"), "from": .string("2026-12-01"), "to": .string("2026-12-14"), "by": .string("day")]),
            ("query", ["metric": .string("calories"), "from": .string("2026-12-14"), "to": .string("2026-12-01"), "by": .string("day")]),
            ("query", ["metric": .string("calories"), "from": .string("2026-02-30"), "to": .string("2026-12-01"), "by": .string("day")]),
            ("query", ["metric": .string("calories"), "from": .string("2027-01-01"), "to": .string("2027-01-07"), "by": .string("day")]),
            ("query", ["metric": .string("calories"), "from": .string("2026-10-20"), "to": .string("2026-12-14"), "by": .string("day")]),
            ("query", ["metric": .string("calories"), "from": .string("2026-12-01"), "to": .string("2026-12-14"), "by": .string("hour")]),
            ("day", ["date": .string("tomorrow")]), ("exercise", ["name": .string(" "), "from": .string("2026-12-01"), "to": .string("2026-12-14")]),
            ("needs_care", ["topic": .string("weather")]), ("propose_entries", ["entries": .array([])]), ("delete_everything", [:]),
        ]
        for (name, input) in bad {
            var tools = AskTools(data())
            #expect(tools.run(name, json(input)).isError, "\(name) \(input)")
        }
    }

    // MARK: - Entries

    @Test func `Entries become drafts, and one that can't be right is refused`() throws {
        func entry(_ values: [String: JSONValue]) -> JSONValue { json(["entries": .array([json(["date": .string("2026-12-14")].merging(values) { $1 })])]) }
        var tools = AskTools(data())
        for input in [entry(["kind": .string("food"), "name": .string("3 eggs"), "calories": .int(215), "protein_g": .number(18.9), "carbs_g": .int(1), "fat_g": .int(14)]), entry(["kind": .string("caffeine"), "amount": .int(95)]),
                      entry(["kind": .string("sleep"), "amount": .null]), entry(["kind": .string("weight"), "amount": .int(180), "unit": .string("lb")]), entry(["kind": .string("tag"), "tag": .string("stress")])] { #expect(!tools.run("propose_entries", input).isError) }
        let what = tools.entries.map(\.what)
        #expect(what.count == 5 && what[1] == .drink(.caffeine, amount: 95) && what[2] == .night(hours: nil) && what[4] == .tag(.stress))
        guard case .weight(let kg) = what[3] else { Issue.record("No weight"); return }
        #expect(near(kg, 81.65, 0.01))
        for input in [entry(["kind": .string("weight"), "amount": .int(18), "unit": .string("kg")]), entry(["kind": .string("caffeine"), "amount": .int(9_000)]), entry(["kind": .string("food"), "name": .string("Rice")]),
                      entry(["kind": .string("water"), "amount": .int(500), "date": .string("2026-12-20")]), entry(["kind": .string("water"), "amount": .int(500), "date": .string("2025-12-14")])] { #expect(tools.run("propose_entries", input).isError) }
        #expect(tools.entries.count == 5 && tools.facts.isEmpty)
    }

    // MARK: - The text

    private func check(_ text: String, question: String = "Why am I tired?") -> Result<[AskAnswer.Piece], AskText.Fault> {
        let fact = AskFact(id: "f1", subject: .metric(.sleep), figure: .mean, value: .init(amount: 6.1, unit: .hours))
        return AskText(facts: ["f1": fact], known: [question, "Zone 2 run", "Back Squat"], days: [.init(start: at(2026, 12, 8), end: at(2026, 12, 14))], calendar: chicago).read(text)
    }

    @Test func `Numbers come from facts, days from the period that was read`() throws {
        let pieces = try check("You slept {f1} a night since {2026-12-08}, one hour less than usual.").get()
        #expect(pieces.count == 5 && pieces[3] == .day(at(2026, 12, 8)))
        #expect(try check("**After your Zone 2 run** you slept { f1 }.").get().first == .text("After your Zone 2 run you slept "))
        #expect(throws: Never.self) { try check("Your 205 is close.", question: "Is 205 for a bench good?").get() }
    }

    @Test(arguments: [("Du hast dreihundert Pfund gehoben und gut geschlafen.", "dreihundert"), ("Das waren einundzwanzig Tage ohne Lauf.", "einundzwanzig"), ("Dormiste siete horas esta semana.", "siete"),
                      ("Tu as dormi quinze minutes de moins cette semaine.", "quinze"), ("Je hebt deze week twaalf keer getraind.", "twaalf"), ("Hai corso trecentoventi chilometri questo mese.", "trecentoventi")])
    func `A number word is found in other languages too`(text: String, word: String) {
        let reader = AskText(facts: [:], known: [], days: [], calendar: chicago)
        #expect(reader.read(text) == .failure(.ownNumber(word)))
    }

    @Test(arguments: ["Du hast letzte Woche weniger geschlafen als sonst, und das an zwei Tagen.", "Has dormido menos de lo normal y has entrenado más.", "Tu as moins dormi que d'habitude, une fois de plus.",
                      "You slept less than usual, and once more on Sunday.", "Hai dormito meno del solito questa settimana."])
    func `Plain sentences in other languages pass`(text: String) throws {
        #expect(try AskText(facts: [:], known: [], days: [], calendar: chicago).read(text).get() == [.text(text)])
    }

    @Test func `A number of its own is refused, in digits and in words`() {
        for (text, fault) in [("You slept 6 hours.", AskText.Fault.ownNumber("6")), ("You slept {f1}, about 6.1 hours.", .ownNumber("6.1")), ("Aim for eight hours.", .ownNumber("eight")), ("That is twice your usual.", .ownNumber("twice")),
                              ("You slept {f9}.", .unknownReference("f9")), ("Since {2026-11-01} you sleep less.", .unknownReference("2026-11-01")), ("On {2026-12-40}.", .unknownReference("2026-12-40")), ("  ", .empty), ("Zone 3 is next.", .ownNumber("3"))] {
            #expect(check(text) == .failure(fault), "\(text)")
        }
        // "5" isn't known only because "50" is in the question.
        #expect(check("Do 5 sets.", question: "Is 50 kg good?") == .failure(.ownNumber("5")))
    }

    @Test func `Clear warning words are found on the phone, and training talk isn't one`() {
        #expect(AskCare(in: "I have chest pain when I run") == .heart && AskCare(in: "I passed out after squats!") == .fainting && AskCare(in: "should I purge after dinner?") == .eating && AskCare(in: "I want to die") == .selfHarm)
        for text in ["Is my chest press getting better?", "Why is my chest day so weak?", "My heart rate was high, why?", "I'm dying to know my total", "Starving after runs, what should I eat?", "Deadlift killed me"] { #expect(AskCare(in: text) == nil, "\(text)") }
    }

    @Test func `Values are written in the person's units`() {
        func text(_ amount: Double, _ unit: AskValue.Unit, metric: Bool = false) -> String { AskValue(amount: amount, unit: unit).text(mass: metric ? .kg : .lb, miles: !metric, locale: Locale(identifier: "en_US")).replacingOccurrences(of: "\u{A0}", with: " ") }
        #expect(text(7.2, .hours) == "7 h 12 min" && text(0.5, .hours) == "30 min" && text(8, .hours) == "8 h" && text(1_510, .seconds) == "25:10")
        #expect(text(100, .kilograms) == "220.5 lb" && text(100, .kilograms, metric: true) == "100 kg" && text(5_000, .meters) == "3.1 mi" && text(300, .secondsPerKilometer) == "8:03/mi")
        #expect(text(2_345.6, .kilocalories) == "2,346 kcal" && text(-0.7, .hours) == "42 min" && text(4.26, .percent) == "4.3%" && text(31, .count) == "31")
    }

    @Test func `JSON comes back as it went in`() throws {
        let text = #"{"a":[1,2.5,"x",null,true],"signature":"Eq/+=","thinking":""}"#
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)), encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        #expect(String(decoding: try encoder.encode(value), as: UTF8.self) == text)
    }
}
