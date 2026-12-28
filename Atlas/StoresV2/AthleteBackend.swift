import Foundation

/// Everything the new stores need from a server. The app uses Supabase, and previews and tests use memory.
/// Every error is a `Problem`, so a screen never has to read a server message.
protocol AthleteBackend: Sendable {
    func read(_ table: String, columns: String, filters: [RowFilter], order: String, from: Int, count: Int) async throws -> Data
    func write(_ write: RowWrite) async throws
    /// A database function.
    func call(_ function: String, _ arguments: Data) async throws -> Data
    /// An Edge Function.
    func invoke(_ function: String, _ body: Data) async throws -> Data
    /// Files in a private bucket.
    func upload(_ file: Data, to path: String, in bucket: String, type: String) async throws
    func download(_ path: String, from bucket: String) async throws -> Data
    func remove(_ paths: [String], from bucket: String) async throws
}

struct RowFilter: Codable, Equatable, Sendable {
    enum Test: Codable, Equatable, Sendable { case equals(String), atLeast(String), before(String), isNull, anyOf([String]) }
    let column: String
    let test: Test

    static func equals(_ column: String, _ value: UUID) -> RowFilter { .init(column: column, test: .equals(value.uuidString.lowercased())) }
    static func equals(_ column: String, _ value: String) -> RowFilter { .init(column: column, test: .equals(value)) }
    static func atLeast(_ column: String, _ date: Date) -> RowFilter { .init(column: column, test: .atLeast(RowCoder.string(date))) }
    static func before(_ column: String, _ date: Date) -> RowFilter { .init(column: column, test: .before(RowCoder.string(date))) }
    static func anyOf(_ column: String, _ values: [UUID]) -> RowFilter { .init(column: column, test: .anyOf(values.map { $0.uuidString.lowercased() })) }
}

/// One change to one table. An upsert can run again without making a second row.
struct RowWrite: Codable, Equatable, Sendable {
    /// An insert leaves a row that is already there as it is. Use it where the server allows no changes.
    enum Kind: Codable, Equatable, Sendable { case upsert(on: String), insert(on: String?), update, delete }
    let table: String
    let kind: Kind
    var json = Data()
    var filters: [RowFilter] = []
}

/// A table with the columns of its row type. `tools/astra/query_tests.py` compares both with the database.
struct RemoteTable<Row: Codable & Sendable>: Sendable {
    let name: String
    let columns: String
    /// With a unique column at the end, so pages don't overlap.
    let order: String
    var key = "id"
    /// The columns that existed before the newest migration.
    var older: String?
    /// Columns the server fills in. A write leaves them out.
    var readOnly: Set<String> = []
    /// The author can't change a row after it was sent.
    var isInsertOnly = false
    /// The author can't read the rows back either.
    var isWriteOnly = false
}

extension AthleteBackend {
    /// Every matching row, page by page.
    func rows<Row>(_ table: RemoteTable<Row>, _ filters: [RowFilter] = [], limit: Int = .max) async throws -> [Row] {
        do {
            return try await pages(table, table.columns, filters, limit)
        } catch Problem.notDeployed where table.older != nil {
            return try await pages(table, table.older ?? table.columns, filters, limit)
        }
    }

    private func pages<Row>(_ table: RemoteTable<Row>, _ columns: String, _ filters: [RowFilter], _ limit: Int) async throws -> [Row] {
        var all: [Row] = []
        while all.count < limit {
            let count = min(1_000, limit - all.count)
            let data = try await read(table.name, columns: columns, filters: filters, order: table.order, from: all.count, count: count)
            let page = try RowCoder.read([Row].self, data)
            all += page
            if page.count < count { break }
        }
        return all
    }

    func save<Row>(_ row: Row, in table: RemoteTable<Row>) async throws { try await write(.saving(row, in: table)) }

    /// Changes some columns of the rows that match.
    func change<Row>(_ table: RemoteTable<Row>, _ values: [String: String], _ filters: [RowFilter]) async throws {
        guard !filters.isEmpty else { throw Problem.notAllowed }
        try await write(RowWrite(table: table.name, kind: .update, json: RowCoder.encoder.encode(values), filters: filters))
    }

