#if DEBUG
import Foundation

/// A small server in memory for previews and tests. It keeps rows as JSON, like the real one, and never leaves the process.
actor MemoryBackend: AthleteBackend {
    typealias Row = [String: Any]

    private var tables: [String: [Row]] = [:]
    private var functions: [String: @Sendable (Data) throws -> Data] = [:]
    private var files: [String: Data] = [:]
    /// Every call fails with this, such as `.offline`.
    var failure: Problem?
    /// Tables that this server doesn't have yet.
    var missing: Set<String> = []
    private(set) var writes: [RowWrite] = []

    init() {}

    func fail(with problem: Problem?) { failure = problem }
    func hide(_ tables: Set<String>) { missing = tables }

    func seed<Value: Encodable>(_ table: String, _ rows: [Value], adding extra: [String: String] = [:]) {
        for row in rows {
            guard var object = (try? JSONSerialization.jsonObject(with: RowCoder.encoder.encode(row))) as? Row else { continue }
            for (name, value) in extra { object[name] = value }
            if let owner = extra["user_id"], var parent = object["workouts"] as? Row { parent["user_id"] = owner; object["workouts"] = parent }
            tables[table, default: []].append(object)
        }
    }

    func answer(_ function: String, _ work: @escaping @Sendable (Data) throws -> Data) { functions[function] = work }

    /// A row that disappears on the server, such as a session deleted on another phone.
    func forget(_ table: String, _ id: UUID) { tables[table]?.removeAll { ($0["id"] as? String)?.lowercased() == id.uuidString.lowercased() } }
    func clear(_ table: String) { tables[table] = nil }
    func count(_ table: String) -> Int { tables[table]?.count ?? 0 }
    func value(_ table: String, _ column: String, where id: UUID, key: String = "id") -> String? {
        tables[table]?.first { ($0[key] as? String)?.lowercased() == id.uuidString.lowercased() }?[column].map { "\($0)" }
    }

    private func check(_ table: String) throws {
        if let failure { throw failure }
        if missing.contains(table) { throw Problem.notDeployed }
    }

    func read(_ table: String, columns: String, filters: [RowFilter], order: String, from: Int, count: Int) throws -> Data {
        try check(table)
        var found = (tables[table] ?? []).filter { row in filters.allSatisfy { Self.matches(row, $0) } }
        for part in order.split(separator: ",").reversed() {
            let pieces = part.split(separator: "."), name = String(pieces[0]), isDown = pieces.count > 1
            let sorted = found.enumerated().sorted { a, b in
                let x = Self.text(a.element, name) ?? "", y = Self.text(b.element, name) ?? ""
                return x == y ? a.offset < b.offset : isDown ? x > y : x < y
            }
            found = sorted.map(\.element)
        }
        return try JSONSerialization.data(withJSONObject: Array(found.dropFirst(from).prefix(count)))
    }

    func write(_ write: RowWrite) throws {
        try check(write.table)
        writes.append(write)
        switch write.kind {
        case .delete: tables[write.table]?.removeAll { row in write.filters.allSatisfy { Self.matches(row, $0) } }
        case .update:
            guard let values = try JSONSerialization.jsonObject(with: write.json) as? Row else { return }
            tables[write.table] = (tables[write.table] ?? []).map { row in write.filters.allSatisfy { Self.matches(row, $0) } ? row.merging(values) { $1 } : row }
        case .upsert(let key): try put(write, key: key, replaces: true)
        case .insert(let key): try put(write, key: key ?? "id", replaces: false)
        }
    }

    private func put(_ write: RowWrite, key: String, replaces: Bool) throws {
        let json = try JSONSerialization.jsonObject(with: write.json)
        for row in json as? [Row] ?? [json as? Row ?? [:]] {
            let columns = key.split(separator: ",").map(String.init)
            let index = tables[write.table]?.firstIndex { old in columns.allSatisfy { Self.text(old, $0) == Self.text(row, $0) } }
            if let index { if replaces { tables[write.table]?[index].merge(row) { $1 } } } else { tables[write.table, default: []].append(row) }
        }
    }

    func call(_ function: String, _ arguments: Data) throws -> Data {
        if let failure { throw failure }
        guard let work = functions[function] else { throw Problem.notDeployed }
        return try work(arguments)
    }

    func invoke(_ function: String, _ body: Data) throws -> Data { try call(function, body) }

    func upload(_ file: Data, to path: String, in bucket: String, type: String) throws {
        if let failure { throw failure }
        files["\(bucket)/\(path)"] = file
    }

    func download(_ path: String, from bucket: String) throws -> Data {
        if let failure { throw failure }
        guard let file = files["\(bucket)/\(path)"] else { throw Problem.notAllowed }
        return file
    }

    func remove(_ paths: [String], from bucket: String) throws {
        if let failure { throw failure }
        for path in paths { files["\(bucket)/\(path)"] = nil }
    }

    /// `workouts.user_id` looks inside the joined row.
    private static func text(_ row: Row, _ column: String) -> String? {
        let parts = column.split(separator: ".").map(String.init)
        var value: Any? = row
        for part in parts { value = (value as? Row)?[part] }
        guard let value, !(value is NSNull) else { return nil }
        if let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue ? "true" : "false" }
        return "\(value)"
    }

    private static func matches(_ row: Row, _ filter: RowFilter) -> Bool {
        let value = text(row, filter.column)
        // Seeds don't have to name the owner.
        if value == nil, filter.column == "user_id" { return true }
        return switch filter.test {
        case .equals(let wanted): value?.lowercased() == wanted.lowercased()
        case .atLeast(let least): value.map { $0 >= least } ?? false
        case .before(let end): value.map { $0 < end } ?? false
        case .isNull: value == nil
        case .anyOf(let wanted): value.map { wanted.contains($0.lowercased()) } ?? false
        }
    }
}

/// Health data for previews and tests.
struct MemoryHealth: HealthSource {
    var wasAsked = true
    var readings: [Reading] = []
    var nights: [Night] = []
    var weighings: [Weighing] = []
    var samples: [EffortTrace.Sample] = []
    var steps: Double?
    var maximum: Int?
    var age: Int?
    var pulse: [Reading] = []
    var devices: [String: String] = [:]
    var recorded: [RecordedSession] = []
    var facts = PersonFacts()

    func readings(in days: DateInterval) async -> [Reading] { readings.filter { days.contains($0.day) } }
    func nights(in days: DateInterval) async -> [Night] { nights.filter { days.contains($0.day) } }
    func weighings(in days: DateInterval) async -> [Weighing] { weighings.filter { days.contains($0.day) } }
    func effort(during workout: DateInterval) async -> [EffortTrace.Sample] { samples }
    func steps(during workout: DateInterval) async -> Double? { steps }
    func save(_ meal: Tables.MealWrite) async {}
    func heartLimits() async -> (maximum: Int?, age: Int?) { (maximum, age) }
    func sleepingPulse(during nights: [Night]) async -> [Reading] { pulse.filter { reading in nights.contains { $0.day == reading.day } } }
    func names() async -> [String: String] { devices }
    func person() async -> PersonFacts { facts }
    func workouts(in period: DateInterval) async -> [RecordedSession] { recorded.filter { $0.end > period.start && $0.start < period.end } }
}
#endif
