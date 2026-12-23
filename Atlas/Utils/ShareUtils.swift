import SwiftUI
import UIKit

// MARK: - ActivityShareSheet
// Shared UIKit wrapper for UIActivityViewController — used across multiple share flows.

struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

// MARK: - Strava formatter input types

struct StravaSet {
    let setNumber: Int
    let weightLb: Double?   // nil = bodyweight
    let reps: Int?
    let isWarmup: Bool
    let isEachHand: Bool
}

struct StravaExercise {
    let name: String
    let sets: [StravaSet]
    let sortKey: Date        // created_at of first set, for ordering
}

// MARK: - formatWorkoutForStrava
// Produces a clipboard-ready text summary in dual-unit format (kg | lb).

func formatWorkoutForStrava(
    title: String,
    startedAt: Date,
    exercises: [StravaExercise],
    workoutType: String = "lift"
) -> String {
    let hour = Calendar.current.component(.hour, from: startedAt)
    let timeOfDay: String
    switch hour {
    case 0..<12:  timeOfDay = "Morning"
    case 12..<17: timeOfDay = "Afternoon"
    case 17..<21: timeOfDay = "Evening"
    default:      timeOfDay = "Night"
    }

    let dateFormatter = DateFormatter()
    dateFormatter.dateFormat = "MMM dd, yyyy"
    let dateStr = dateFormatter.string(from: startedAt)

    let cleanedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
    let isStretch = workoutType == "stretch"

    let orderedExercises = exercises
        .filter { !$0.sets.isEmpty }
        .sorted { $0.sortKey < $1.sortKey }

    var exerciseLines: [String] = []

    if isStretch {
        // ── Stretching format ──────────────────────────────────────────────
        let sessionTitle = cleanedTitle.isEmpty ? "Stretching" : cleanedTitle
        let fullTitle = "\(timeOfDay) \(sessionTitle)"
        let header = """
        \(fullTitle)

        Exercises: \(orderedExercises.count)
        Date: \(dateStr)
        """

        for ex in orderedExercises {
            var lines: [String] = [ex.name]
            for s in ex.sets {
                let secs = s.reps ?? 0
                if secs > 0 {
                    lines.append("S\(s.setNumber): BW × \(secs)s")
                }
            }
            exerciseLines.append(lines.joined(separator: "\n"))
        }

        let body = exerciseLines.joined(separator: "\n\n")
        return header + (body.isEmpty ? "" : "\n\n" + body)

    } else {
        // ── Lifting format (original) ──────────────────────────────────────
        var totalVolumeLb: Double = 0
        var totalSets = 0
        var totalReps = 0

        for ex in orderedExercises {
            var lines: [String] = [ex.name]
            for s in ex.sets {
                let warmupTag = s.isWarmup ? " (warmup)" : ""
                if let lb = s.weightLb {
                    let kg = lb * 0.453592
                    let reps = s.reps ?? 0
                    let eachHandTag = s.isEachHand ? " each hand" : ""
                    lines.append("S\(s.setNumber)\(warmupTag): \(String(format: "%.1f", kg)) kg | \(String(format: "%.0f", lb)) lb\(eachHandTag) × \(reps)")
                    totalVolumeLb += (s.isEachHand ? (lb * 2.0) : lb) * Double(reps)
                    totalReps += reps
                    totalSets += 1
                } else if let reps = s.reps, reps > 0 {
                    lines.append("S\(s.setNumber)\(warmupTag): BW × \(reps)")
                    totalReps += reps
                    totalSets += 1
                }
            }
            exerciseLines.append(lines.joined(separator: "\n"))
        }

        let totalVolumeKg = totalVolumeLb * 0.453592
        let baseTitle = cleanedTitle.isEmpty ? "Weight Training" : cleanedTitle
        let fullTitle = baseTitle.lowercased().contains("weight training")
            ? baseTitle
            : "\(baseTitle) Weight Training"
        let header = """
        \(timeOfDay) \(fullTitle)

        Total Volume: \(String(format: "%.0f", totalVolumeKg)) kg | \(String(format: "%.0f", totalVolumeLb)) lb
        Sets: \(totalSets) | Reps: \(totalReps)
        Date: \(dateStr)
        """

        let body = exerciseLines.joined(separator: "\n\n")
        return header + (body.isEmpty ? "" : "\n\n" + body)
    }
}
