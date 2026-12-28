import Foundation

// One type for each row the new stores read or write. The names match the database.

enum Tables {
    // MARK: Private logs

    struct JournalRow: Codable, Equatable, Sendable {
        var id: UUID, day: DayStamp, tag: String, level: Int? = nil, region: String? = nil, note: String? = nil, editedAt: Date
        enum CodingKeys: String, CodingKey { case id, day, tag, level, region, note, editedAt = "edited_at" }
    }
    static let journal = RemoteTable<JournalRow>(name: "journal_entries", columns: "id,day,tag,level,region,note,edited_at", order: "day,id", key: "user_id,day,tag")

    struct JournalDayRow: Codable, Equatable, Sendable {
        var day: DayStamp, editedAt: Date
        enum CodingKeys: String, CodingKey { case day, editedAt = "edited_at" }
    }
    static let journalDays = RemoteTable<JournalDayRow>(name: "journal_days", columns: "day,edited_at", order: "day", key: "user_id,day")

    struct IntakeRow: Codable, Equatable, Sendable {
        var id: UUID, kind: String, amount: Double, name: String? = nil, loggedAt: Date, editedAt: Date
        enum CodingKeys: String, CodingKey { case id, kind, amount, name, loggedAt = "logged_at", editedAt = "edited_at" }
    }
    static let intake = RemoteTable<IntakeRow>(name: "intake_logs", columns: "id,kind,amount,name,logged_at,edited_at", order: "logged_at,id")

    struct WeightRow: Codable, Equatable, Sendable {
        var id: UUID, day: DayStamp, kg: Double, source: String, editedAt: Date
        enum CodingKeys: String, CodingKey { case id, day, kg, source, editedAt = "edited_at" }
    }
    static let weights = RemoteTable<WeightRow>(name: "body_weights", columns: "id,day,kg,source,edited_at", order: "day,id", key: "user_id,day,source")

    struct FoodDayRow: Codable, Equatable, Sendable {
        var day: DayStamp, isComplete: Bool, editedAt: Date
        enum CodingKeys: String, CodingKey { case day, isComplete = "is_complete", editedAt = "edited_at" }
    }
    static let foodDays = RemoteTable<FoodDayRow>(name: "nutrition_days", columns: "day,is_complete,edited_at", order: "day", key: "user_id,day")

    struct ExtrasRow: Codable, Equatable, Sendable {
        var workoutId: UUID, effort: Double? = nil, song: String? = nil, vibe: String? = nil, shoeId: UUID? = nil, gymId: UUID? = nil, brickId: UUID? = nil, leg: Int? = nil, swim: SwimDetail? = nil, editedAt: Date
        enum CodingKeys: String, CodingKey {
            case workoutId = "workout_id", effort, song, vibe, shoeId = "shoe_id", gymId = "gym_id", brickId = "brick_id", leg, swim, editedAt = "edited_at"
        }
    }
    struct SwimDetail: Codable, Equatable, Sendable { var course: Course, lengths: [SwimLength] }
    static let extras = RemoteTable<ExtrasRow>(name: "workout_extras", columns: "workout_id,effort,song,vibe,shoe_id,gym_id,brick_id,leg,swim,edited_at", order: "workout_id", key: "workout_id")

    // MARK: History

    struct WorkoutRow: Codable, Equatable, Sendable {
        var id: UUID, workoutType: String, workoutSubtype: String? = nil, title: String? = nil, startedAt: Date, endedAt: Date? = nil, durationSeconds: Int? = nil
        var caloriesBurned: Double? = nil, appleHealthId: String? = nil
        /// The server sets it with every change.
        var updatedAt: Date? = nil
        enum CodingKeys: String, CodingKey {
            case id, workoutType = "workout_type", workoutSubtype = "workout_subtype", title, startedAt = "started_at", endedAt = "ended_at"
            case durationSeconds = "duration_seconds", caloriesBurned = "calories_burned", appleHealthId = "apple_health_id", updatedAt = "updated_at"
        }
        /// The recorded length, or the time between start and end. Nil when neither is there.
        var seconds: Double? { durationSeconds.map(Double.init) ?? endedAt.map { $0.timeIntervalSince(startedAt) } }
    }
    static let workouts = RemoteTable<WorkoutRow>(name: "workouts", columns: "id,workout_type,workout_subtype,title,started_at,ended_at,duration_seconds,calories_burned,apple_health_id,updated_at", order: "started_at,id")

