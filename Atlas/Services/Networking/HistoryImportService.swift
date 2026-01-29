//
//  HistoryImportService.swift
//  Atlas
//
//  What this file is:
//  - Service for importing workout history from messy text logs using a local parser.
//
//  Where it's used:
//  - Called from ImportHistoryView when user pastes or uploads workout logs.
//
//  Key concepts:
//  - Uses a resilient local parser (HistoryImportParser) to handle messy, multi-day input.
//  - Supports mixed units, missing data, and various log formats.
//  - Implements idempotency to avoid duplicate imports (checks by date + routine title).
//
//  Safe to change:
//  - Parser tuning for better coverage.
//  - Validation rules for imported data.
//
//  NOT safe to change:
//  - ImportedSession structure without updating consumers.
//  - Idempotency logic without careful testing.
//

import Foundation
import SwiftData

struct ImportPersistResult {
    let imported: Int
    let skipped: Int
    let sessions: [WorkoutSession]
    let warnings: [ImportWarning]

    var totalExercises: Int {
        sessions.reduce(0) { $0 + $1.exercises.count }
    }

    var totalSets: Int {
        sessions.reduce(0) { partial, session in
            partial + session.exercises.reduce(0) { $0 + $1.sets.count }
        }
    }
}

/// Represents a parsed workout session before import
struct ImportedSession: Identifiable, Codable, Equatable {
    let id: UUID
    let routineTitle: String
    let date: Date
    let durationMinutes: Int?
    var exercises: [ImportedExercise]
    var isValid: Bool {
        !routineTitle.isEmpty && !exercises.isEmpty
    }

    init(id: UUID = UUID(), routineTitle: String, date: Date, durationMinutes: Int?, exercises: [ImportedExercise]) {
        self.id = id
        self.routineTitle = routineTitle
        self.date = date
        self.durationMinutes = durationMinutes
        self.exercises = exercises
    }
}

struct ImportedExercise: Identifiable, Codable, Equatable {
    let id: UUID
    let name: String
    var sets: [ImportedSet]

    init(id: UUID = UUID(), name: String, sets: [ImportedSet]) {
        self.id = id
        self.name = name
        self.sets = sets
    }
}

struct ImportedSet: Identifiable, Codable, Equatable {
    let id: UUID
    let weightValue: Double?
    let weightUnit: String // "kg" or "lb"
    let reps: Int
    let tag: String // "W", "S", or "DS"

    init(id: UUID = UUID(), weightValue: Double?, weightUnit: String, reps: Int, tag: String = "S") {
        self.id = id
        self.weightValue = weightValue
        self.weightUnit = weightUnit
        self.reps = reps
        self.tag = tag
    }
}

enum HistoryImportError: LocalizedError {
    case emptyInput
    case importFailed(String)

    var errorDescription: String? {
        switch self {
        case .emptyInput:
            return "No workout log text provided."
        case .importFailed(let message):
            return "Failed to import workouts: \(message)"
        }
    }
}

@MainActor
final class HistoryImportService {

    /// Parse workout history text using the local resilient parser.
    static func parseWorkoutHistory(rawText: String, preferredUnit: WorkoutUnits, now: Date = Date()) async -> ImportResult {
        return HistoryImportParser.parse(text: rawText, preferredUnit: preferredUnit, now: now)
    }

