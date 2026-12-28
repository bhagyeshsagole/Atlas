#if DEBUG
import Foundation

// Every state of the new types, for previews and screenshots. The day and the body run through the real engines.

struct DayPreview: Identifiable, Sendable {
    let name: String
    let shape: DayShape
    let body: ViewState<BodyResponse>
    var id: String { name }
}

extension DayShape {
    static let previewTarget = FoodTarget(id: UUID(uuidString: "00000000-0000-4000-8000-0000000000d1")!, since: DayStamp(.distantPast), kcal: 2_400, proteinG: 160, floor: 1_700)

    /// 14 December 2026, 12:00, unless the name says otherwise.
    static var previews: [DayPreview] {
        let usual: [Kind: Double] = [.sleep: 0.92, .energy: 0.38, .protein: 0.34, .training: 0, .goalStep: 0]
        let normal = BodyResponse.preview()
        func day(_ name: String, body: ViewState<BodyResponse> = .ready(normal), _ change: (inout Input) -> Void = { _ in }) -> DayPreview {
            var input = Input(day: PreviewScene.noon, sleepHours: 7.6, target: previewTarget, training: .planned, goal: .steps(done: 0, all: 1), usual: usual)
            input.kcal = 930
            input.proteinG = 61
            input.body = body
            change(&input)
            return DayPreview(name: name, shape: DayShape(input), body: body)
        }
        return [
            day("Midday, five corners"),
            day("A first small meal") { $0.kcal = 180; $0.proteinG = 12 },
            day("Behind on protein") { $0.kcal = 1_300; $0.proteinG = 20; $0.usual?[.protein] = 0.6 },
            day("Protein almost there") { $0.kcal = 1_500; $0.proteinG = 128; $0.training = .trained },
            day("In a session") { $0.sessionProgress = 0.4 },
            day("Everything done") { $0.sleepHours = 8.1; $0.kcal = 2_380; $0.proteinG = 164; $0.training = .trained; $0.goal = .steps(done: 1, all: 1) },
            day("Rest day, all done") { $0.sleepHours = 8.1; $0.kcal = 2_300; $0.proteinG = 158; $0.training = .rest; $0.goal = .steps(done: 0, all: 0) },
            day("Too much food") { $0.kcal = 2_900; $0.proteinG = 170; $0.training = .trained },
            day("Short night") { $0.sleepHours = 4.9 },
            day("Sleep unknown") { $0.sleepHours = nil },
            day("Low HRV", body: .ready(.preview(hrv: 0.12))),
            day("Body fine, but the load is high") {
                $0.recovery = RecoveryScore(band: .easy, score: 45, drivers: [.init(kind: .load, effect: -0.9, value: nil, usual: nil, source: nil)], confidence: .medium, isSingleSource: false)
            },
            day("Sick", body: .ready(.preview(hrv: 0.2, pulse: 0.15, isSick: true))) { $0.isSick = true; $0.training = .rest },
            day("No goal yet, five corners") { $0.goal = .invitation },
            day("No goal wanted, four corners") { $0.goal = .hidden; $0.training = .open },
            day("Food off, three corners") { $0.tracksFood = false },
            day("Food off and no goal wanted") { $0.tracksFood = false; $0.goal = .hidden },
            day("No food target yet") { $0.target = nil },
            day("An older day, today's target") { $0.day = PreviewScene.noon.addingTimeInterval(-40 * 86_400); $0.isTargetAssumed = true; $0.usual = nil; $0.kcal = 2_210; $0.proteinG = 140; $0.training = .open; $0.goal = .invitation },
            day("No wearable", body: .empty) { $0.sleepHours = nil },
            day("First week with a watch", body: .insufficientData(daysCollected: 3, required: 7)) { $0.kcal = nil; $0.proteinG = nil; $0.sleepHours = nil; $0.usual = nil; $0.goal = .invitation },
            day("Day one", body: .empty) { $0.kcal = nil; $0.proteinG = nil; $0.sleepHours = nil; $0.target = nil; $0.training = .open; $0.goal = .invitation; $0.usual = nil },
        ]
    }
}

