import Foundation
import Testing
@testable import Atlas

@Suite struct ViewerScopeTests {
    private let me = UUID(), friend = UUID()

    @Test func `A friend sees only what was approved`() {
        let scope = ViewerScope.friend(userID: friend, approvedScopes: [.sleepSummary])
        #expect(Shown(7.5, .sleepSummary, for: scope) == .shown(7.5))
        #expect(Shown(80, .bodyMetrics, for: scope) == .hiddenByPrivacySetting(.bodyMetrics))
        // A viewer can't tell a hidden value from a missing one.
        #expect(Shown(Int?.none, .bodyMetrics, for: scope) == .hiddenByPrivacySetting(.bodyMetrics))
        #expect(Shown(Int?.none, .sleepSummary, for: scope) == .notRecorded)
        #expect(Shown(80, .bodyMetrics, for: .selfAccount(me)) == .shown(80))
    }

    @Test func `Only the owner can edit`() {
        for scope in [ViewerScope.friend(userID: friend, approvedScopes: Set(SharedMetric.allCases)), .coachViewingAthlete(athleteID: friend, approvedScopes: Set(SharedMetric.allCases))] {
            #expect(!scope.canEdit && scope.canComment)
            #expect(throws: Problem.notAllowed) { try scope.checkEdit() }
        }
        #expect(throws: Never.self) { try ViewerScope.selfAccount(me).checkEdit() }
        #expect(ViewerScope.coachViewingAthlete(athleteID: friend, approvedScopes: []).canAssign)
    }

    @Test func `Cached values never cross people, roles or approvals`() {
        let open = ViewerScope.friend(userID: friend, approvedScopes: [.workouts, .sleepSummary]), less = ViewerScope.friend(userID: friend, approvedScopes: [.workouts])
        let coach = ViewerScope.coachViewingAthlete(athleteID: friend, approvedScopes: [.workouts])
        #expect(Set([open, less, coach, .selfAccount(friend), .selfAccount(me)].map { $0.cacheKey("sleep") }).count == 5)
        var cache = ScopedCache<Int>(open)
        cache.store(8, "sleep", for: open, at: .now)
        #expect(cache.value("sleep")?.value == 8)
        cache.open(less)
        #expect(cache.value("sleep") == nil)
        // An answer for the last person arrives late.
        cache.store(9, "sleep", for: open, at: .now)
        #expect(cache.value("sleep") == nil)
        cache.open(open)
        #expect(cache.value("sleep") == nil)
    }

    @Test func `A comparison needs both sides`() {
        let delta = SelfVsFriendDelta(mine: .init(sessions: 5, minutes: 300, sleepMinutes: 450), theirs: .init(sessions: 3, minutes: nil, sleepMinutes: 480), scope: .friend(userID: friend, approvedScopes: [.workouts]))
        #expect(delta.rows[0].difference == 2 && delta.rows[1].difference == nil)
        #expect(delta.rows.last?.theirs == .hiddenByPrivacySetting(.sleepSummary) && delta.rows.last?.difference == nil)
    }
}

@Suite struct TimelineTests {
    @Test func `The phase follows the clock, a session and bedtime`() {
        func phase(_ hour: Int, _ minute: Int = 0, session: Bool = false, bed: Date? = nil) -> DayPhase { .at(at(2026, 12, 20, hour, minute), inSession: session, bedtime: bed, calendar: chicago) }
        #expect([3, 6, 9, 13, 19, 22].map { phase($0) } == [.night, .dawn, .morning, .midday, .dusk, .night])
        #expect(phase(13, session: true) == .activeSession && phase(21, bed: at(2026, 12, 20, 22)) == .recoveryWindDown)
        #expect(DayPhase.at(at(2026, 6, 20, 19), sunrise: at(2026, 6, 20, 5, 15), sunset: at(2026, 6, 20, 20, 30), calendar: chicago) == .midday)
    }

    @Test func `Days with a clock change keep their length`() {
        let spring = DayTimelineStream(day: at(2026, 3, 8, 12), events: [], calendar: chicago), fall = DayTimelineStream(day: at(2026, 11, 1, 12), events: [], calendar: chicago)
        #expect(spring.day.duration == 23 * 3_600 && fall.day.duration == 25 * 3_600)
        #expect(near(DayPhase.progress(at(2026, 3, 8, 12), calendar: chicago), 11.0 / 23, 0.0001))
        #expect(spring.date(at: spring.position(at(2026, 3, 8, 15))) == at(2026, 3, 8, 15))
    }

