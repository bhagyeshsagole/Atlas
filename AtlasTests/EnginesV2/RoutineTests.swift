import Foundation
import Testing
@testable import Atlas

/// The exercise library, planned sessions and what the chat makes of words about them.
struct RoutineTests {
    private static let muscles: Set = ["chest", "back", "shoulders", "biceps", "triceps", "quads", "hamstrings", "glutes", "calves", "core", "full_body"]

    // MARK: - Library

    @Test func `The library has every kind of training, each name once and in values the database accepts`() {
        let all = ExerciseCatalog.all
        // What’s New says "over 450 exercises".
        #expect(all.count > 450)
        #expect(Set(all.map { ExerciseName.key($0.name) }).count == all.count, "\(Dictionary(grouping: all) { ExerciseName.key($0.name) }.filter { $1.count > 1 }.values.map { $0.map(\.name) })")
        #expect(all.allSatisfy { Self.muscles.contains($0.muscle) && ["compound", "isolation", "bodyweight", "machine", "cable"].contains($0.category) && !$0.name.isEmpty })
        for kind in CatalogExercise.Kind.allCases { #expect(all.count { $0.kind == kind } >= (kind == .plyometric ? 40 : 10), "\(kind)") }
        for muscle in Self.muscles { #expect(all.count { $0.muscle == muscle && ($0.kind == .strength || muscle == "full_body") } >= 5, "\(muscle)") }
    }

    @Test func `The marked exercises are exactly the ones the server starts with`() throws {
        let project = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let seed = try String(contentsOf: project.appending(path: "supabase/migrations/20260329020000_default_exercises.sql"), encoding: .utf8)
        let rows = seed.matches(of: #/\('((?:[^']|'')+)',\s*'([a-z_]+)',\s*'([a-z_]+)',\s*true/#).map { (name: String($0.1).replacing("''", with: "'"), muscle: String($0.2)) }
        #expect(rows.count > 70)
        #expect(Set(ExerciseCatalog.all.filter(\.isStored).map { ExerciseName.key($0.name) }) == Set(rows.map { ExerciseName.key($0.name) }))
        // "Cable Kickback" is there twice, for the glutes and for the triceps.
        for (name, muscles) in Dictionary(grouping: rows, by: \.name).mapValues({ $0.map(\.muscle) }) { #expect(ExerciseCatalog[name].map { muscles.contains($0.muscle) } == true, "\(name)") }
    }

    @Test func `Search finds an exercise by the start of its words`() {
        func found(_ query: String) -> [String] { ExerciseCatalog.all.map(\.name).filter { ExerciseCatalog.matches($0, query) } }
        #expect(found("box ju").contains("Box Jump") && found("BENCH").contains("Bench Press") && found("pull up").contains("Pull-Up"))
        #expect(found("").count == ExerciseCatalog.all.count && found("zzz").isEmpty)
    }

    @Test func `Jumps and stretches don't count as hard sets of a muscle`() {
        #expect(!Movement(name: "Box Jump", muscle: "quads", category: "bodyweight").isHardWork)
        #expect(Movement(name: "Back Squat", muscle: "quads", category: "compound").isHardWork)
        #expect(ExerciseCatalog.kind("My depth jump") == .plyometric && ExerciseCatalog.kind("Jump rope") != .plyometric && ExerciseCatalog.kind("Close grip press") == .strength)
    }

    // MARK: - Sessions

    @Test func `Only a wish for a session starts the planner`() {
        for wish in ["Build me a push day", "plan a 45 minute leg workout", "Can you make a routine for pull", "I want a full body session", "Plan a track workout"] { #expect(RoutineReading.wants(wish), "\(wish)") }
        for other in ["What workout did I do yesterday", "Did 3 sets of squats", "How was my last session", "2 eggs and toast", "I ran 5 km", "Log a workout", "I want to log my workout", "Give me my workout history", "I want to track my workout"] { #expect(!RoutineReading.wants(other), "\(other)") }
        for idea in ChatIdeas.routines { #expect(RoutineReading.wants(idea), "\(idea)") }
        for change in ["Make it shorter", "Use only dumbbells", "swap the squats", "Add two jumps at the start", "no overhead press"] { #expect(RoutineReading.changes(change), "\(change)") }
        for other in ["How far did I run?", "2 eggs", "thanks"] { #expect(!RoutineReading.changes(other), "\(other)") }
    }

    @Test func `A reply becomes a session with numbers in range`() throws {
        let reply = """
        Here you go: {"title": "Push day", "exercises": [
        {"name": "bench press", "muscle": "back", "sets": 4, "reps": 6, "rest": 150},
        {"name": "Bench Press", "muscle": "chest", "sets": 1, "reps": 1},
        {"name": "Plank", "muscle": "core", "sets": 99, "seconds": 45, "reps": 3},
        {"name": "Cloud push", "muscle": "wings", "sets": 0, "reps": 900}]}
        """
        let plan = try #require(RoutineReading.plan(in: reply))
        #expect(plan.title == "Push day" && plan.items.map(\.name) == ["Bench Press", "Plank", "Cloud push"])
        #expect(plan.items[0].muscle == "chest" && plan.items[0].target == SetTarget(sets: 4, reps: 6) && plan.items[0].rest == 150)
        #expect(plan.items[1].target == SetTarget(sets: 10, reps: nil, seconds: 45))
        #expect(plan.items[2].muscle == "full_body" && plan.items[2].target == SetTarget(sets: 1, reps: 100))
        #expect(plan.sets == 15 && plan.minutes > 15)
        // A number no whole number can hold goes back into range too.
        let huge = try #require(RoutineReading.plan(in: #"{"title": "Push", "exercises": [{"name": "Bench Press", "sets": 1e300, "reps": -1e300}]}"#))
        #expect(huge.items.count == 1 && huge.items[0].target.sets <= 10)
        #expect(RoutineReading.plan(in: "Sorry") == nil && RoutineReading.plan(in: #"{"title": "Empty", "exercises": []}"#) == nil)
    }

    @Test func `A swap trains the same thing, repeats nothing and keeps the sets`() throws {
        var plan = RoutinePlan(title: "Legs", items: [.init(name: "Back Squat", muscle: "quads", target: .init(sets: 5, reps: 5), rest: 180), .init(name: "Box Jump", muscle: "quads", target: .init(sets: 3, reps: 3))])
        var seen: Set<String> = ["Back Squat"]
        for _ in 0..<3 {
            let next = try #require(plan.swap(plan.items[0].id))
            #expect(seen.insert(next.name).inserted && next.muscle == "quads" && next.target.sets == 5 && next.rest == 180 && next.id == plan.items[0].id)
            #expect(next.movement.pattern == plan.items[0].movement.pattern)
            plan.items[0] = next
        }
        #expect(plan.swap(plan.items[1].id).map { ExerciseCatalog.kind($0.name) } == .plyometric)
        #expect(plan.swap(UUID()) == nil)
        if let home = plan.swap(plan.items[0].id, equipment: [.dumbbell]) { #expect(ExerciseCatalog[home.name]?.equipment.subtracting([.bodyweight, .dumbbell]).isEmpty == true) }
    }

    @Test func `The request names what isn't rested, the gym and the session so far`() {
        let current = RoutinePlan(title: "Push", items: [.init(name: "Dip", muscle: "chest", target: .init(sets: 3, reps: 10)), .init(name: "Plank", muscle: "core", target: .init(sets: 2, reps: nil, seconds: 40))])
        let text = RoutineReading.message("Make it shorter", current: current, context: .init(exercises: ["Bench Press"], equipment: [.dumbbell, .bench]))
        #expect(text.contains("They often do: Bench Press.") && text.contains("Their gym has: bench, dumbbell.") && text.contains("Dip 3 x 10; Plank 2 x 40 s") && text.hasSuffix("Make it shorter"))
        #expect(RoutineReading.message("", context: .init()) == "They want a session for today.")
    }

    @Test func `A session that started empty is named after what was trained`() {
        #expect(SessionName.from([:]) == "Workout" && SessionName.from(["chest": 0]) == "Workout")
        #expect(SessionName.from(["chest": 6, "triceps": 3]) == "Push" && SessionName.from(["back": 4, "biceps": 3]) == "Pull" && SessionName.from(["quads": 5, "calves": 2]) == "Legs")
        #expect(SessionName.from(["chest": 4, "back": 4]) == "Upper body" && SessionName.from(["quads": 4, "back": 4]) == "Full body" && SessionName.from(["back": 4]) == "Back")
        #expect(SessionName.from(["chest": 8, "quads": 1]) == "Chest" && SessionName.from(["core": 3]) == "Core")
    }

    // MARK: - Commands and suggestions

    @Test func `A slash lists the commands that fit, and a space picks one`() {
        #expect(ChatCommand.matches("/") == ChatCommand.allCases && ChatCommand.matches("food") == nil)
        #expect(ChatCommand.matches("/fo") == [.food] && ChatCommand.matches("/w")?.first == .workout && ChatCommand.matches("/WATER") == [.drink] && ChatCommand.matches("/zzz") == [])
        #expect(ChatCommand.split("/food two eggs")?.command == .food && ChatCommand.split("/food two eggs")?.rest == "two eggs")
        #expect(ChatCommand.split("/coffee ")?.command == .drink && ChatCommand.split("/coffee ")?.rest == "")
        #expect(ChatCommand.split("/zzz two") == nil && ChatCommand.split("food two") == nil && ChatCommand.split("/food") == nil)
        #expect(Set(ChatCommand.allCases.compactMap(\.kind)) == Set(LogKind.allCases))
        #expect(ChatCommand.allCases.allSatisfy { !$0.title.isEmpty && !$0.detail.isEmpty && !$0.symbol.isEmpty })
    }

    @Test func `Suggestions take turns between logging, planning and asking, and fit the person`() {
        var facts = ChatIdeas.Facts(hour: 8, mass: .lb, miles: true, meals: ["Greek yogurt with honey", "BLT"], lift: "Front Squat", questions: ["Is my Front Squat going up?"])
        let ideas = ChatIdeas.all(facts)
        #expect(ideas.prefix(3) == ["Had greek yogurt with honey", ChatIdeas.routines[0], "Is my Front Squat going up?"])
        #expect(ideas.contains("Slept 7 h 30") && ideas.contains { $0.contains("Front Squat 3x8 at 135 lb") } && Set(ideas).count == ideas.count)
        facts.hasNight = true
        #expect(!ChatIdeas.all(facts).contains { $0.hasPrefix("Slept") })
        #expect(LogKind.allCases.allSatisfy { !ChatIdeas.of($0, facts).isEmpty && !ChatIdeas.of($0, .init()).isEmpty })
    }

    @Test func `Every suggestion for a log is understood as one`() {
        for hour in [8, 13, 20] {
            let facts = ChatIdeas.Facts(hour: hour, meals: ["Greek yogurt", "BLT"])
            for kind in [LogKind.food, .workout, .drink, .sleep] { for idea in ChatIdeas.of(kind, facts) { #expect(LogKind.isEntry(idea), "\(idea)") } }
        }
    }
}
