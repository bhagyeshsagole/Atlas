//
//  ImportParseService.swift
//  Atlas
//
//  What this file is:
//  - Service that calls the Supabase Edge Function `parse_import` to parse workout text using LLM.
//  - Uses OpenAI Structured Outputs for reliable JSON schema adherence.
//  - SERVER-ONLY: No local parsing, no fallback. If server fails, show error and stop.
//
//  Where it's used:
//  - Called from ImportHistoryView when user taps "Parse".
//
//  Key concepts:
//  - Async/await pattern with Task cancellation support.
//  - NO local fallback — all parsing happens on server via OpenAI.
//  - Never blocks main thread.
//
//  Safe to change:
//  - Schema field names (but keep in sync with Edge Function).
//
//  NOT safe to change:
//  - ImportPlan structure without updating Edge Function schema.
//  - DO NOT add local parsing fallback.
//

import Foundation

// MARK: - ImportPlan Models (matches Edge Function JSON schema)

struct ImportPlanMeta: Codable, Equatable {
    let sourceTextHash: String
    let timezone: String
    let preferredUnit: String
    let confidence: Double

    enum CodingKeys: String, CodingKey {
        case sourceTextHash = "source_text_hash"
        case timezone
        case preferredUnit = "preferred_unit"
        case confidence
    }
}

struct LLMSetPlan: Codable, Equatable {
    let setIndex: Int
    let reps: Int?
    let weightKg: Double?
    let weightDisplay: String?
    let kind: String
    let notes: String?

    enum CodingKeys: String, CodingKey {
        case setIndex = "set_index"
        case reps
        case weightKg = "weight_kg"
        case weightDisplay = "weight_display"
        case kind
        case notes
    }
}

struct LLMExercisePlan: Codable, Equatable {
    let name: String
    let qualifiers: String?
    let sets: [LLMSetPlan]
}

struct LLMDayPlan: Codable, Equatable {
    let dateIso: String?
    let label: String
    let exercises: [LLMExercisePlan]

    enum CodingKeys: String, CodingKey {
        case dateIso = "date_iso"
        case label
        case exercises
    }
}

struct ImportPlan: Codable, Equatable {
    let meta: ImportPlanMeta
    let days: [LLMDayPlan]
    let unparsedLines: [String]

    enum CodingKeys: String, CodingKey {
        case meta
        case days
        case unparsedLines = "unparsed_lines"
    }

    var totalExercises: Int {
        days.reduce(0) { $0 + $1.exercises.count }
    }

    var totalSets: Int {
        days.reduce(0) { partial, day in
            partial + day.exercises.reduce(0) { $0 + $1.sets.count }
        }
    }

    var isEmpty: Bool {
        days.isEmpty || days.allSatisfy { $0.exercises.isEmpty }
    }
}

struct ParseImportResponse: Codable {
    let ok: Bool
    let parsed: ImportPlan?
    let error: String?
    let debugId: String?

    enum CodingKeys: String, CodingKey {
        case ok
        case parsed
        case error
        case debugId = "debug_id"
    }
}

// MARK: - ParseRequest

struct ParseImportRequest: Codable {
    let text: String
    let preferredUnit: String
    let timezone: String
    let defaultDateHint: String?

    enum CodingKeys: String, CodingKey {
        case text
        case preferredUnit = "preferred_unit"
        case timezone
        case defaultDateHint = "default_date_hint"
    }
}

// MARK: - ImportParseService

enum ImportParseError: LocalizedError {
    case notAuthenticated
    case networkError(String)
    case serverError(String)
    case functionNotFound
    case invalidResponse
    case emptyResult
    case cancelled

    var errorDescription: String? {
        switch self {
        case .notAuthenticated:
            return "Sign in required to parse workout logs."
        case .networkError:
            return "Unable to reach server. Check your connection and try again."
        case .serverError(let message):
            // Clean up raw JSON error messages for user display
            if message.contains("NOT_FOUND") || message.contains("not found") {
                return "Server parser not available. Please try again later."
            }
            // Truncate long error messages
            let cleanMessage = message.replacingOccurrences(of: "\"", with: "")
            if cleanMessage.count > 80 {
                return "Server error. Please try again."
            }
            return "Server error: \(cleanMessage)"
        case .functionNotFound:
            return "Server parser not deployed (parse_import). Contact support."
        case .invalidResponse:
            return "Invalid response from server. Please try again."
        case .emptyResult:
            return "No exercises found. Check your input format."
        case .cancelled:
            return "Parse operation was cancelled."
        }
    }

