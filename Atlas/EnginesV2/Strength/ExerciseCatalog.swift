import Foundation

/// An exercise that Atlas knows. The ones marked as stored are on the server for everyone. Any other gets a row of its own when someone uses it.
struct CatalogExercise: Hashable, Identifiable, Sendable {
    enum Kind: String, CaseIterable, Codable, Sendable { case strength, plyometric, olympic, conditioning, mobility }

    let name: String
    let kind: Kind
    /// In the names the database accepts.
    let muscle: String
    let category: String
    let equipment: Set<Equipment>
    let isStored: Bool
    var id: String { name }
}

/// The library of exercises. Names and groups are written for Atlas from common gym usage.
enum ExerciseCatalog {
    static let all: [CatalogExercise] = read(text)
    private static let byKey = Dictionary(all.map { (ExerciseName.key($0.name), $0) }, uniquingKeysWith: { first, _ in first })

    static subscript(name: String) -> CatalogExercise? { byKey[ExerciseName.key(name)] }

    /// The kind of any exercise. One that someone made counts as strength unless its name says something else.
    static func kind(_ name: String) -> CatalogExercise.Kind {
        if let known = self[name] { return known.kind }
        let words = Set(ExerciseName.words(name))
        if !words.isDisjoint(with: ["jump", "hop", "bound", "bounding", "plyometric", "plyo", "slam", "throw", "toss", "pogo"]), !words.contains("rope"), !words.contains("jack") { return .plyometric }
        if !words.isDisjoint(with: ["stretch", "mobility", "pose"]) { return .mobility }
        if !words.isDisjoint(with: ["clean", "snatch", "jerk"]), !words.contains("grip") { return .olympic }
        return .strength
    }

    /// Every word of the search has to start a word of the name, so "inc db" finds the incline dumbbell press.
    static func matches(_ name: String, _ query: String) -> Bool {
        let wanted = ExerciseName.words(query)
        guard !wanted.isEmpty else { return true }
        let words = ExerciseName.words(name)
        return wanted.allSatisfy { part in words.contains { $0.hasPrefix(part) } } || ExerciseName.key(name).contains(wanted.joined())
    }

    /// "# kind muscle" starts a group. A line has the tools, "iso" for one joint, and the names. A star marks a stored one.
    private static func read(_ text: String) -> [CatalogExercise] {
        var found: [CatalogExercise] = [], kind = CatalogExercise.Kind.strength, muscle = ""
        for line in text.split(separator: "\n") {
            if line.hasPrefix("#") {
                let words = line.split(separator: " ")
                (kind, muscle) = (.init(rawValue: String(words[1])) ?? .strength, String(words[2]))
                continue
            }
            let parts = line.split(separator: ":", maxSplits: 1), head = parts[0].split(separator: " ")
            let tools = Set(head[0].split(separator: "+").compactMap { Equipment(rawValue: String($0)) })
            let category = tools.contains(.cable) ? "cable" : !tools.isDisjoint(with: [.machine, .smith]) ? "machine"
                : tools.isDisjoint(with: [.barbell, .dumbbell, .kettlebell, .sled]) ? "bodyweight" : head.contains("iso") ? "isolation" : "compound"
            for name in parts[1].split(separator: ",") {
                let name = name.trimmingCharacters(in: .whitespaces), isStored = name.hasSuffix("*")
                found.append(.init(name: isStored ? String(name.dropLast()) : name, kind: kind, muscle: muscle, category: category, equipment: tools, isStored: isStored))
            }
        }
        return found
    }