    @Test func `Events are ordered, unique and found by touch`() {
        func event(_ id: String, _ kind: DayTimelineStream.Event.Kind, _ hour: Int, end: Int? = nil, title: String = "") -> DayTimelineStream.Event {
            .init(id: id, kind: kind, start: at(2026, 12, 20, hour), end: end.map { at(2026, 12, 20, $0) }, title: title)
        }
        let old = DayTimelineStream.Event(id: "y", kind: .meal, start: at(2026, 12, 19, 12), title: "")
        let sleep = DayTimelineStream.Event(id: "s", kind: .wake, start: at(2026, 12, 19, 23), end: at(2026, 12, 20, 7), title: "")
        let day = DayTimelineStream(day: at(2026, 12, 20), events: [event("w", .workout, 17, end: 18), event("m", .meal, 12, title: "Old"), event("m", .meal, 12, title: "New"), old, sleep, event("b", .bedtime, 22)], calendar: chicago)
        #expect(day.events.map(\.id) == ["s", "m", "w", "b"] && day.events[1].title == "New")
        #expect(day.nearest(to: at(2026, 12, 20, 17, 30))?.id == "w" && day.nearest(to: at(2026, 12, 20, 12, 40))?.id == "m" && day.nearest(to: at(2026, 12, 20, 14, 30)) == nil)
        #expect(day.next(after: at(2026, 12, 20, 13))?.id == "b")
        #expect(day.position(at(2026, 12, 25)) == 1)

        // The top of the day names the wake time first, then what comes next or came last. Nothing appears twice.
        func top(_ hour: Int, of day: DayTimelineStream) -> [String] { day.headline(at: at(2026, 12, 20, hour), shown: day.events).map(\.id) }
        #expect(top(13, of: day) == ["s", "b"] && top(23, of: day) == ["s", "b"])
        let open = DayTimelineStream(day: at(2026, 12, 20), events: [sleep, event("m", .meal, 12)], calendar: chicago)
        #expect(top(9, of: open) == ["s"] && top(13, of: open) == ["s", "m"])
        let blank = DayTimelineStream(day: at(2026, 12, 20), events: [event("b", .bedtime, 22)], calendar: chicago)
        #expect(top(9, of: blank) == ["b"] && blank.headline(at: at(2026, 12, 20, 9), shown: []).map(\.id) == ["b"])
    }
}

@Suite struct ChartTests {
    private let end = at(2026, 12, 20)

    @Test func `Ten years thin to the screen and keep the peak`() {
        var data = (0..<3_650).map { (date: end.addingTimeInterval(-Double($0) * 86_400), value: 50 + sin(Double($0) / 30) * 5) }
        data[1_234].value = 200
        let start = ContinuousClock.now
        let series = ChartSeries(data, range: .allTime, end: end, limit: 200)
        #expect(ContinuousClock.now - start < .milliseconds(500))
        #expect(series.points.count == 200 && series.readings == 3_650 && series.high == 200)
        #expect(series.points.contains { $0.value == 200 } && series.points.last?.date == end)
        #expect(!series.points.contains { $0.startsAfterGap })
        #expect(zip(series.points, series.points.dropFirst()).allSatisfy { $0.date < $1.date })
    }

    @Test func `Missing days break the line and are never zero`() {
        let data = [0, 1, 2, 9, 10].map { (date: end.days(-$0), value: 60.0) } + [(date: end.days(-3), value: Double.nan)]
        let series = ChartSeries(data, range: .month, end: end, calendar: chicago)
        #expect(series.points.map(\.startsAfterGap) == [false, false, true, false, false] && series.low == 60)
        let none = ChartSeries([], range: .year, end: end)
        #expect(none.points.isEmpty && none.average == nil && none.nearest(to: end) == nil)
    }

    @Test func `The range cuts and a finger finds the closest point`() {
        let data = (0..<100).map { (date: end.days(-$0), value: Double($0)) }
        let week = ChartSeries(data, range: .week, end: end, calendar: chicago)
        #expect(week.points.count == 7 && week.nearest(to: end.days(-3).addingTimeInterval(3_600))?.value == 3)
        #expect(week.nearest(to: end.days(50))?.value == 0 && week.nearest(to: .distantPast)?.value == 6)
    }
}