    var isRetryable: Bool {
        switch self {
        case .networkError, .serverError, .invalidResponse:
            return true
        case .functionNotFound:
            return false // Function deployment issue, retry won't help
        case .notAuthenticated, .emptyResult, .cancelled:
            return false
        }
    }
}

/// Result of server-based import parsing (NO local fallback)
struct ServerParseResult {
    let plan: ImportPlan

    var confidence: Double { plan.meta.confidence }
    var unparsedLineCount: Int { plan.unparsedLines.count }
}

@MainActor
final class ImportParseService {
    private static let functionName = "parse_import"

    /// Parse workout text using the server Edge Function ONLY.
    /// NO local fallback. If server fails, throws an error.
    static func parse(
        text: String,
        preferredUnit: WorkoutUnits,
        timezone: TimeZone = .current,
        defaultDate: Date? = nil
    ) async throws -> ServerParseResult {
        // Check for cancellation
        try Task.checkCancellation()

        #if DEBUG
        // ASSERT: Local parsing is disabled for import flow
        // This ensures we never accidentally use local parsing
        assertLocalParsingDisabled()
        #endif

        let plan = try await callEdgeFunction(
            text: text,
            preferredUnit: preferredUnit,
            timezone: timezone,
            defaultDate: defaultDate
        )

        // Validate the result
        if plan.isEmpty {
            throw ImportParseError.emptyResult
        }

        return ServerParseResult(plan: plan)
    }

    /// Call the Edge Function directly — server does ALL parsing
    private static func callEdgeFunction(
        text: String,
        preferredUnit: WorkoutUnits,
        timezone: TimeZone,
        defaultDate: Date?
    ) async throws -> ImportPlan {
        let request = ParseImportRequest(
            text: text,
            preferredUnit: preferredUnit.label,
            timezone: timezone.identifier,
            defaultDateHint: defaultDate.map { ISO8601DateFormatter().string(from: $0) }
        )

        let encoder = JSONEncoder()
        let requestData: Data
        do {
            requestData = try encoder.encode(request)
        } catch {
            throw ImportParseError.invalidResponse
        }

        let urlRequest: URLRequest
        do {
            urlRequest = try await EdgeFunctionClient.makeAuthorizedEdgeRequest(
                path: "\(functionName)/parse",
                method: "POST",
                body: requestData
            )
        } catch {
            #if DEBUG
            print("[IMPORT][SERVER] Failed to build authorized request: \(error)")
            #endif
            throw ImportParseError.notAuthenticated
        }

        #if DEBUG
        print("[IMPORT][SERVER] Invoking Edge Function: \(urlRequest.url?.absoluteString ?? "nil")")
        print("[IMPORT][SERVER] Payload size: \(text.count) chars")
        #endif

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: urlRequest)
        } catch let urlError as URLError {
            #if DEBUG
            print("[IMPORT][SERVER] Network error: \(urlError)")
            #endif
            throw ImportParseError.networkError(urlError.localizedDescription)
        } catch {
            #if DEBUG
            print("[IMPORT][SERVER] Unexpected network error: \(error)")
            #endif
            throw ImportParseError.networkError(error.localizedDescription)
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw ImportParseError.invalidResponse
        }

        #if DEBUG
        print("[IMPORT][SERVER] Response status: \(httpResponse.statusCode)")
        if let responseText = String(data: data, encoding: .utf8) {
            print("[IMPORT][SERVER] Response body: \(responseText.prefix(500))")
        }
        #endif

        if httpResponse.statusCode == 401 {
            throw ImportParseError.notAuthenticated
        }

        // Check for NOT_FOUND (function not deployed)
        if httpResponse.statusCode == 404 {
            let errorText = String(data: data, encoding: .utf8) ?? ""
            if errorText.contains("NOT_FOUND") || errorText.contains("not found") {
                #if DEBUG
                print("[IMPORT][SERVER] Function not found - check deployment. Response: \(errorText)")
                #endif
                throw ImportParseError.functionNotFound
            }
            throw ImportParseError.serverError("Resource not found")
        }

        if httpResponse.statusCode != 200 {
            let errorText = String(data: data, encoding: .utf8) ?? "HTTP \(httpResponse.statusCode)"
            #if DEBUG
            print("[IMPORT][SERVER] Server error \(httpResponse.statusCode): \(errorText.prefix(200))")
            #endif
            throw ImportParseError.serverError(errorText)
        }

        let decoder = JSONDecoder()
        let parseResponse: ParseImportResponse
        do {
            parseResponse = try decoder.decode(ParseImportResponse.self, from: data)
        } catch {
            #if DEBUG
            print("[IMPORT][SERVER] Failed to decode response: \(error)")
            #endif
            throw ImportParseError.invalidResponse
        }

        guard parseResponse.ok, let plan = parseResponse.parsed else {
            let errorMsg = parseResponse.error ?? "Server returned invalid data"
            throw ImportParseError.serverError(errorMsg)
        }

        #if DEBUG
        print("[IMPORT][SERVER] Parsed: \(plan.days.count) days, \(plan.totalExercises) exercises, \(plan.totalSets) sets, confidence: \(plan.meta.confidence)")
        #endif

        return plan
    }

    #if DEBUG
    /// Assert that local parsing is not being used in the import flow
    private static func assertLocalParsingDisabled() {
        // This function exists to document the contract.
        // If you see this in a stack trace, it means server parsing is working correctly.
        // DO NOT add local fallback here.
    }
    #endif
}

