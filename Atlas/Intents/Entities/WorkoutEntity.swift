import AppIntents
import CoreSpotlight
import Foundation

struct WorkoutEntity: AppEntity, IndexedEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(
        name: "Workout",
        numericFormat: "\(placeholder: .int) workouts"
    )
    static let defaultQuery = WorkoutEntityQuery()

    /// A single logged set.
    ///
    /// Weights are pounds — the canonical storage unit, and what the volume figure in the
    /// indexed description already reports — so Spotlight text stays internally consistent
    /// regardless of the user's display preference.
    struct SetDetail: Sendable, Hashable {
        let weightLb: Double?
        let reps: Int?
        let rpe: Double?

        init(weightLb: Double? = nil, reps: Int? = nil, rpe: Double? = nil) {
            self.weightLb = weightLb
            self.reps = reps
            self.rpe = rpe
        }

        /// e.g. `155 lb × 8 @ RPE 8`, or `× 12` for an unloaded movement.
        var text: String {
            var parts: [String] = []
            if let weightLb, weightLb > 0 { parts.append(Self.weightText(weightLb)) }
            if let reps { parts.append("× \(reps)") }
            if parts.isEmpty { parts.append("logged") }
            var text = parts.joined(separator: " ")
            if let rpe { text += " @ RPE \(Self.trim(rpe))" }
            return text
        }

        static func weightText(_ lb: Double) -> String {
            "\(trim(lb)) lb"
        }

        private static func trim(_ value: Double) -> String {
            value.truncatingRemainder(dividingBy: 1) == 0
                ? "\(Int(value))"
                : String(format: "%.1f", value)
        }
    }

    /// One exercise's contribution to a workout, carrying every working set so the semantic
    /// index can answer set-by-set questions ("how was my bench press on July 7") rather than
    /// only reporting a top set.
    struct ExerciseDetail: Sendable, Hashable {
        let name: String
        let sets: [SetDetail]

        init(name: String, sets: [SetDetail]) {
            self.name = name
            self.sets = sets
        }

        var topWeightLb: Double? {
            sets.compactMap(\.weightLb).filter { $0 > 0 }.max()
        }

        /// e.g. `Incline DB Press — 3 sets: 135 lb × 10, 155 lb × 8, 175 lb × 5`
        var indexedSummary: String {
            guard !sets.isEmpty else { return name }
            let list = sets.map(\.text).joined(separator: ", ")
            return "\(name) — \(sets.count) set\(sets.count == 1 ? "" : "s"): \(list)"
        }
    }

    /// One logged climb from `climbing_logs`.
    struct ClimbDetail: Sendable, Hashable {
        let grade: String
        let gradeSystem: String
        let attempts: Int
        let result: String   // project | send | flash

        init(grade: String, gradeSystem: String, attempts: Int, result: String) {
            self.grade = grade
            self.gradeSystem = gradeSystem
            self.attempts = attempts
            self.result = result
        }

        /// A flash is a send on the first go; a project is unsent.
        var isSend: Bool { result == "send" || result == "flash" }

        var baseGrade: String { ClimbingGradeSystem.baseGrade(grade) }

        /// Only compare it within one grade system.
        var rank: Int? { ClimbingGradeSystem(rawValue: gradeSystem)?.rank(of: grade) }

        /// The hardest climb of each grade system, with the most climbed system first.
        /// Gym colors have no order, so they are left out.
        static func hardest<Climb>(_ climbs: [Climb], _ detail: (Climb) -> ClimbDetail) -> [Climb] {
            let ranked = climbs.filter {
                ClimbingGradeSystem(rawValue: detail($0).gradeSystem)?.isScale == true && detail($0).rank != nil
            }
            return Dictionary(grouping: ranked) { detail($0).gradeSystem }
                .sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }
                .compactMap { $0.value.max { (detail($0).rank ?? 0) < (detail($1).rank ?? 0) } }
        }

        /// e.g. `V4 flash (1 attempt)`
        var text: String {
            "\(grade) \(result) (\(attempts) attempt\(attempts == 1 ? "" : "s"))"
        }
    }

    /// Run metrics from `run_details`. Distance stays in kilometres — the stored unit — for the
    /// same reason weights stay in pounds: the index shouldn't depend on a display preference.
    struct RunDetail: Sendable, Hashable {
        let distanceKm: Double
        let avgPaceSecPerKm: Int?
        let avgHeartRate: Int?
        let maxHeartRate: Int?
        let elevationGainM: Double?

        init(
            distanceKm: Double,
            avgPaceSecPerKm: Int? = nil,
            avgHeartRate: Int? = nil,
            maxHeartRate: Int? = nil,
            elevationGainM: Double? = nil
        ) {
            self.distanceKm = distanceKm
            self.avgPaceSecPerKm = avgPaceSecPerKm
            self.avgHeartRate = avgHeartRate
            self.maxHeartRate = maxHeartRate
            self.elevationGainM = elevationGainM
        }

        /// e.g. `5.2 km at 6:10 per km, average heart rate 152, 45 m elevation gain`
        var text: String {
            var parts = [String(format: "%.2f km", distanceKm)]
            if let avgPaceSecPerKm { parts.append("at \(Self.paceText(avgPaceSecPerKm))") }
            if let avgHeartRate { parts.append("average heart rate \(avgHeartRate)") }
            if let maxHeartRate { parts.append("max heart rate \(maxHeartRate)") }
            if let elevationGainM, elevationGainM > 0 {
                parts.append("\(Int(elevationGainM.rounded())) m elevation gain")
            }
            return parts.joined(separator: ", ")
        }

        static func paceText(_ secondsPerKm: Int) -> String {
            String(format: "%d:%02d per km", secondsPerKm / 60, secondsPerKm % 60)
        }
    }

    let id: UUID

    @Property(indexingKey: \.displayName)
    var title: String

    @Property
    var workoutType: String

    @Property(indexingKey: \.contentCreationDate)
    var date: Date

    @Property
    var durationSeconds: Int

    @Property
    var exerciseNames: [String]

    /// Per-exercise set/rep/weight lines — the detail Spotlight and Shortcuts show.
    @Property
    var exerciseSummaries: [String]

    /// Per-climb lines, e.g. `V4 flash (1 attempt)`.
    @Property
    var climbSummaries: [String]

    /// Hardest grade actually sent (not projected) in this session, if any.
    @Property
    var hardestSendGrade: String?

    /// Run metrics as a single readable line, when this workout has them.
    @Property
    var runSummary: String?

    @Property
    var totalSets: Int

    @Property
    var totalVolumeLb: Double

    @Property(indexingKey: \.contentDescription)
    var searchDescription: String

    @Property(indexingKey: \.keywords)
    var keywords: [String]

    init(
        id: UUID,
        title: String,
        workoutType: String,
        date: Date,
        durationSeconds: Int,
        exercises: [ExerciseDetail],
        totalSets: Int,
        totalVolumeLb: Double,
        climbs: [ClimbDetail] = [],
        run: RunDetail? = nil
    ) {
        self.id = id
        self.title = title
        self.workoutType = workoutType
        self.date = date
        self.durationSeconds = durationSeconds
        self.exerciseNames = exercises.map(\.name)
        self.exerciseSummaries = exercises.map(\.indexedSummary)
        self.climbSummaries = climbs.map(\.text)
        self.hardestSendGrade = ClimbDetail.hardest(climbs.filter(\.isSend)) { $0 }.first?.baseGrade
        self.runSummary = run?.text
        self.totalSets = totalSets
        self.totalVolumeLb = totalVolumeLb
        self.searchDescription = Self.makeSearchDescription(
            title: title,
            workoutType: workoutType,
            date: date,
            durationSeconds: durationSeconds,
            exercises: exercises,
            totalSets: totalSets,
            totalVolumeLb: totalVolumeLb,
            climbs: climbs,
            run: run
        )
        // Grades go in as keywords so a bare "V3" search reaches the session.
        self.keywords = [title, workoutType, "workout", "training", "exercise"]
            + exercises.map(\.name)
            + climbs.map(\.baseGrade)
            + (climbs.isEmpty ? [] : ["climbing", "bouldering", "climb", "grade"])
            + (run == nil ? [] : ["run", "running"])
    }

    var displayRepresentation: DisplayRepresentation {
        let relativeDate = date.formatted(.relative(presentation: .named))
        return DisplayRepresentation(
            title: "\(title)",
            subtitle: "\(relativeDate) · \(workoutType)",
            image: .init(systemName: Self.iconName(for: workoutType))
        )
    }

    private static func makeSearchDescription(
        title: String,
        workoutType: String,
        date: Date,
        durationSeconds: Int,
        exercises: [ExerciseDetail],
        totalSets: Int,
        totalVolumeLb: Double,
        climbs: [ClimbDetail],
        run: RunDetail?
    ) -> String {
        let dateText = date.formatted(date: .long, time: .shortened)
        let durationMinutes = max(0, durationSeconds / 60)
        var text = "\(title), \(workoutType), on \(dateText), \(durationMinutes) minutes"

        if let run { text += ". \(run.text)" }

        if !climbs.isEmpty {
            let sends = climbs.filter(\.isSend)
            text += ". \(climbs.count) climb\(climbs.count == 1 ? "" : "s"), \(sends.count) send\(sends.count == 1 ? "" : "s")"
            if let hardest = ClimbDetail.hardest(sends, { $0 }).first?.baseGrade {
                text += ", hardest send \(hardest)"
            }
            text += ". Climbs: \(climbs.map(\.text).joined(separator: ", "))"
        }

        if !exercises.isEmpty {
            let volume = Int(totalVolumeLb.rounded()).formatted()
            text += ". \(totalSets) sets, \(volume) pounds total volume"
            text += ". Exercises: \(exercises.map(\.indexedSummary).joined(separator: "; "))"
        }

        if exercises.isEmpty, climbs.isEmpty, run == nil {
            text += ". No exercises recorded"
        }

        return text + "."
    }

    private static func iconName(for workoutType: String) -> String {
        let normalized = workoutType.lowercased()
        if normalized.contains("run") { return "figure.run" }
        if normalized.contains("swim") { return "figure.pool.swim" }
        if normalized.contains("cycl") { return "figure.outdoor.cycle" }
        if normalized.contains("climb") { return "figure.climbing" }
        if normalized.contains("walk") { return "figure.walk" }
        if normalized.contains("yoga") { return "figure.mind.and.body" }
        return "dumbbell.fill"
    }
}