    struct Parent: Codable, Equatable, Sendable {
        var startedAt: Date
        enum CodingKeys: String, CodingKey { case startedAt = "started_at" }
    }

    struct SetRow: Codable, Equatable, Sendable {
        var id: UUID, workoutId: UUID, exerciseId: UUID, setNumber: Int, weightKg: Double? = nil, weightLb: Double? = nil, reps: Int? = nil, isWarmup: Bool, rpe: Double? = nil, isEachHand: Bool
        var setKind: String? = nil, rir: Double? = nil, seconds: Int? = nil, loadKind: String? = nil, side: String? = nil, setGroup: UUID? = nil, tempo: String? = nil
        var workouts: Parent
        enum CodingKeys: String, CodingKey {
            case id, workoutId = "workout_id", exerciseId = "exercise_id", setNumber = "set_number", weightKg = "weight_kg", weightLb = "weight_lb", reps
            case isWarmup = "is_warmup", rpe, isEachHand = "is_each_hand", setKind = "set_kind", rir, seconds, loadKind = "load_kind", side, setGroup = "set_group", tempo, workouts
        }
    }
    /// The query never relies on the access rules alone, because a friend's shared sets are readable too.
    static let sets = RemoteTable<SetRow>(name: "workout_sets", columns: "id,workout_id,exercise_id,set_number,weight_kg,weight_lb,reps,is_warmup,rpe,is_each_hand,set_kind,rir,seconds,load_kind,side,set_group,tempo,workouts!inner(started_at)", order: "workout_id,set_number,id",
                                          older: "id,workout_id,exercise_id,set_number,weight_kg,weight_lb,reps,is_warmup,rpe,is_each_hand,workouts!inner(started_at)")

    struct ClimbRow: Codable, Equatable, Sendable {
        var id: UUID, workoutId: UUID, gradeSystem: String, grade: String, attempts: Int, result: String, loggedAt: Date
        var climbMode: String? = nil, place: String? = nil, outcome: String? = nil, projectId: UUID? = nil, highPoint: Int? = nil, meters: Double? = nil, note: String? = nil
        enum CodingKeys: String, CodingKey {
            case id, workoutId = "workout_id", gradeSystem = "grade_system", grade, attempts, result, loggedAt = "logged_at"
            case climbMode = "climb_mode", place, outcome, projectId = "project_id", highPoint = "high_point", meters, note
        }
    }
    static let climbs = RemoteTable<ClimbRow>(name: "climbing_logs", columns: "id,workout_id,grade_system,grade,attempts,result,logged_at,climb_mode,place,outcome,project_id,high_point,meters,note", order: "logged_at,id",
                                              older: "id,workout_id,grade_system,grade,attempts,result,logged_at")

    struct RunRow: Codable, Equatable, Sendable {
        struct Workout: Codable, Equatable, Sendable {
            var startedAt: Date, durationSeconds: Int? = nil, appleHealthId: String? = nil, workoutSubtype: String? = nil
            enum CodingKeys: String, CodingKey { case startedAt = "started_at", durationSeconds = "duration_seconds", appleHealthId = "apple_health_id", workoutSubtype = "workout_subtype" }
        }
        var id: UUID, workoutId: UUID, distanceKm: Double, avgPaceSecPerKm: Int? = nil, avgHeartRate: Int? = nil, maxHeartRate: Int? = nil, elevationGainM: Double? = nil, workouts: Workout
        enum CodingKeys: String, CodingKey {
            case id, workoutId = "workout_id", distanceKm = "distance_km", avgPaceSecPerKm = "avg_pace_sec_per_km", avgHeartRate = "avg_heart_rate", maxHeartRate = "max_heart_rate"
            case elevationGainM = "elevation_gain_m", workouts
        }
    }
    static let runs = RemoteTable<RunRow>(name: "run_details", columns: "id,workout_id,distance_km,avg_pace_sec_per_km,avg_heart_rate,max_heart_rate,elevation_gain_m,workouts!inner(started_at,duration_seconds,apple_health_id,workout_subtype)", order: "id")