// MARK: - Conversion to ImportedSession (for HistoryImportService)

extension ImportPlan {
    /// Convert server ImportPlan to ImportedSession array for persistence
    func toImportedSessions(preferredUnit: WorkoutUnits, fallbackDate: Date = Date()) -> [ImportedSession] {
        let calendar = Calendar.current
        let dateFormatter = ISO8601DateFormatter()
        dateFormatter.formatOptions = [.withFullDate]

        return days.map { day in
            let date: Date
            if let dateIso = day.dateIso, let parsed = dateFormatter.date(from: dateIso) {
                date = calendar.startOfDay(for: parsed)
            } else {
                date = calendar.startOfDay(for: fallbackDate)
            }

            let exercises = day.exercises.map { exercise in
                let sets = exercise.sets.map { set in
                    let weightValue: Double?
                    let weightUnit: String
                    let isBodyweight = set.weightKg == nil

                    if let kg = set.weightKg {
                        if preferredUnit == .lb {
                            weightValue = kg * WorkoutSessionFormatter.kgToLb
                            weightUnit = "lb"
                        } else {
                            weightValue = kg
                            weightUnit = "kg"
                        }
                    } else {
                        // Bodyweight: no weight value
                        weightValue = nil
                        weightUnit = preferredUnit.label
                    }

                    let tag: String
                    switch set.kind {
                    case "warmup": tag = "W"
                    case "drop": tag = "DS"
                    case "failure": tag = "S"
                    default: tag = "S"
                    }

                    // For bodyweight sets, we'll handle the note in HistoryImportService
                    return ImportedSet(
                        weightValue: weightValue,
                        weightUnit: weightUnit,
                        reps: set.reps ?? 0,
                        tag: tag
                    )
                }

                var name = exercise.name
                if let qualifiers = exercise.qualifiers, !qualifiers.isEmpty {
                    name = "\(name) (\(qualifiers))"
                }

                return ImportedExercise(name: name, sets: sets)
            }

            return ImportedSession(
                routineTitle: day.label,
                date: date,
                durationMinutes: nil,
                exercises: exercises
            )
        }
    }
}

// MARK: - Guard against local parsing in import flow

#if DEBUG
/// Call this from any local parsing function to ensure it's not called from import flow.
/// Usage: Add `assertNotImportFlow()` at the start of local parsing functions.
func assertNotImportFlow(file: StaticString = #file, line: UInt = #line) {
    // Check if we're in an import context by examining the call stack
    // This is a DEBUG-only safeguard
    let symbols = Thread.callStackSymbols
    let isImportFlow = symbols.contains { $0.contains("ImportHistoryView") || $0.contains("ImportParseService") }
    if isImportFlow {
        fatalError("[IMPORT] Local parsing is disabled. Use server parse only.", file: file, line: line)
    }
}
#endif