    private static let text = """
    # strength chest
    barbell+bench: Bench Press*, Incline Bench Press*, Decline Bench Press*, Paused Bench Press, Spoto Press, Larsen Press, Reverse-Grip Bench Press
    barbell: Floor Press
    dumbbell+bench: Dumbbell Bench Press*, Incline Dumbbell Press*, Decline Dumbbell Press, Neutral-Grip Dumbbell Press, Single-Arm Dumbbell Bench Press, Dumbbell Squeeze Press
    dumbbell: Dumbbell Floor Press
    dumbbell+bench iso: Dumbbell Fly*, Incline Dumbbell Fly, Decline Dumbbell Fly, Dumbbell Pullover
    cable: Cable Fly*, Low-to-High Cable Fly, High-to-Low Cable Fly, Single-Arm Cable Fly, Cable Chest Press
    machine: Machine Chest Press*, Pec Deck*, Incline Machine Press, Decline Machine Press, Assisted Dip
    smith+bench: Smith Machine Bench Press, Smith Machine Incline Press
    bodyweight: Chest Dip*, Push-Up*, Incline Push-Up, Decline Push-Up, Wide Push-Up, Deficit Push-Up, Archer Push-Up, Knee Push-Up, Weighted Push-Up, Weighted Dip, One-Arm Push-Up, Hand-Release Push-Up
    rings: Ring Push-Up, Ring Dip
    bands: Band Chest Press
    # strength back
    barbell: Deadlift*, Barbell Row*, T-Bar Row*, Pendlay Row, Yates Row, Seal Row, Meadows Row, Rack Pull, Block Pull, Deficit Deadlift, Snatch-Grip Deadlift, Trap Bar Deadlift
    barbell iso: Barbell Shrug
    dumbbell: Dumbbell Row*, Chest-Supported Dumbbell Row, Renegade Row, Kroc Row
    dumbbell iso: Dumbbell Shrug
    kettlebell: Kettlebell Row, Gorilla Row
    cable: Seated Cable Row*, Lat Pulldown*, Face Pull*, Straight-Arm Pulldown*, Wide-Grip Lat Pulldown, Close-Grip Lat Pulldown, Neutral-Grip Lat Pulldown, Reverse-Grip Lat Pulldown, Single-Arm Lat Pulldown, Single-Arm Cable Row, Wide-Grip Cable Row, Kneeling Cable Pullover
    machine: Machine Row*, Chest-Supported Machine Row, High Row Machine, Machine Pullover, Machine Back Extension, Assisted Pull-Up, Assisted Chin-Up
    pullUpBar: Pull-Up*, Chin-Up*, Neutral-Grip Pull-Up, Wide-Grip Pull-Up, Weighted Pull-Up, Weighted Chin-Up, Scapular Pull-Up, Negative Pull-Up, Commando Pull-Up, Archer Pull-Up, Towel Pull-Up, Muscle-Up, Dead Hang, Lock-Off Hold
    rings: Inverted Row, Ring Muscle-Up
    bodyweight: Back Extension, Reverse Hyperextension, Superman Hold
    bands: Band Row, Band Lat Pulldown, Band-Assisted Pull-Up
    # strength shoulders
    barbell: Overhead Press*, Upright Row*, Push Press, Seated Barbell Press, Behind-the-Neck Press, Z Press, Landmine Press, Bradford Press
    dumbbell: Dumbbell Shoulder Press*, Arnold Press*, Seated Dumbbell Press, Single-Arm Dumbbell Press, Cuban Press
    dumbbell iso: Lateral Raise*, Front Raise*, Rear Delt Fly*, Seated Lateral Raise, Leaning Lateral Raise, Lying Rear Delt Raise, Prone Y Raise, Scaption Raise, Dumbbell External Rotation
    kettlebell: Kettlebell Press, Bottoms-Up Kettlebell Press, Kettlebell Halo
    cable: Cable Lateral Raise*, Cable Rear Delt Fly, Cable Front Raise, Cable External Rotation, Cable Internal Rotation, Cable Upright Row
    machine: Machine Shoulder Press*, Machine Lateral Raise, Reverse Pec Deck
    smith: Smith Machine Shoulder Press
    bodyweight: Pike Push-Up, Handstand Push-Up, Wall Handstand Hold, Wall Walk
    bands: Band Pull-Apart, Band External Rotation
    # strength biceps
    barbell iso: Barbell Curl*, Preacher Curl*, EZ-Bar Curl, Reverse Curl, Spider Curl, Drag Curl, Barbell Wrist Curl
    dumbbell iso: Dumbbell Curl*, Hammer Curl*, Incline Dumbbell Curl*, Concentration Curl*, Cross-Body Hammer Curl, Zottman Curl, Dumbbell Preacher Curl, Dumbbell Wrist Curl, Reverse Wrist Curl
    cable: Cable Curl*, Rope Hammer Curl, Bayesian Curl, High Cable Curl
    machine: Machine Curl*, Machine Preacher Curl
    bands: Band Curl
    # strength triceps
    barbell+bench: Close-Grip Bench Press*, JM Press
    barbell iso: Skull Crusher*, EZ-Bar Overhead Extension
    dumbbell iso: Dumbbell Skull Crusher, Dumbbell Overhead Extension, Dumbbell Kickback, Tate Press
    cable: Tricep Pushdown*, Overhead Tricep Extension*, Cable Triceps Kickback, Rope Pushdown, Single-Arm Pushdown, Reverse-Grip Pushdown, Cross-Body Cable Extension
    machine: Machine Tricep Extension*, Machine Dip
    bodyweight: Tricep Dip*, Diamond Push-Up*, Bench Dip, Close-Grip Push-Up, Bodyweight Skull Crusher
    # strength quads
    barbell: Squat*, Front Squat*, High-Bar Squat, Low-Bar Squat, Paused Squat, Tempo Squat, Box Squat, Safety Bar Squat, Zercher Squat, Overhead Squat, Barbell Hack Squat, Barbell Lunge, Barbell Split Squat, Landmine Squat
    dumbbell: Goblet Squat*, Bulgarian Split Squat*, Lunge*, Walking Lunge*, Reverse Lunge, Lateral Lunge, Curtsy Lunge, Deficit Reverse Lunge, Split Squat, Front-Foot-Elevated Split Squat, Heel-Elevated Goblet Squat, Dumbbell Front Squat
    kettlebell: Kettlebell Front Squat
    machine: Hack Squat*, Leg Press*, Leg Extension*, Single-Leg Press, Single-Leg Extension, Pendulum Squat, Belt Squat, V-Squat
    smith: Smith Machine Squat, Smith Machine Split Squat, Smith Machine Lunge
    bodyweight: Bodyweight Squat, Pistol Squat, Shrimp Squat, Sissy Squat, Cossack Squat, Wall Sit, Step-Down, Reverse Nordic Curl
    bands: Spanish Squat, Terminal Knee Extension
    # strength hamstrings
    barbell: Romanian Deadlift*, Stiff-Leg Deadlift*, Good Morning, Seated Good Morning
    dumbbell: Dumbbell Romanian Deadlift, Single-Leg Romanian Deadlift, B-Stance Romanian Deadlift
    machine: Leg Curl*, Lying Leg Curl, Seated Leg Curl, Standing Leg Curl, Single-Leg Curl
    cable: Cable Pull-Through*
    bodyweight: Nordic Hamstring Curl*, Glute Ham Raise*, Sliding Leg Curl, Stability Ball Leg Curl, Hamstring Walkout, Single-Leg Back Extension
    # strength glutes
    barbell: Hip Thrust*, Sumo Deadlift*, Step-Up*, B-Stance Hip Thrust, Barbell Glute Bridge
    kettlebell: Kettlebell Deadlift, Kettlebell Sumo Squat
    machine: Abductor Machine*, Adductor Machine, Machine Hip Thrust, Machine Glute Kickback
    cable: Cable Kickback*, Cable Hip Abduction, Cable Hip Adduction
    bodyweight: Glute Bridge*, Single-Leg Glute Bridge, Single-Leg Hip Thrust, Frog Pump, Side-Lying Hip Abduction, Clamshell, Fire Hydrant, Donkey Kick
    bands: Band Lateral Walk, Monster Walk
    # strength calves
    dumbbell iso: Standing Calf Raise*, Dumbbell Calf Raise
    machine: Seated Calf Raise*, Leg Press Calf Raise*, Machine Standing Calf Raise, Donkey Calf Raise
    smith: Smith Machine Calf Raise
    bodyweight: Single-Leg Calf Raise*, Bent-Knee Calf Raise, Eccentric Heel Drop, Tibialis Raise
    # strength core
    bodyweight: Plank*, Ab Wheel Rollout*, Russian Twist*, Crunch*, Dead Bug*, V-Up*, Side Plank, Weighted Plank, Copenhagen Plank, Plank Shoulder Tap, Hollow Body Hold, Bird Dog, Bicycle Crunch, Reverse Crunch, Sit-Up, Decline Sit-Up, Lying Leg Raise, Flutter Kick, Toe Touch, L-Sit, Dragon Flag, Stir the Pot
    pullUpBar: Hanging Leg Raise*, Hanging Knee Raise, Toes-to-Bar, Windshield Wiper, Front Lever Hold
    cable: Cable Crunch*, Pallof Press*, Cable Woodchop, Low-to-High Cable Woodchop
    machine: Machine Crunch, Captain’s Chair Leg Raise, Machine Torso Rotation
    barbell: Landmine Rotation, Barbell Rollout
    dumbbell iso: Dumbbell Side Bend
    # strength full_body
    kettlebell: Turkish Get-Up, Kettlebell Windmill
    # plyometric quads
    bodyweight: Squat Jump, Countermovement Jump, Tuck Jump, Split Squat Jump, Broad Jump, Star Jump, Single-Leg Hop, Lateral Hop, Hurdle Hop, Rotational Jump
    box: Box Jump, Seated Box Jump, Single-Leg Box Jump, Lateral Box Jump, Depth Drop, Depth Jump, Depth Jump to Broad Jump
    barbell: Barbell Jump Squat, Trap Bar Jump
    dumbbell: Dumbbell Jump Squat, Dumbbell Step-Up Jump
    # plyometric glutes
    bodyweight: Bounding, Single-Leg Bounding, Lateral Bound, Skater Jump, Power Skip
    # plyometric calves
    bodyweight: Pogo Jump, Single-Leg Pogo Jump, Ankle Hop, Line Hop
    # plyometric chest
    bodyweight: Plyometric Push-Up, Clapping Push-Up
    box: Depth Push-Up
    medicineBall: Medicine Ball Chest Pass, Medicine Ball Drop Push-Up
    # plyometric back
    medicineBall: Medicine Ball Slam, Medicine Ball Overhead Throw
    # plyometric core
    medicineBall: Medicine Ball Rotational Throw, Medicine Ball Side Slam, Medicine Ball Sit-Up Throw
    # plyometric full_body
    medicineBall: Medicine Ball Scoop Toss, Medicine Ball Backward Throw, Medicine Ball Squat Throw
    bodyweight: Burpee Broad Jump
    # olympic full_body
    barbell: Power Clean*, Hang Clean*, Clean and Press*, Clean, Clean and Jerk, Hang Power Clean, Clean Pull, Snatch, Power Snatch, Hang Snatch, Snatch Pull, Snatch Balance, Muscle Snatch, Push Jerk, Split Jerk, Barbell High Pull
    dumbbell: Dumbbell Snatch, Dumbbell Clean, Dumbbell Clean and Press
    kettlebell: Kettlebell Clean, Kettlebell Snatch, Kettlebell Clean and Jerk
    # conditioning full_body
    barbell: Thruster*
    dumbbell: Farmer Carry*, Suitcase Carry, Overhead Carry, Devil Press, Man Maker, Dumbbell Thruster
    kettlebell: Kettlebell Swing*, Single-Arm Kettlebell Swing, Front Rack Carry
    sled: Sled Push, Sled Pull, Sled Drag
    medicineBall: Wall Ball
    machine: Rowing Machine, Air Bike, Ski Machine, Stair Climber
    bodyweight: Burpee*, Battle Ropes*, Bear Crawl, Mountain Climber, Jumping Jack, Rope Climb, Sandbag Carry, Tire Flip, Shuttle Run, Hill Sprint, Sprint
    box: Box Step-Over, Burpee Box Jump-Over
    # conditioning calves
    bodyweight: Jump Rope, Double-Under, High Knees, Butt Kick
    # mobility quads
    bodyweight: Hip Flexor Stretch, Couch Stretch, Standing Quad Stretch, Deep Squat Hold
    # mobility glutes
    bodyweight: Pigeon Stretch, Figure Four Stretch, 90/90 Hip Switch, Frog Stretch, Butterfly Stretch
    # mobility hamstrings
    bodyweight: Hamstring Stretch, Seated Forward Fold, Leg Swing
    dumbbell: Jefferson Curl
    # mobility calves
    bodyweight: Calf Stretch, Ankle Rock
    # mobility back
    bodyweight: Cat-Cow, Child’s Pose, Cobra Stretch, Lat Stretch, Thoracic Rotation, Thread the Needle
    # mobility chest
    bodyweight: Doorway Chest Stretch
    # mobility shoulders
    bodyweight: Cross-Body Shoulder Stretch, Wall Slide, Arm Circle
    bands: Band Pass-Through
    # mobility biceps
    bodyweight: Wrist Stretch
    # mobility full_body
    bodyweight: World’s Greatest Stretch, Downward Dog, Inchworm
    """
}