    struct MealRow: Codable, Equatable, Sendable {
        var id: UUID, mealType: String, description: String, calories: Int? = nil, proteinG: Double? = nil, carbsG: Double? = nil, fatG: Double? = nil, fiberG: Double? = nil, loggedAt: Date
        enum CodingKeys: String, CodingKey {
            case id, mealType = "meal_type", description, calories, proteinG = "protein_g", carbsG = "carbs_g", fatG = "fat_g", fiberG = "fiber_g", loggedAt = "logged_at"
        }
    }
    static let meals = RemoteTable<MealRow>(name: "food_logs", columns: "id,meal_type,description,calories,protein_g,carbs_g,fat_g,fiber_g,logged_at", order: "logged_at,id")

    // The same tables for saving. They name the owner, because these older tables don't fill it in.

    struct WorkoutWrite: Codable, Equatable, Sendable {
        var id: UUID, userId: UUID, workoutType: String, workoutSubtype: String? = nil, title: String? = nil, startedAt: Date, endedAt: Date, durationSeconds: Int
        var appleHealthId: String? = nil
        enum CodingKeys: String, CodingKey {
            case id, userId = "user_id", workoutType = "workout_type", workoutSubtype = "workout_subtype", title, startedAt = "started_at", endedAt = "ended_at", durationSeconds = "duration_seconds"
            case appleHealthId = "apple_health_id"
        }
    }
    static let workoutWrites = RemoteTable<WorkoutWrite>(name: "workouts", columns: "id,user_id,workout_type,workout_subtype,title,started_at,ended_at,duration_seconds,apple_health_id", order: "id")

    struct SetWrite: Codable, Equatable, Sendable {
        var id: UUID, workoutId: UUID, exerciseId: UUID, setNumber: Int, weightKg: Double? = nil, weightLb: Double? = nil, reps: Int? = nil, isWarmup: Bool, isEachHand: Bool
        var setKind: String, rir: Double? = nil, seconds: Int? = nil, loadKind: String, side: String, setGroup: UUID? = nil, tempo: String? = nil
        enum CodingKeys: String, CodingKey {
            case id, workoutId = "workout_id", exerciseId = "exercise_id", setNumber = "set_number", weightKg = "weight_kg", weightLb = "weight_lb", reps
            case isWarmup = "is_warmup", isEachHand = "is_each_hand", setKind = "set_kind", rir, seconds, loadKind = "load_kind", side, setGroup = "set_group", tempo
        }
    }
    static let setWrites = RemoteTable<SetWrite>(name: "workout_sets", columns: "id,workout_id,exercise_id,set_number,weight_kg,weight_lb,reps,is_warmup,is_each_hand,set_kind,rir,seconds,load_kind,side,set_group,tempo", order: "id")

    struct ClimbWrite: Codable, Equatable, Sendable {
        var id: UUID, workoutId: UUID, userId: UUID, gradeSystem: String, grade: String, attempts: Int, result: String, loggedAt: Date
        var climbMode: String? = nil, place: String? = nil, outcome: String, projectId: UUID? = nil, highPoint: Int? = nil, meters: Double? = nil
        enum CodingKeys: String, CodingKey {
            case id, workoutId = "workout_id", userId = "user_id", gradeSystem = "grade_system", grade, attempts, result, loggedAt = "logged_at"
            case climbMode = "climb_mode", place, outcome, projectId = "project_id", highPoint = "high_point", meters
        }
    }
    static let climbWrites = RemoteTable<ClimbWrite>(name: "climbing_logs", columns: "id,workout_id,user_id,grade_system,grade,attempts,result,logged_at,climb_mode,place,outcome,project_id,high_point,meters", order: "id")

    struct RunWrite: Codable, Equatable, Sendable {
        var workoutId: UUID, distanceKm: Double, avgPaceSecPerKm: Int? = nil
        enum CodingKeys: String, CodingKey { case workoutId = "workout_id", distanceKm = "distance_km", avgPaceSecPerKm = "avg_pace_sec_per_km" }
    }
    static let runWrites = RemoteTable<RunWrite>(name: "run_details", columns: "workout_id,distance_km,avg_pace_sec_per_km", order: "workout_id", key: "workout_id")