extension BodyResponse {
    /// Positions from 0 to 1, where 0.5 is this person's normal. Nil leaves a sign out.
    static func preview(hrv: Double? = 0.62, pulse: Double? = 0.55, breathing: Double? = 0.5, isSick: Bool = false, source: DataSource = .appleWatch) -> BodyResponse {
        let day = Calendar.current.startOfDay(for: PreviewScene.noon)
        var parts: [Part] = []
        if let hrv { parts.append(Part(sign: .hrv, position: hrv, value: 62 + (hrv - 0.5) * 28, usual: 62, source: source, day: day)) }
        if let pulse { parts.append(Part(sign: .restingPulse, position: pulse, value: 51 - (pulse - 0.5) * 12, usual: 51, source: source, day: day)) }
        if let breathing { parts.append(Part(sign: .breathing, position: breathing, value: 14.2 - (breathing - 0.5) * 3, usual: 14.2, source: source, day: day)) }
        return BodyResponse(parts: parts, isSick: isSick)
    }

    static var previews: [(name: String, state: ViewState<BodyResponse>)] {
        let day = Calendar.current.startOfDay(for: PreviewScene.noon)
        var learning = preview(hrv: nil)
        learning.learning = [.init(sign: .hrv, source: .whoop, daysLeft: 4)]
        let garmin = BodyResponse(parts: [Part(sign: .sleepingPulse, position: 0.58, value: 53, usual: 54, source: .other("com.garmin.connect.mobile"), day: day)])
        return [("Three measurements, normal", .ready(preview())), ("Three measurements, strong", .ready(preview(hrv: 0.9, pulse: 0.84))), ("Low HRV", .ready(preview(hrv: 0.12))),
                ("High pulse and fast breathing", .ready(preview(hrv: 0.4, pulse: 0.1, breathing: 0.15))), ("Two measurements", .ready(preview(breathing: nil))), ("One measurement, sleeping pulse", .ready(garmin)),
                ("Learning a new WHOOP", .ready(learning)), ("Sick", .ready(preview(hrv: 0.2, pulse: 0.15, isSick: true))),
                ("From yesterday", .stale(preview(), lastUpdated: day.addingTimeInterval(-86_400))), ("First week", .insufficientData(daysCollected: 3, required: 7)),
                ("No wearable", .empty), ("Health not asked yet", .permissionDenied(.health)), ("Loading", .loading)]
    }
}

extension MonthShapes {
    /// December 2026 until the 14th, with one day missing, and all of November.
    static func preview(monthsAgo: Int = 0) -> MonthShapes {
        let calendar = Calendar.current, noon = PreviewScene.noon
        let month = calendar.date(byAdding: .month, value: -monthsAgo, to: calendar.dateInterval(of: .month, for: noon)!.start)!
        let count = calendar.range(of: .day, in: .month, for: month)!.count
        var days: [Date: Small] = [:]
        for index in 0..<count {
            guard let day = calendar.date(byAdding: .day, value: index, to: month), day <= noon, index != 8 else { continue }
            // Two waves of different length, so no week looks like the one before and every preview is the same.
            let a = sin(Double(index) * 1.7), b = cos(Double(index) * 0.9)
            var input = DayShape.Input(day: day, sleepHours: index == 5 ? nil : 7.2 + a, target: DayShape.previewTarget, isTargetAssumed: monthsAgo > 0)
            input.kcal = index == 11 ? nil : 2_250 + b * 420
            input.proteinG = index == 11 ? nil : 150 + a * 38
            input.training = index % 7 == 6 ? .rest : index % 3 == 0 ? .trained : index % 5 == 4 ? .planned : .open
            input.goal = monthsAgo > 0 ? .invitation : .steps(done: index % 4 == 3 ? 0 : 1, all: 1)
            let body: BodyResponse? = index == 5 ? nil : .preview(hrv: 0.5 + b * 0.35, pulse: 0.5 + a * 0.3, breathing: 0.5)
            days[day] = Small(DayShape(input), body)
        }
        return MonthShapes(month: month, days: days)
    }
}

