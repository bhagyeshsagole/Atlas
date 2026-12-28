import Foundation
import Supabase

/// The app's server for the new stores. It turns every server error into a `Problem`.
struct SupabaseBackend: AthleteBackend {
    let client: SupabaseClient

    func read(_ table: String, columns: String, filters: [RowFilter], order: String, from: Int, count: Int) async throws -> Data {
        try await answer {
            var query: PostgrestTransformBuilder = filter(client.from(table).select(columns), filters)
            for part in order.split(separator: ",") {
                let pieces = part.split(separator: ".")
                query = query.order(String(pieces[0]), ascending: pieces.count == 1)
            }
            return try await query.range(from: from, to: from + count - 1).execute().data
        }
    }

    func write(_ write: RowWrite) async throws {
        try await answer {
            let table = client.from(write.table), body = JSONText(data: write.json)
            switch write.kind {
            case .upsert(let key): try await table.upsert(body, onConflict: key, returning: .minimal).execute()
            case .insert(let key?): try await table.upsert(body, onConflict: key, returning: .minimal, ignoreDuplicates: true).execute()
            case .insert(nil): try await table.insert(body, returning: .minimal).execute()
            case .update: try await filter(table.update(body, returning: .minimal), write.filters).execute()
            case .delete: try await filter(table.delete(returning: .minimal), write.filters).execute()
            }
        }
    }

    func call(_ function: String, _ arguments: Data) async throws -> Data {
        try await answer { try await client.rpc(function, params: JSONText(data: arguments)).execute().data }
    }

    func invoke(_ function: String, _ body: Data) async throws -> Data {
        try await answer { try await client.functions.invoke(function, options: .init(body: JSONText(data: body))) { data, _ in data } }
    }

    func upload(_ file: Data, to path: String, in bucket: String, type: String) async throws {
        try await answer { _ = try await client.storage.from(bucket).upload(path, data: file, options: .init(contentType: type, upsert: true)) }
    }

    func download(_ path: String, from bucket: String) async throws -> Data { try await answer { try await client.storage.from(bucket).download(path: path) } }

    func remove(_ paths: [String], from bucket: String) async throws { try await answer { _ = try await client.storage.from(bucket).remove(paths: paths) } }

    private func filter(_ query: PostgrestFilterBuilder, _ filters: [RowFilter]) -> PostgrestFilterBuilder {
        filters.reduce(query) { query, filter in
            switch filter.test {
            case .equals(let value): query.eq(filter.column, value: value)
            case .atLeast(let value): query.gte(filter.column, value: value)
            case .before(let value): query.lt(filter.column, value: value)
            case .isNull: query.is(filter.column, value: nil)
            case .anyOf(let values): query.in(filter.column, values: values)
            }
        }
    }

    @discardableResult
    private func answer<Answer>(_ request: () async throws -> Answer) async throws -> Answer {
        do { return try await request() } catch { throw Self.problem(error) }
    }

    static func problem(_ error: any Error) -> any Error {
        switch error {
        case let error as PostgrestError:
            switch error.code {
            // The table, function or column isn't there yet.
            case "42P01", "42883", "42703", "PGRST202", "PGRST204", "PGRST205": return Problem.notDeployed
            // A kind of record that this server doesn't know yet.
            case "23514" where error.message.contains("athlete_records_kind_check"): return Problem.notDeployed
            case "42501": return Problem.notAllowed
            case "PGRST301", "PGRST302", "PGRST303": return Problem.signedOut
            // The server is busy, starting or out of connections.
            case let code? where ["PGRST000", "PGRST001", "PGRST002", "PGRST003", "57014", "40001", "40P01"].contains(code) || code.hasPrefix("53") || code.hasPrefix("08"): return Problem.tryLater
            default: return Problem.other
            }
        case FunctionsError.httpError(let status, let data):
            struct Body: Decodable { var code: String? }
            switch (try? JSONDecoder().decode(Body.self, from: data))?.code {
            case "needs_setup": return Problem.needsSetup("WHOOP")
            case "needs_sign_in": return Problem.signedOut
            case "in_use": return Problem.notAllowed
            case "try_later", "daily_limit", "expired": return Problem.tryLater
            default: return status == 404 ? Problem.notDeployed : status == 401 ? Problem.signedOut : status == 403 ? Problem.notAllowed : status == 429 || status >= 500 ? Problem.tryLater : Problem.other
            }
        case is FunctionsError: return Problem.tryLater
        case let error as StorageError:
            return error.statusCode == "404" && error.message.localizedCaseInsensitiveContains("bucket") ? Problem.notDeployed : ["401", "403", "404"].contains(error.statusCode) ? Problem.notAllowed : Problem.tryLater
        case is DecodingError: return Problem.unreadable
        case is AuthError: return Problem.signedOut
        default: return Problem(error) ?? error
        }
    }
}