    struct MealWrite: Codable, Equatable, Sendable {
        var id: UUID, userId: UUID, mealType: String, description: String, calories: Int? = nil, proteinG: Double? = nil, carbsG: Double? = nil, fatG: Double? = nil, fiberG: Double? = nil
        var sugarG: Double? = nil, sodiumMg: Double? = nil, saturatedFatG: Double? = nil, aiAnalysis: String? = nil, loggedAt: Date
        enum CodingKeys: String, CodingKey {
            case id, userId = "user_id", mealType = "meal_type", description, calories, proteinG = "protein_g", carbsG = "carbs_g", fatG = "fat_g", fiberG = "fiber_g"
            case sugarG = "sugar_g", sodiumMg = "sodium_mg", saturatedFatG = "saturated_fat_g", aiAnalysis = "ai_analysis", loggedAt = "logged_at"
        }
    }
    static let mealWrites = RemoteTable<MealWrite>(name: "food_logs", columns: "id,user_id,meal_type,description,calories,protein_g,carbs_g,fat_g,fiber_g,sugar_g,sodium_mg,saturated_fat_g,ai_analysis,logged_at", order: "id")

    struct NoteRow: Codable, Equatable, Sendable {
        var exerciseId: UUID, userId: UUID, noteText: String
        enum CodingKeys: String, CodingKey { case exerciseId = "exercise_id", userId = "user_id", noteText = "note_text" }
    }
    static let notes = RemoteTable<NoteRow>(name: "exercise_notes", columns: "exercise_id,user_id,note_text", order: "exercise_id", key: "exercise_id,user_id")

    struct ExerciseRow: Codable, Equatable, Sendable {
        var id: UUID, name: String, muscleGroup: String, category: String
        enum CodingKeys: String, CodingKey { case id, name, muscleGroup = "muscle_group", category }
        var movement: Movement { Movement(name: name, muscle: muscleGroup, category: category) }
    }
    static let exercises = RemoteTable<ExerciseRow>(name: "exercises", columns: "id,name,muscle_group,category", order: "name,id")

    /// An exercise the person added. Only its owner can read it.
    struct ExerciseWrite: Codable, Equatable, Sendable {
        var id: UUID, name: String, muscleGroup: String, category: String, isDefault: Bool, createdBy: UUID
        enum CodingKeys: String, CodingKey { case id, name, muscleGroup = "muscle_group", category, isDefault = "is_default", createdBy = "created_by" }
    }
    static let exerciseWrites = RemoteTable<ExerciseWrite>(name: "exercises", columns: "id,name,muscle_group,category,is_default,created_by", order: "id")

    // MARK: Sharing and coaching

    struct GrantRow: Codable, Equatable, Sendable {
        var ownerId: UUID, viewerId: UUID, role: SharingRole, metric: String, status: String, requestedAt: Date, answeredAt: Date? = nil
        enum CodingKeys: String, CodingKey { case ownerId = "owner_id", viewerId = "viewer_id", role, metric, status, requestedAt = "requested_at", answeredAt = "answered_at" }
    }
    static let grants = RemoteTable<GrantRow>(name: "sharing_grants", columns: "owner_id,viewer_id,role,metric,status,requested_at,answered_at", order: "owner_id,viewer_id,role,metric")

    struct SharingEventRow: Codable, Equatable, Identifiable, Sendable {
        var id: Int, viewerId: UUID? = nil, actorId: UUID? = nil, role: String, metric: String, status: String, happenedAt: Date
        enum CodingKeys: String, CodingKey { case id, viewerId = "viewer_id", actorId = "actor_id", role, metric, status, happenedAt = "happened_at" }
    }
    static let sharingEvents = RemoteTable<SharingEventRow>(name: "sharing_events", columns: "id,viewer_id,actor_id,role,metric,status,happened_at", order: "happened_at.desc,id.desc")

