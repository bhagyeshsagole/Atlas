import Foundation
import Observation

/// One kind of private document, such as a gym profile or a race.
struct RecordKind<Value: Codable & Equatable & Identifiable & Sendable>: Sendable where Value.ID == UUID {
    let name: String
}

extension RecordKind {
    static var gym: RecordKind<GymProfile> { .init(name: "gym_profile") }
    static var climbProject: RecordKind<ClimbProject> { .init(name: "climb_project") }
    static var hangSession: RecordKind<HangSession> { .init(name: "hang_session") }
    static var handCheck: RecordKind<Dated<HandCheck>> { .init(name: "hand_check") }
    static var mode: RecordKind<AthleteMode> { .init(name: "athlete_mode") }
    static var race: RecordKind<RaceEvent> { .init(name: "race") }
    static var raceBudget: RecordKind<Dated<TriathlonBudget>> { .init(name: "race_budget") }
    static var raceFuel: RecordKind<Dated<RaceFuelPlan>> { .init(name: "race_fuel") }
    static var checklist: RecordKind<RaceChecklist> { .init(name: "race_checklist") }
    static var gear: RecordKind<GearItem> { .init(name: "gear") }
    static var shoe: RecordKind<Shoe> { .init(name: "shoe") }
    static var swimTest: RecordKind<SwimTest> { .init(name: "swim_test") }
    static var openWater: RecordKind<OpenWaterSwim> { .init(name: "open_water_swim") }
    static var brick: RecordKind<Brick> { .init(name: "brick") }
    static var mealTemplate: RecordKind<MealTemplate> { .init(name: "meal_template") }
    static var studio: RecordKind<StudioProject> { .init(name: "studio_project") }
    static var progression: RecordKind<OwnGoal> { .init(name: "progression_goal") }
    static var crag: RecordKind<Dated<CragConditions>> { .init(name: "crag_conditions") }
    static var night: RecordKind<TypedNight> { .init(name: "night") }
    static var foodTarget: RecordKind<FoodTarget> { .init(name: "food_target") }
    static var exerciseLink: RecordKind<ExerciseLink> { .init(name: "exercise_link") }
    static var afterSession: RecordKind<AfterSession> { .init(name: "after_session") }
    static var goal: RecordKind<Goal> { .init(name: "goal") }
    static var goalDay: RecordKind<GoalTick> { .init(name: "goal_day") }
    static var tape: RecordKind<TapeMeasure> { .init(name: "tape") }
    static var preferences: RecordKind<AthletePreferences> { .init(name: "preferences") }
}

/// Gives an ID to a value that has none. For a race budget or fuel plan the ID is the race's own.
struct Dated<Value: Codable & Equatable & Sendable>: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var value: Value
}

struct HangSession: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var date: Date
    var plan: IntervalPlan
    var sets: [HangSet]
    var bodyweightKg: Double?
}

struct MealTemplate: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var mealType: String
    var kcal: Double
    var proteinG: Double
    var carbsG: Double
    var fatG: Double
    var isFavorite = false
}

/// The target of one exercise. The ID is the exercise's own.
struct ExerciseGoal: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var goal: Progression.Goal
    var restSeconds: Int?
    var tempo: Tempo?
    /// Work one side at a time.
    var isSingleSide = false
}

/// An exercise goal under an ID that belongs to one person. Everyone shares the built-in exercises, and the server takes each ID once.
struct OwnGoal: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var value: ExerciseGoal

    init(_ goal: ExerciseGoal, of account: UUID) {
        id = EnduranceStore.linked(goal.id, account.uuidString)
        value = goal
    }

    /// Older versions saved the goal itself, under the ID of the exercise.
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        value = try values.decodeIfPresent(ExerciseGoal.self, forKey: .value) ?? ExerciseGoal(from: decoder)
    }
}

/// Private documents that work without a connection. A change is saved on this device first and then sent.
@MainActor @Observable
final class AthleteRecords {
    struct Row: Codable, Equatable, Sendable {
        var id: UUID
        var kind: String
        /// The document as text, so a kind or a field from a newer version is kept as it is.
        var payload: JSONText
        var happenedAt: Date
        var editedAt: Date
        var deletedAt: Date?
        enum CodingKeys: String, CodingKey { case id, kind, payload, happenedAt = "happened_at", editedAt = "edited_at", deletedAt = "deleted_at" }
    }

    static let table = RemoteTable<Row>(name: "athlete_records", columns: "id,kind,payload,happened_at,edited_at,deleted_at", order: "edited_at,id")

    enum Status: Equatable, Sendable { case loading, ready, offline, failed(Problem) }
    private(set) var status = Status.loading
    private(set) var lastSync: Date?
    /// Changes with every edit, so a store knows when to work out its numbers again.
    private(set) var revision = 0

    private var rows: [UUID: Row] = [:]
    @ObservationIgnored private var decoded: [String: (revision: Int, values: Any)] = [:]
    /// False while this device's copy can't be read, because the phone was locked when Atlas started.
    @ObservationIgnored private(set) var isOpen = false

    private let backend: any AthleteBackend
    private let sync: SyncStore
    private let file: URL
    private let now: @Sendable () -> Date

    private struct Saved: Codable { var lastSync: Date?, rows: [Row] }

    init(backend: any AthleteBackend, sync: SyncStore, directory: URL, now: @escaping @Sendable () -> Date = { .now }) {
        self.backend = backend
        self.sync = sync
        self.now = now
        file = directory.appending(path: "AtlasRecords/\(sync.account.uuidString.lowercased()).json")
        open()
    }