@available(iOS 27, *)
extension WorkoutEntity: OwnershipProvidingEntity {
    /// A user-owned entity is represented by an empty option set. The explicit flags
    /// are reserved for entities that are shared with other people or public.
    var ownership: EntityOwnership { [] }
}

struct WorkoutEntityQuery: EntityStringQuery, IntentValueQuery {
    func entities(for identifiers: [WorkoutEntity.ID]) async throws -> [WorkoutEntity] {
        let active = await MainActor.run { () -> WorkoutEntity? in
            guard let logger = WorkoutSessionManager.shared.activeLogger,
                  identifiers.contains(logger.entityIdentifier) else { return nil }
            return WorkoutEntity(
                id: logger.entityIdentifier,
                title: logger.sessionName,
                workoutType: logger.workoutType,
                date: logger.startedAt,
                durationSeconds: logger.elapsedSeconds,
                exercises: logger.exercises.map { entry in
                    WorkoutEntity.ExerciseDetail(
                        name: entry.exercise.name,
                        sets: entry.sets.filter(\.hasData).map {
                            WorkoutEntity.SetDetail(weightLb: $0.weightLb, reps: $0.reps)
                        }
                    )
                },
                totalSets: logger.exercises.reduce(0) { $0 + $1.sets.filter(\.hasData).count },
                totalVolumeLb: logger.exercises.flatMap(\.sets).reduce(0) { partial, set in
                    partial + (set.volumeWeightLb ?? 0) * Double(set.reps ?? 0)
                }
            )
        }
        let remaining = identifiers.filter { $0 != active?.id }
        let stored = try await EntityLookup.load { try await AtlasEntityStore.fetchWorkouts(ids: remaining) }
        let entities = stored + [active].compactMap { $0 }
        let byID = Dictionary(entities.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return identifiers.compactMap { byID[$0] }
    }

    func entities(matching string: String) async throws -> [WorkoutEntity] {
        let workouts = try await EntityLookup.load { try await AtlasEntityStore.fetchWorkouts(limit: 100) }
        return workouts.filter {
            AtlasEntityStore.textMatches(
                string,
                fields: [$0.title, $0.workoutType, $0.searchDescription]
                    + $0.exerciseNames
                    + $0.keywords
            )
        }
    }

    func suggestedEntities() async throws -> [WorkoutEntity] {
        await EntityLookup.suggest { try await AtlasEntityStore.fetchWorkouts(limit: 20) }
    }

    /// The general-purpose IntentValueQuery input is a String. The structured
    /// `.searchQuery/.unspecified/.url` input belongs to MediaIntents.AudioSearch
    /// and isn't appropriate for a fitness app.
    func values(for input: String) async throws -> [WorkoutEntity] {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? try await suggestedEntities() : try await entities(matching: trimmed)
    }

}

@available(iOS 27, *)
extension WorkoutEntityQuery: IndexedEntityQuery {
    func reindexEntities(
        for identifiers: [WorkoutEntity.ID],
        indexDescription: CSSearchableIndexDescription
    ) async throws {
        let entities = try await entities(for: identifiers)
        try await AtlasSpotlightIndexer.shared.indexWorkouts(entities)
    }

    func reindexAllEntities(indexDescription: CSSearchableIndexDescription) async throws {
        let since = Calendar.current.date(byAdding: .day, value: -90, to: Date()) ?? .distantPast
        let entities = try await EntityLookup.load { try await AtlasEntityStore.fetchWorkouts(since: since, limit: 500) }
        try await AtlasSpotlightIndexer.shared.indexWorkouts(entities)
    }
}