    func delete<Row>(from table: RemoteTable<Row>, _ filters: [RowFilter]) async throws {
        // A request without a filter would mean every row.
        guard !filters.isEmpty else { throw Problem.notAllowed }
        try await write(RowWrite(table: table.name, kind: .delete, filters: filters))
    }

    func call<Answer: Decodable>(_ function: String, _ arguments: some Encodable, as type: Answer.Type) async throws -> Answer {
        try RowCoder.read(type, await call(function, RowCoder.encoder.encode(arguments)))
    }

    func invoke<Answer: Decodable>(_ function: String, _ body: some Encodable, as type: Answer.Type) async throws -> Answer {
        try RowCoder.read(type, await invoke(function, RowCoder.encoder.encode(body)))
    }
}

extension RowWrite {
    /// A value the athlete cleared is sent as null. Without that the server would keep the old one.
    static func saving<Row>(_ row: Row, in table: RemoteTable<Row>) throws -> RowWrite {
        guard var object = try JSONSerialization.jsonObject(with: RowCoder.encoder.encode(row)) as? [String: Any] else { throw Problem.unreadable }
        for column in table.columns.split(separator: ",").map(String.init) {
            if table.readOnly.contains(column) { object[column] = nil } else if object[column] == nil { object[column] = NSNull() }
        }
        return RowWrite(table: table.name, kind: kind(table), json: try JSONSerialization.data(withJSONObject: object, options: .sortedKeys))
    }

    /// Several rows in one request. The server takes all of them or none.
    static func saving<Row>(_ rows: [Row], in table: RemoteTable<Row>) throws -> RowWrite {
        let objects = try rows.map { try JSONSerialization.jsonObject(with: saving($0, in: table).json) }
        return RowWrite(table: table.name, kind: kind(table), json: try JSONSerialization.data(withJSONObject: objects, options: .sortedKeys))
    }

    private static func kind<Row>(_ table: RemoteTable<Row>) -> Kind {
        table.isWriteOnly ? .insert(on: nil) : table.isInsertOnly ? .insert(on: table.key) : .upsert(on: table.key)
    }
}

/// Dates and days as the database writes them.
enum RowCoder {
    static func string(_ date: Date) -> String { Timestamp.text(date) }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(string(date))
        }
        encoder.outputFormatting = .sortedKeys
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            guard let date = Timestamp.date(text) else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not a date"))
            }
            return date
        }
        return decoder
    }()

    static func read<Value: Decodable>(_ type: Value.Type, _ data: Data) throws -> Value {
        do { return try decoder.decode(type, from: data) } catch { throw Problem.unreadable }
    }
}

/// A calendar day without a time, such as 2026-12-23. Travel never moves it to another date.
struct DayStamp: Codable, Comparable, Hashable, Sendable {
    let text: String

    init(_ date: Date, calendar: Calendar = .current) {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        func padded(_ number: Int?, _ digits: Int) -> String {
            let text = String(number ?? 0)
            return String(repeating: "0", count: max(0, digits - text.count)) + text
        }
        text = "\(padded(parts.year, 4))-\(padded(parts.month, 2))-\(padded(parts.day, 2))"
    }

    init(from decoder: any Decoder) throws { text = try decoder.singleValueContainer().decode(String.self) }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(text)
    }

    /// The start of the day on this device.
    func date(calendar: Calendar = .current) -> Date? {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])).map(calendar.startOfDay)
    }

    static func < (a: DayStamp, b: DayStamp) -> Bool { a.text < b.text }
}

extension Problem {
    /// What a caught error means for a screen. A canceled load isn't a problem and gives nil.
    init?(_ error: any Error) {
        switch error {
        case let problem as Problem: self = problem
        case is CancellationError: return nil
        case let error as URLError where error.code == .cancelled: return nil
        case let error as URLError where error.code == .userAuthenticationRequired: self = .signedOut
        case let error as URLError:
            self = [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .cannotFindHost, .cannotConnectToHost, .internationalRoamingOff, .callIsActive]
                .contains(error.code) ? .offline : .tryLater
        default: self = .other
        }
    }

    /// The same request can work later without a change from the athlete.
    var canWait: Bool {
        switch self {
        case .offline, .tryLater, .signedOut, .notDeployed, .needsSetup: true
        case .notAllowed, .unreadable, .other: false
        }
    }
}