    /// Reads this device's copy. While the phone is locked it can't, and it must not replace the file then.
    private func open() {
        guard !isOpen else { return }
        do {
            let saved = try RowCoder.decoder.decode(Saved.self, from: Data(contentsOf: file))
            // An edit made before the file could be read is newer.
            for row in saved.rows { merge(row) }
            lastSync = saved.lastSync
            isOpen = true
            revision += 1
            if status == .loading { status = .ready }
        } catch CocoaError.fileReadNoSuchFile {
            isOpen = true
        } catch is DecodingError {
            // Keep the damaged file for support. The server has the rows.
            try? FileManager.default.removeItem(at: file.appendingPathExtension("damaged"))
            try? FileManager.default.moveItem(at: file, to: file.appendingPathExtension("damaged"))
            isOpen = true
        } catch {}
    }

    // MARK: - Reading

    /// Newest first by when it happened. Removed documents are left out.
    func list<Value>(_ kind: RecordKind<Value>) -> [Value] {
        let current = revision
        if let memo = decoded[kind.name], memo.revision == current, let values = memo.values as? [Value] { return values }
        let values = rows.values.filter { $0.kind == kind.name && $0.deletedAt == nil }
            .sorted { ($0.happenedAt, $0.id.uuidString) > ($1.happenedAt, $1.id.uuidString) }
            .compactMap { try? RowCoder.decoder.decode(Value.self, from: $0.payload.data) }
        decoded[kind.name] = (current, values)
        return values
    }

    func find<Value>(_ id: UUID, _ kind: RecordKind<Value>) -> Value? { list(kind).first { $0.id == id } }

    // MARK: - Changing

    func save<Value>(_ value: Value, _ kind: RecordKind<Value>, happenedAt: Date? = nil) {
        guard let data = try? RowCoder.encoder.encode(value) else { return }
        let old = rows[value.id]
        let date = happenedAt ?? old?.happenedAt ?? now()
        put(Row(id: value.id, kind: kind.name, payload: JSONText(data: data), happenedAt: date, editedAt: stamp(after: old), deletedAt: nil))
    }

    func remove<Value>(_ id: UUID, _ kind: RecordKind<Value>) {
        guard var row = rows[id], row.kind == kind.name else { return }
        row.deletedAt = now()
        row.editedAt = stamp(after: row)
        // The mark is enough for other devices, so the content goes at once.
        row.payload = JSONText(data: Data("{}".utf8))
        put(row)
    }

    /// Always later than the copy it replaces, even when the clock went back.
    private func stamp(after old: Row?) -> Date { max(now(), (old?.editedAt ?? .distantPast).addingTimeInterval(0.001)) }

    private func put(_ row: Row) {
        rows[row.id] = row
        revision += 1
        store()
        sync.save(row, in: Self.table, id: row.id)
    }

    @discardableResult
    private func merge(_ row: Row) -> Bool {
        if let mine = rows[row.id], mine.editedAt >= row.editedAt { return false }
        rows[row.id] = row
        return true
    }

    // MARK: - Syncing

    /// Brings changes from other devices. The newer edit of a document wins.
    func refresh() async {
        open()
        do {
            await sync.settle()
            // The clocks of two devices differ a little, so the last hour is read again.
            let filters = lastSync.map { [RowFilter.atLeast("edited_at", $0.addingTimeInterval(-3_600))] } ?? []
            let started = now()
            var changed = false
            for row in try await backend.rows(Self.table, filters) where merge(row) { changed = true }
            lastSync = started
            status = .ready
            if changed { revision += 1 }
            store()
        } catch {
            guard let problem = Problem(error) else { return }
            status = problem == .offline ? .offline : .failed(problem)
        }
    }

    private func store() {
        guard isOpen, let data = try? RowCoder.encoder.encode(Saved(lastSync: lastSync, rows: Array(rows.values))) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: [.atomic, .completeFileProtection])
        var target = file, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? target.setResourceValues(values)
    }
}

/// A piece of JSON that is passed on without being understood.
struct JSONText: Codable, Equatable, Sendable {
    let data: Data

    init(data: Data) { self.data = data }

    init(from decoder: any Decoder) throws { data = try RowCoder.encoder.encode(Node(from: decoder)) }

    func encode(to encoder: any Encoder) throws { try RowCoder.decoder.decode(Node.self, from: data).encode(to: encoder) }

    private indirect enum Node: Codable {
        case null, bool(Bool), whole(Int64), number(Double), text(String), list([Node]), object([String: Node])

        init(from decoder: any Decoder) throws {
            let value = try decoder.singleValueContainer()
            if value.decodeNil() { self = .null }
            else if let bool = try? value.decode(Bool.self) { self = .bool(bool) }
            else if let whole = try? value.decode(Int64.self) { self = .whole(whole) }
            else if let number = try? value.decode(Double.self) { self = .number(number) }
            else if let text = try? value.decode(String.self) { self = .text(text) }
            else if let list = try? value.decode([Node].self) { self = .list(list) }
            else { self = .object(try value.decode([String: Node].self)) }
        }

        func encode(to encoder: any Encoder) throws {
            var value = encoder.singleValueContainer()
            switch self {
            case .null: try value.encodeNil()
            case .bool(let bool): try value.encode(bool)
            case .whole(let whole): try value.encode(whole)
            case .number(let number): try value.encode(number)
            case .text(let text): try value.encode(text)
            case .list(let list): try value.encode(list)
            case .object(let object): try value.encode(object)
            }
        }
    }
}