    struct CommentRow: Codable, Equatable, Identifiable, Sendable {
        var id: UUID, athleteId: UUID, authorId: UUID, anchor: String, anchorId: UUID? = nil, anchorDay: DayStamp? = nil, body: String, createdAt: Date, readAt: Date? = nil
        enum CodingKeys: String, CodingKey {
            case id, athleteId = "athlete_id", authorId = "author_id", anchor, anchorId = "anchor_id", anchorDay = "anchor_day", body, createdAt = "created_at", readAt = "read_at"
        }
    }
    static let comments = RemoteTable<CommentRow>(name: "item_comments", columns: "id,athlete_id,author_id,anchor,anchor_id,anchor_day,body,created_at,read_at", order: "created_at.desc,id", readOnly: ["created_at", "read_at"], isInsertOnly: true)

    struct CheckInRow: Codable, Equatable, Identifiable, Sendable {
        var id: UUID, athleteId: UUID, coachId: UUID, weekStart: DayStamp, energy: Int? = nil, soreness: Int? = nil, stress: Int? = nil, wins: String? = nil, struggles: String? = nil, question: String? = nil
        var sentAt: Date? = nil, reply: String? = nil, repliedAt: Date? = nil
        enum CodingKeys: String, CodingKey {
            case id, athleteId = "athlete_id", coachId = "coach_id", weekStart = "week_start", energy, soreness, stress, wins, struggles, question
            case sentAt = "sent_at", reply, repliedAt = "replied_at"
        }
    }
    static let checkIns = RemoteTable<CheckInRow>(name: "check_ins", columns: "id,athlete_id,coach_id,week_start,energy,soreness,stress,wins,struggles,question,sent_at,reply,replied_at", order: "week_start.desc,id", key: "athlete_id,coach_id,week_start", readOnly: ["sent_at", "reply", "replied_at"])

    struct TargetRow: Codable, Equatable, Identifiable, Sendable {
        var id: UUID, athleteId: UUID, coachId: UUID, kind: String, payload: JSONText, status: String, createdAt: Date? = nil
        enum CodingKeys: String, CodingKey { case id, athleteId = "athlete_id", coachId = "coach_id", kind, payload, status, createdAt = "created_at" }
    }
    static let targets = RemoteTable<TargetRow>(name: "coach_targets", columns: "id,athlete_id,coach_id,kind,payload,status,created_at", order: "created_at.desc,id", readOnly: ["created_at"], isInsertOnly: true)

    // MARK: Friends

    struct ChallengeRow: Codable, Equatable, Identifiable, Sendable {
        var id: UUID, creatorId: UUID, title: String, metric: Challenge.Metric, goal: Double? = nil, zone: String, startsAt: Date, endsAt: Date
        enum CodingKeys: String, CodingKey { case id, creatorId = "creator_id", title, metric, goal, zone, startsAt = "starts_at", endsAt = "ends_at" }
        var challenge: Challenge { Challenge(id: id, title: title, metric: metric, starts: startsAt, ends: endsAt, goal: goal) }
    }
    static let challenges = RemoteTable<ChallengeRow>(name: "challenges", columns: "id,creator_id,title,metric,goal,zone,starts_at,ends_at", order: "ends_at.desc,id", isInsertOnly: true)

    struct MemberRow: Codable, Equatable, Sendable {
        var challengeId: UUID, userId: UUID, status: String
        enum CodingKeys: String, CodingKey { case challengeId = "challenge_id", userId = "user_id", status }
    }
    static let members = RemoteTable<MemberRow>(name: "challenge_members", columns: "challenge_id,user_id,status", order: "challenge_id,user_id", key: "challenge_id,user_id", isInsertOnly: true)

    struct InviteRow: Codable, Equatable, Identifiable, Sendable {
        var id: UUID, hostId: UUID, guestId: UUID, discipline: Discipline, place: String? = nil, note: String? = nil, startsAt: Date, status: String
        enum CodingKeys: String, CodingKey { case id, hostId = "host_id", guestId = "guest_id", discipline, place, note, startsAt = "starts_at", status }
    }
    static let invites = RemoteTable<InviteRow>(name: "session_invites", columns: "id,host_id,guest_id,discipline,place,note,starts_at,status", order: "starts_at,id", isInsertOnly: true)