@Suite struct MotionTests {
    @Test func `One milestone leads and nothing is celebrated twice`() {
        let day = at(2026, 12, 20)
        let sent = MilestoneEvent(id: "p", kind: .projectSent(UUID()), date: day), badge = MilestoneEvent(id: "b", kind: .badge(.sends100), date: day), done = MilestoneEvent(id: "d", kind: .sessionDone(.lifting), date: day)
        let shown = MilestoneEvent.present([done, badge, sent, sent], seen: [])
        #expect(shown.hero?.id == "p" && shown.rest.map(\.id) == ["b", "d"])
        #expect(MilestoneEvent.present([sent, done], seen: ["p"]).hero == nil)
        #expect(MilestoneEvent(id: "x", kind: .strengthRecord(.weight, exercise: UUID(), value: 5, previous: nil), date: day).size == .small)
    }

    @Test func `Motion steps down with the phone and the settings`() {
        #expect(MotionBudgetPolicy().level == .full && MotionBudgetPolicy().allowsShaders)
        #expect(MotionBudgetPolicy(reduceMotion: true).level == .still && MotionBudgetPolicy(lowPower: true).level == .simple)
        #expect(MotionBudgetPolicy(heat: .warm).level == .full && !MotionBudgetPolicy(heat: .warm).allowsShaders)
        #expect(MotionBudgetPolicy(heat: .critical).level == .still)
        let session = MotionBudgetPolicy(inSession: true)
        #expect(session.longestTransition <= 0.2 && !session.allows(.big) && session.allows(.small))
    }

    @Test func `The screen stays on only during a visible session`() {
        var policy = ScreenAwakePolicy()
        let now = at(2026, 12, 20, 12)
        #expect(!policy.staysOn(now: now, isActive: true))
        policy.begin(.workout, at: now)
        #expect(policy.staysOn(now: now, isActive: true) && !policy.staysOn(now: now, isActive: false))
        #expect(!policy.staysOn(now: now, isActive: true, lowPower: true) && !policy.staysOn(now: now, isActive: true, allowed: false))
        #expect(!policy.staysOn(now: now.addingTimeInterval(5 * 3_600), isActive: true))
        policy.begin(.hangTimer, at: now)
        #expect(policy.staysOn(now: now, isActive: true, lowPower: true))
        policy.end(.workout)
        policy.end(.hangTimer)
        #expect(!policy.staysOn(now: now, isActive: true))
    }

    @Test func `Haptics are complete and live values are limited`() {
        #expect(HapticCue.allCases.allSatisfy { cue in !cue.beats.isEmpty && cue.beats.allSatisfy { (0...1).contains($0.strength) && (0...1).contains($0.sharpness) } })
        var throttle = Throttle(perSecond: 4)
        let allowed = (0..<100).filter { throttle.allows(Date(timeIntervalSince1970: Double($0) / 100)) }
        #expect(allowed == [0, 25, 50, 75])
    }

    @Test func `Taps follow the dots, thin out when there are many and never pile up`() {
        #expect(DotTouch.filling([]).isEmpty && DotTouch.filling([0]).count == 1)
        let few = DotTouch.filling([0.2, 0, 0.1])
        #expect(few.map(\.time) == [0, 0.1, 0.2] && few[0].strength < few[2].strength)
        let many = DotTouch.filling((0..<200).map { Double($0) * 0.0035 })
        #expect(many.count == DotTouch.most + 1 && many.first?.time == 0)
        #expect(zip(many, many.dropFirst()).allSatisfy { $1.time - $0.time >= DotTouch.gap - 1e-9 })
        let all = many + few + DotTouch.emptying + DotTouch.wave(isSoft: true) + DotTouch.wave(isSoft: false)
        #expect(all.allSatisfy { (0...1).contains($0.strength) && (0...1).contains($0.sharpness) && $0.time >= 0 })
        #expect(DotTouch.wave(isSoft: true).map(\.strength).max()! < DotTouch.wave(isSoft: false).map(\.strength).max()!)
    }
}

@Suite struct StudioTests {
    private let now = at(2026, 12, 20)

    @Test func `Private details are hidden until they are turned on`() {
        var shield = PrivacyShield()
        #expect([StudioStat.bodyweight, .restingHeartRate, .averageHeartRate, .sleep, .recovery, .place].allSatisfy { !shield.allows($0) })
        #expect(shield.allows(.volume))
        shield.hidden.remove(.place)
        #expect(shield.allows(.place) && !shield.allows(.sleep))
        #expect(LiveCapture(seconds: 5, heartRate: 150).shielded(shield).heartRate == nil)
    }

