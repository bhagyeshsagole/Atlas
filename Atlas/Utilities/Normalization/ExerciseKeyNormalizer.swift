import Foundation

enum ExerciseKeyNormalizer {
    /// Normalizes an exercise name to a stable key used for de-duplication.
    /// - Steps: trim, lowercase, collapse consecutive whitespace into single spaces.
    static func normalize(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let collapsed = trimmed
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .lowercased()
        return collapsed.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