    struct StoryRow: Codable, Equatable, Identifiable, Sendable {
        var id: UUID, userId: UUID, imagePath: String, caption: String? = nil, discipline: Discipline? = nil, createdAt: Date, expiresAt: Date
        enum CodingKeys: String, CodingKey { case id, userId = "user_id", imagePath = "image_path", caption, discipline, createdAt = "created_at", expiresAt = "expires_at" }
    }
    static let stories = RemoteTable<StoryRow>(name: "stories", columns: "id,user_id,image_path,caption,discipline,created_at,expires_at", order: "created_at.desc,id", readOnly: ["created_at", "expires_at"], isInsertOnly: true)

    struct ReactionRow: Codable, Equatable, Sendable {
        var userId: UUID, itemKind: String, itemId: UUID, kind: String
        enum CodingKeys: String, CodingKey { case userId = "user_id", itemKind = "item_kind", itemId = "item_id", kind }
    }
    static let reactions = RemoteTable<ReactionRow>(name: "reactions", columns: "user_id,item_kind,item_id,kind", order: "item_id,user_id", key: "user_id,item_kind,item_id")

    struct NudgeRow: Codable, Equatable, Identifiable, Sendable {
        var id: UUID, fromUser: UUID, toUser: UUID, kind: String, createdAt: Date
        enum CodingKeys: String, CodingKey { case id, fromUser = "from_user", toUser = "to_user", kind, createdAt = "created_at" }
    }
    static let nudges = RemoteTable<NudgeRow>(name: "nudges", columns: "id,from_user,to_user,kind,created_at", order: "created_at.desc,id")

    struct ReportRow: Codable, Equatable, Sendable {
        enum Kind: String, Codable, CaseIterable, Sendable { case story, comment, message, challenge, invite, profile }
        enum Reason: String, Codable, CaseIterable, Sendable { case spam, harassment, inappropriate, other }
        var id: UUID, subjectId: UUID, kind: Kind, itemId: UUID? = nil, reason: Reason, note: String? = nil
        enum CodingKeys: String, CodingKey { case id, subjectId = "subject_id", kind, itemId = "item_id", reason, note }
    }
    static let reports = RemoteTable<ReportRow>(name: "content_reports", columns: "id,subject_id,kind,item_id,reason,note", order: "id", isWriteOnly: true)

    struct BlockRow: Codable, Equatable, Sendable {
        var blockerId: UUID, blockedId: UUID
        enum CodingKeys: String, CodingKey { case blockerId = "blocker_id", blockedId = "blocked_id" }
    }
    static let blocks = RemoteTable<BlockRow>(name: "blocked_people", columns: "blocker_id,blocked_id", order: "blocked_id", key: "blocker_id,blocked_id", isInsertOnly: true)

    // MARK: Wearables

    struct ConnectionRow: Codable, Equatable, Sendable {
        var provider: String, status: String, connectedAt: Date, lastSyncAt: Date? = nil
        /// When the person agreed that Atlas keeps their WHOOP days, and what they allowed on top.
        var consentedAt: Date? = nil, askAt: Date? = nil, assistantsAt: Date? = nil
        var heightCm: Double? = nil, weightKg: Double? = nil, maxHeartRate: Double? = nil
        enum CodingKeys: String, CodingKey {
            case provider, status, connectedAt = "connected_at", lastSyncAt = "last_sync_at", consentedAt = "consented_at", askAt = "ask_at", assistantsAt = "assistants_at"
            case heightCm = "height_cm", weightKg = "weight_kg", maxHeartRate = "max_heart_rate"
        }
    }
    static let connections = RemoteTable<ConnectionRow>(name: "wearable_connections", columns: "provider,status,connected_at,last_sync_at,consented_at,ask_at,assistants_at,height_cm,weight_kg,max_heart_rate", order: "provider",
                                                        older: "provider,status,connected_at,last_sync_at")