    @Test func `A route loses both ends and everything near home`() {
        // About 111 meters for each step north.
        let route = (0...50).map { GeoPoint(latitude: 41.88 + Double($0) * 0.001, longitude: -87.63) }
        let shield = PrivacyShield()
        let open = shield.route(route)
        #expect(open.count == 1 && open[0].first!.distance(to: route[0]) >= 400 && open[0].last!.distance(to: route[50]) >= 400)
        let split = shield.route(route, home: [route[25]])
        #expect(split.count == 2 && split.flatMap { $0 }.allSatisfy { $0.distance(to: route[25]) >= 400 })
        // A lap around the block would show the door.
        #expect(shield.route(Array(route.prefix(6))).isEmpty && shield.route([]).isEmpty)
        #expect(PrivacyShield(hidden: []).route(route) == [route])
    }

    @Test func `A shape keeps proportions and no coordinates`() {
        let shape = GeoPoint.shape([[GeoPoint(latitude: 41, longitude: -87), GeoPoint(latitude: 42, longitude: -87), GeoPoint(latitude: 42, longitude: -86)]])
        #expect(shape[0].allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) })
        #expect(shape[0][0].y == 1 && shape[0][1].y == 0 && near(shape[0][2].x - shape[0][1].x, cos(41.5 * .pi / 180), 0.0001))
        #expect(GeoPoint.shape([]).isEmpty)
        #expect(near(GeoPoint(latitude: 0, longitude: 0).distance(to: GeoPoint(latitude: 1, longitude: 0)), 111_195, 1))
    }

    @Test func `Templates are offered only when complete`() {
        #expect(StoryTemplate.available(for: [], shield: PrivacyShield()).isEmpty)
        #expect(StoryTemplate.available(for: [.topSet, .duration], shield: PrivacyShield()).map(\.id) == ["strength.top", "totals.week", "wrapped.cover"])
        #expect(Set(StoryTemplate.all.map(\.id)).count == StoryTemplate.all.count)
        #expect(StoryTemplate.all.allSatisfy { Set($0.layers.map(\.id)).count == $0.layers.count && $0.layers.allSatisfy { $0 == $0.clamped() } })
    }

    @Test func `Edits can be undone and saved`() throws {
        var project = StudioProject(template: StoryTemplate.all[0], at: now)
        let count = project.layers.count, note = OverlayLayer(content: .text("Leg day"), x: 4, scale: 99, depth: .behindSubject)
        project.add(note, at: now)
        #expect(project.layers.last?.x == 1 && project.layers.last?.scale == 5)
        project.move(note.id, to: 0, at: now)
        #expect(project.layers.first?.id == note.id)
        project.undo()
        project.undo()
        #expect(project.layers.count == count && !project.canUndo)
        project.redo()
        #expect(project.layers.count == count + 1 && project.canRedo)
        project.remove(note.id, at: now)
        #expect(!project.canRedo)
        let copy = try JSONDecoder().decode(StudioProject.self, from: JSONEncoder().encode(project))
        #expect(copy.layers == project.layers && copy.shield == project.shield)
    }

    @Test func `Missing and private numbers leave no hole`() {
        var project = StudioProject(template: nil, at: now)
        project.add(OverlayLayer(content: .stat(.bodyweight)), at: now)
        project.add(OverlayLayer(content: .stat(.volume)), at: now)
        project.add(OverlayLayer(content: .stat(.sets)), at: now)
        project.add(OverlayLayer(content: .text("Back"), depth: .behindSubject), at: now)
        let shown = project.visible(values: [.bodyweight: "80 kg", .volume: "5,000 kg"])
        #expect(shown.map(\.content) == [.text("Back"), .stat(.volume)])
    }

    @Test func `A clip ends still`() {
        let layers = StoryTemplate.all[9].layers, motion = StudioMotion.make(for: layers)
        #expect(motion.frames == 120 && layers.allSatisfy { motion.progress($0.id, at: 3) == 1 })
        #expect(motion.progress(layers[0].id, at: 0) == 0 && motion.progress(UUID(), at: 0) == 1)
        #expect(StudioMotion.make(for: layers, reduceMotion: true).cues.allSatisfy { $0.effect == .fade })
        #expect(StudioFormat.story.size.height == 1_920)
    }
}