extension GoalPlan {
    static func previewID(_ number: Int) -> UUID { UUID(uuidString: "00000000-0000-4000-8000-0000000000e\(number)")! }

    /// Weeks with their slots written as letters: d done, m missed, p paused, . ahead.
    private static func weeks(_ all: Int, needed: Int, slots: Int, past: [String], marks: [Int: GoalMark] = [:], repeats: Set<Int> = []) -> [GoalWeek] {
        (1...all).map { number in
            let letters = past.indices.contains(number - 1) ? past[number - 1] : String(repeating: ".", count: slots)
            var week = GoalWeek(number: number, slots: letters.map { $0 == "d" ? .done : $0 == "m" ? .missed : $0 == "p" ? .paused : .ahead }, needed: needed, isRepeat: repeats.contains(number), mark: marks[number])
            let isLast = number == past.count
            week.result = number > past.count ? .ahead : isLast ? .running : week.slots.allSatisfy { $0 == .paused } ? .paused : week.done >= needed ? .reached : .missed
            return week
        }
    }

    static var previews: [(name: String, plan: GoalPlan)] {
        let calendar = Calendar.current, today = calendar.startOfDay(for: PreviewScene.noon)
        func start(_ weeks: Int) -> Date { calendar.date(byAdding: .day, value: -7 * (weeks - 1) - 2, to: today)! }
        func time(_ hour: Int, _ minute: Int) -> Date { calendar.date(bySettingHour: hour, minute: minute, second: 0, of: today)! }
        func step(_ number: Int, _ reason: GoalStep.Reason, _ picture: StepPicture, at time: Date? = nil, tick: Bool = true, done: Bool = false) -> GoalStep {
            GoalStep(id: "\(previewID(number))-2026-12-14", goal: previewID(number), day: today, reason: reason, time: time, picture: picture, canTickOff: tick, isDone: done)
        }
        let night = StepPicture.night(.init(lightsLow: 22 * 60, bed: 22 * 60 + 45, wake: 7 * 60, usualBed: 23 * 60 + 30, usualWake: 7 * 60))
        let session = StepPicture.intervals([.init(effort: .easy, seconds: 720, meters: 2_000, pace: 360)] + (0..<5).flatMap { index -> [StepPicture.Segment] in
            [.init(effort: .hard, seconds: 285, meters: 1_000, pace: 285)] + (index < 4 ? [.init(effort: .rest, seconds: 120)] : [])
        } + [.init(effort: .easy, seconds: 600, meters: 1_600, pace: 375)])
        let sets = StepPicture.sets([.init(kg: 20, reps: 10, isWarmup: true), .init(kg: 50, reps: 5, isWarmup: true), .init(kg: 70, reps: 3, isWarmup: true)] + Array(repeating: .init(kg: 82.5, reps: 5), count: 4))

        func sleep(_ past: [String], marks: [Int: GoalMark] = [:], repeats: Set<Int> = [], weeks count: Int = 8, now: Double? = 7.25) -> GoalPlan {
            GoalPlan(id: previewID(1), kind: .sleep, startedOn: start(max(past.count, 1)), start: 6.75, target: 8, now: now, weeks: weeks(count, needed: 5, slots: 7, past: past, marks: marks, repeats: repeats),
                     todayStep: step(1, .earlierThanUsual(minutes: 45), night, at: time(22, 45)), leads: true)
        }
        let marks: [Int: GoalMark] = [4: .init(expected: 7.4, isLowerBetter: false), 8: .init(expected: 8, isLowerBetter: false)]
        let reached: [Int: GoalMark] = [4: .init(expected: 7.4, measured: 7.5, isLowerBetter: false), 8: .init(expected: 8, isLowerBetter: false)]
        var comeback = sleep(["dddmddm", "dmmdmmd", "dd....."], marks: [5: .init(expected: 7.4, isLowerBetter: false), 9: .init(expected: 8, isLowerBetter: false)], repeats: [3], weeks: 9, now: 6.9)
        comeback.isComeback = true
        var paused = sleep(["ddddddm", "ddppppp"], marks: marks)
        paused.state = .paused(since: today)
        paused.todayStep = nil
        var finished = sleep(["dddddmm", "ddddddm", "dddddmd", "ddddddd", "dddmddd", "ddddddm", "dddddmm", "ddddddd"], marks: [4: .init(expected: 7.4, measured: 7.5, isLowerBetter: false), 8: .init(expected: 8, measured: 8.05, isLowerBetter: false)], now: 8.05)
        finished.weeks[7].result = .reached
        finished.state = .finished(today)
        finished.todayStep = nil
        var weight = GoalPlan(id: previewID(2), kind: .weight, startedOn: start(3), start: 82.4, target: 77.5, now: 81.3, weeks: weeks(12, needed: 5, slots: 7, past: ["dddddmd", "ddddmdm", "dd....."], marks: [4: .init(expected: 80.8, isLowerBetter: true), 8: .init(expected: 79.1, isLowerBetter: true), 12: .init(expected: 77.5, isLowerBetter: true)]))
        weight.todayStep = step(2, .energyGap(kcal: 450), .energyGap(.init(burned: 2_600, target: 2_150, eaten: 930)), tick: false)
        var run = GoalPlan(id: previewID(3), kind: .run(meters: 5_000), startedOn: start(2), start: 1_620, target: 1_545, now: 1_605, weeks: weeks(10, needed: 2, slots: 3, past: ["dmd", "d.."], marks: [4: .init(expected: 1_590, isLowerBetter: true), 8: .init(expected: 1_560, isLowerBetter: true), 10: .init(expected: 1_545, isLowerBetter: true)]))
        run.todayStep = step(3, .hardSession, session, tick: false)
        var first = GoalPlan(id: previewID(2), kind: .weight, startedOn: start(1), start: 82, target: 79, weeks: weeks(8, needed: 5, slots: 7, past: ["d......"], marks: [4: .init(expected: 80.5, isLowerBetter: true), 8: .init(expected: 79, isLowerBetter: true)]))
        first.todayStep = step(2, .weighIn, .weighIns([82.3, nil, 82.1, 81.9, nil, 81.8, nil]), tick: false)
        var test = GoalPlan(id: previewID(3), kind: .run(meters: 5_000), startedOn: start(4), start: 1_620, target: 1_545, now: 1_600, weeks: weeks(10, needed: 2, slots: 3, past: ["ddm", "ddd", "mdd", "..."], marks: [4: .init(expected: 1_590, isLowerBetter: true), 8: .init(expected: 1_560, isLowerBetter: true), 10: .init(expected: 1_545, isLowerBetter: true)]))
        test.todayStep = step(3, .test, .intervals([.init(effort: .easy, seconds: 600, meters: 1_600, pace: 375), .init(effort: .hard, seconds: 1_590, meters: 5_000, pace: 318), .init(effort: .easy, seconds: 300, meters: 800, pace: 375)]), tick: false)
        var lift = GoalPlan(id: previewID(4), kind: .lift(exercise: PreviewScene.bench.id), startedOn: start(5), start: 92.5, target: 100, now: 95.5, weeks: weeks(10, needed: 2, slots: 2, past: ["dd", "dd", "dd", "dd", "d."], marks: [4: .init(expected: 95, measured: 95.5, isLowerBetter: false), 8: .init(expected: 98.5, isLowerBetter: false), 10: .init(expected: 100, isLowerBetter: false)]))
        lift.todayStep = step(4, .workingWeight, sets, tick: false, done: true)
        return [("Sleep, first week", sleep(["dd....."], marks: marks, now: nil)), ("Sleep, a mark reached", sleep(["dddddmm", "ddddddm", "dddddmd", "ddddddd", "ddd...."], marks: reached, now: 7.5)),
                ("Sleep, week repeated and a comeback", comeback), ("Paused", paused), ("Finished", finished), ("Weight, food decides", weight), ("Weight, only the scale so far", first), ("Run, a hard session today", run), ("Run, the test of a mark week", test), ("Lift, today's step done", lift)]
    }
}