    /// Import parsed sessions to SwiftData with idempotency check
    /// Returns (imported count, skipped count, list of imported WorkoutSession objects for syncing)
    static func importSessions(_ result: ImportResult, to context: ModelContext) -> ImportPersistResult {
        var imported = 0
        var skipped = 0
        var importedSessions: [WorkoutSession] = []
        var warnings = result.warnings
        let calendar = Calendar.current
        let existingSessions = (try? context.fetch(FetchDescriptor<WorkoutSession>())) ?? []

        for session in result.sessions where session.isValid {
            // Idempotency check: skip if session with same title and date already exists
            let startOfDay = calendar.startOfDay(for: session.date)
            let endOfDay = calendar.date(byAdding: .day, value: 1, to: startOfDay) ?? session.date
            let isDuplicate = existingSessions.contains { existing in
                existing.routineTitle.caseInsensitiveCompare(session.routineTitle) == .orderedSame &&
                existing.startedAt >= startOfDay &&
                existing.startedAt < endOfDay
            }

            if isDuplicate {
                skipped += 1
                warnings.append(ImportWarning(message: "Skipped duplicate session \(session.routineTitle).", line: nil))
                continue
            }

            let endedAt = session.durationMinutes.map { session.date.addingTimeInterval(TimeInterval($0 * 60)) } ?? session.date.addingTimeInterval(45 * 60)
            let startedAt = session.date

            // Calculate totals
            var totalSets = 0
            var totalReps = 0
            var volumeKg: Double = 0

            let exerciseLogs = session.exercises.enumerated().map { index, exercise in
                let setLogs = exercise.sets.map { set in
                    let weightKg: Double?
                    if let weight = set.weightValue {
                        // Convert to kg if needed
                        weightKg = set.weightUnit.lowercased() == "lb" ? weight / WorkoutSessionFormatter.kgToLb : weight
                    } else {
                        weightKg = nil
                    }

                    totalSets += 1
                    totalReps += set.reps
                    if let wkg = weightKg {
                        volumeKg += wkg * Double(set.reps)
                    }

                    let unit: WorkoutUnits = set.weightUnit.lowercased() == "lb" ? .lb : .kg
                    return SetLog(
                        tag: set.tag,
                        weightKg: weightKg,
                        reps: set.reps,
                        enteredUnit: unit,
                        enteredWeight: set.weightValue,  // Preserve original entered value for display
                        createdAt: session.date,
                        updatedAt: session.date
                    )
                }

                return ExerciseLog(
                    name: exercise.name,
                    orderIndex: index,
                    updatedAt: session.date,
                    sets: setLogs
                )
            }

            // Create workout session
            // Infer predominant unit from sets for session-level unit tracking
            let allUnits = session.exercises.flatMap { $0.sets }.map { $0.weightUnit.lowercased() }
            let lbCount = allUnits.filter { $0 == "lb" }.count
            let sessionUnit: WorkoutUnits = lbCount > allUnits.count / 2 ? .lb : .kg

            let workoutSession = WorkoutSession(
                id: session.id,
                routineId: nil,
                routineTitle: session.routineTitle,
                weightUnit: sessionUnit,
                displayUnit: sessionUnit,
                volumeValue: sessionUnit == .kg ? volumeKg : volumeKg * WorkoutSessionFormatter.kgToLb,
                startedAt: startedAt,
                endedAt: endedAt,
                totalSets: totalSets,
                totalReps: totalReps,
                volumeKg: volumeKg,
                isCompleted: true,
                durationSeconds: session.durationMinutes.map { $0 * 60 },
                updatedAt: endedAt,
                exercises: exerciseLogs
            )
            let detail = SessionDetailTextBuilder.build(session: workoutSession)
            workoutSession.detailText = detail.isEmpty ? nil : detail

            context.insert(workoutSession)
            importedSessions.append(workoutSession)
            imported += 1
        }

        do {
            if imported > 0, context.hasChanges {
                try context.save()
            }
        } catch {
            warnings.append(ImportWarning(message: "Context save failed: \(error.localizedDescription)", line: nil))
        }

        #if DEBUG
        let debugSessions = importedSessions.count
        let debugExercises = importedSessions.reduce(0) { $0 + $1.exercises.count }
        let debugSets = importedSessions.reduce(0) { $0 + $1.exercises.reduce(0) { $0 + $1.sets.count } }
        print("[IMPORT] sessions=\(debugSessions) exercises=\(debugExercises) sets=\(debugSets) warnings=\(warnings.count)")
        #endif

        return ImportPersistResult(imported: imported, skipped: skipped, sessions: importedSessions, warnings: warnings)
    }
}
