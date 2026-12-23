import Foundation

/// The server returns at most 1,000 rows for one request. This asks for the next page until one comes back short.
enum Pages {
    /// `page` gets the first and last row number. A row that moves to the next page while this runs counts once.
    static func all<Row: Identifiable>(
        of size: Int, upTo limit: Int = .max, _ page: (Int, Int) async throws -> [Row]
    ) async throws -> [Row] {
        var rows: [Row] = []
        var seen = Set<Row.ID>()
        var start = 0
        while start < limit {
            let next = try await page(start, min(size, limit - start) + start - 1)
            rows += next.filter { seen.insert($0.id).inserted }
            guard next.count == size else { break }
            start += size
        }
        return rows
    }
}