extension GoalCheck {
    static var previews: [(name: String, check: GoalCheck)] {
        [("Realistic", .realistic(weeks: 9)), ("A stretch", .stretch(weeks: 12, closer: 78.5)), ("Too far", .tooFar(closer: 7.75)), ("Under a healthy weight", .refused(.underHealthyWeight(limit: 58.2))),
         ("Under 18", .refused(.under18)), ("Below the calorie floor", .refused(.belowCalorieFloor)), ("Against another goal", .refused(.conflicts(with: GoalPlan.previewID(4)))),
         ("Three goals already", .refused(.tooManyGoals)), ("Already there", .refused(.alreadyThere)), ("Not enough nights", .needsData(missing: 4)),
         ("A distance too long for now", .refused(.distanceTooLong(closer: 10_000))), ("Height and year of birth missing", .needsAnswers([.height, .birthYear])), ("Usual times missing", .needsAnswers([.usualTimes]))]
    }
}

extension MuscleMark {
    static var previews: [MuscleMark] {
        func mark(_ muscle: String, _ state: State, percent: Double? = nil, range: ClosedRange<Double>? = nil, sets: Double, rested: Double, sessions: Int = 14) -> MuscleMark {
            var mark = MuscleMark(muscle: muscle, state: state, hardSets: sets, rested: rested,
                                  lifts: [Lift(exercise: PreviewScene.bench.id, name: "Bench Press", sessions: sessions, bestKg: 97.5, change: percent)])
            mark.percent = percent
            mark.change = range.map { Estimate(confidence: .medium, method: "Trend of the estimated one-rep maximum", low: $0.lowerBound, high: $0.upperBound) }
            return mark
        }
        return [mark("chest", .stronger, percent: 0.062, range: 0.031...0.094, sets: 9, rested: 0.4), mark("quads", .tooClose, percent: 0.008, range: -0.015...0.031, sets: 12, rested: 0.9),
                mark("back", .weaker, percent: -0.041, range: -0.07 ... -0.012, sets: 3, rested: 1), mark("shoulders", .startingMark, sets: 6.5, rested: 0.7, sessions: 5),
                mark("hamstrings", .learning(sessionsLeft: 2), sets: 2, rested: 1, sessions: 3)]
    }
}