    struct WearableDayRow: Codable, Equatable, Sendable {
        var provider: String, day: DayStamp, hrvRmssdMs: Double? = nil, restingHeartRate: Double? = nil, recoveryScore: Double? = nil, sleepHours: Double? = nil, respiratoryRate: Double? = nil, isCalibrating: Bool
        var asleepFrom: Date? = nil, awakeAt: Date? = nil, lightMinutes: Double? = nil, deepMinutes: Double? = nil, remMinutes: Double? = nil, awakeMinutes: Double? = nil, disturbances: Int? = nil
        /// WHOOP's own scores in percent, next to the hours it asked for.
        var sleepNeedHours: Double? = nil, sleepPerformance: Double? = nil, sleepConsistency: Double? = nil, sleepEfficiency: Double? = nil
        var bloodOxygen: Double? = nil, skinTemperatureC: Double? = nil
        /// Of the day that began with this night.
        var strain: Double? = nil, energyKcal: Double? = nil, steps: Int? = nil
        enum CodingKeys: String, CodingKey {
            case provider, day, hrvRmssdMs = "hrv_rmssd_ms", restingHeartRate = "resting_heart_rate", recoveryScore = "recovery_score", sleepHours = "sleep_hours"
            case respiratoryRate = "respiratory_rate", isCalibrating = "is_calibrating", asleepFrom = "asleep_from", awakeAt = "awake_at"
            case lightMinutes = "light_minutes", deepMinutes = "deep_minutes", remMinutes = "rem_minutes", awakeMinutes = "awake_minutes", disturbances
            case sleepNeedHours = "sleep_need_hours", sleepPerformance = "sleep_performance", sleepConsistency = "sleep_consistency", sleepEfficiency = "sleep_efficiency"
            case bloodOxygen = "blood_oxygen", skinTemperatureC = "skin_temperature_c", strain, energyKcal = "energy_kcal", steps
        }
    }
    static let wearableDays = RemoteTable<WearableDayRow>(name: "wearable_days", columns: "provider,day,hrv_rmssd_ms,resting_heart_rate,recovery_score,sleep_hours,respiratory_rate,is_calibrating,asleep_from,awake_at,light_minutes,deep_minutes,rem_minutes,awake_minutes,disturbances,sleep_need_hours,sleep_performance,sleep_consistency,sleep_efficiency,blood_oxygen,skin_temperature_c,strain,energy_kcal,steps", order: "day,provider",
                                                          older: "provider,day,hrv_rmssd_ms,resting_heart_rate,recovery_score,sleep_hours,respiratory_rate,is_calibrating")

    struct WearableWorkoutRow: Codable, Equatable, Sendable {
        var id: UUID, sport: String? = nil, startedAt: Date, endedAt: Date, strain: Double? = nil, averageHeartRate: Double? = nil, energyKcal: Double? = nil, distanceM: Double? = nil
        var maxHeartRate: Double? = nil, zoneMinutes: [Double]? = nil, climbedM: Double? = nil
        enum CodingKeys: String, CodingKey {
            case id, sport, startedAt = "started_at", endedAt = "ended_at", strain, averageHeartRate = "average_heart_rate", energyKcal = "energy_kcal", distanceM = "distance_m"
            case maxHeartRate = "max_heart_rate", zoneMinutes = "zone_minutes", climbedM = "climbed_m"
        }
    }
    /// A key for an assistant outside the app. Nobody can read its hash back, so the hash isn't a column here.
    struct AssistantKeyRow: Codable, Equatable, Identifiable, Sendable {
        var id: UUID, name: String, sharesHealth: Bool, createdAt: Date, lastUsedAt: Date? = nil
        enum CodingKeys: String, CodingKey { case id, name, sharesHealth = "shares_health", createdAt = "created_at", lastUsedAt = "last_used_at" }
    }
    static let assistantKeys = RemoteTable<AssistantKeyRow>(name: "assistant_keys", columns: "id,name,shares_health,created_at,last_used_at", order: "created_at,id")

    static let wearableWorkouts = RemoteTable<WearableWorkoutRow>(name: "wearable_workouts", columns: "id,sport,started_at,ended_at,strain,average_heart_rate,energy_kcal,distance_m,max_heart_rate,zone_minutes,climbed_m", order: "started_at,id",
                                                                  older: "id,sport,started_at,ended_at,strain,average_heart_rate,energy_kcal,distance_m")
}
