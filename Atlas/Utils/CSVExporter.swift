import Foundation

/// RFC 4180 CSV generation with proper field escaping.
///
/// Used by `DataExportService` to render the flat/tabular tables of a data
/// export into spreadsheet-compatible files. Values that contain a comma,
/// double quote, or newline are wrapped in double quotes; embedded quotes are
/// doubled.
enum CSVExporter {

    /// Generate a CSV string from an array of items.
    ///
    /// - Parameters:
    ///   - items: The source items to export.
    ///   - headers: Column header names (also the row order).
    ///   - rowMapper: Converts each item to string values matching `headers`.
    /// - Returns: A complete CSV string with a header row and one row per item.
    static func generate<T>(
        from items: [T],
        headers: [String],
        rowMapper: (T) -> [String]
    ) -> String {
        var lines: [String] = []
        lines.append(headers.map(escapeField).joined(separator: ","))
        for item in items {
            lines.append(rowMapper(item).map(escapeField).joined(separator: ","))
        }
        return lines.joined(separator: "\n")
    }

    /// Escape a single field value according to RFC 4180.
    static func escapeField(_ field: String) -> String {
        // A spreadsheet runs text that starts like a formula, even when a friend or an AI reply wrote it.
        let field = field.first.map({ "=+-@\t\r".contains($0) }) == true && Double(field) == nil ? "'" + field : field
        let needsQuoting = field.contains(",")
            || field.contains("\"")
            || field.contains("\n")
            || field.contains("\r")
        guard needsQuoting else { return field }
        return "\"\(field.replacingOccurrences(of: "\"", with: "\"\""))\""
    }
}