extension LiftRank {
    static var previews: [LiftRank] {
        let crowd = Crowd(sex: .male, ages: 20...23, bodyweight: 74...83, people: 8_412, asOf: PreviewScene.noon.addingTimeInterval(-20 * 86_400))
        return [LiftRank(lift: .bench, oneRepMaxKg: 97.5, crowd: crowd, ahead: 0.21...0.27, next: (0.3, 102.5)), LiftRank(lift: .squat, oneRepMaxKg: 125, crowd: crowd, ahead: 0.08...0.13, next: (0.2, 145)),
                LiftRank(lift: .deadlift, oneRepMaxKg: 290, crowd: crowd, ahead: 0.985...0.995, next: nil)]
    }
}

extension AfterSession {
    static var previews: [(name: String, session: AfterSession)] {
        [("Not answered", .init(workout: PreviewScene.workout, title: "Legs")), ("Effort answered", .init(workout: PreviewScene.workout, title: "Legs", effort: 8)),
         ("Nothing sore", .init(workout: PreviewScene.workout, title: "Legs", effort: 6, feel: .strong, sore: [])), ("Sore", .init(workout: PreviewScene.workout, title: "Legs", effort: 9, feel: .flat, sore: [.quads, .lowerBack]))]
    }
}

extension UnloggedSession {
    static let preview = UnloggedSession(id: UUID(uuidString: "00000000-0000-4000-8000-0000000000f1")!, source: .whoop, discipline: .running, start: PreviewScene.noon.addingTimeInterval(-5 * 3_600),
                                         end: PreviewScene.noon.addingTimeInterval(-5 * 3_600 + 2_700), energyKcal: 410)
}

extension PartAction {
    /// The panel of each part at midday, and of a past day.
    static func preview(_ part: DayPart, isToday: Bool = true) -> [PartAction] {
        all(for: part, .init(day: isToday ? PreviewScene.noon : PreviewScene.noon.addingTimeInterval(-3 * 86_400), isToday: isToday, hasGoal: true, hasMeals: true, sports: [.lifting, .running]))
    }
}
#endif
