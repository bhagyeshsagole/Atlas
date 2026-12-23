import Foundation
import HealthKit

// MARK: - Daily Health Snapshot

struct HealthMetrics {
    let date: Date
    let restingHeartRate: Double?   // bpm
    let hrvMS: Double?              // SDNN in ms
    let sleepHours: Double?
    let sleepQuality: SleepQuality?
    let steps: Int?
    let readinessScore: ReadinessScore

    enum SleepQuality: String, Codable {
        case good, fair, poor
    }

    enum ReadinessScore: String, Codable, CaseIterable {
        case peak
        case optimal
        case adequate
        case fatigued
        case recovery

        /// `health_metrics` accepts three colors and rejects a row with anything else.
        var stored: String {
            switch self {
            case .peak, .optimal, .adequate: "green"
            case .fatigued: "yellow"
            case .recovery: "red"
            }
        }

        var label: String {
            switch self {
            case .peak:     return "Peak Form"
            case .optimal:  return "Fully Recovered"
            case .adequate: return "On Baseline"
            case .fatigued: return "Below Baseline"
            case .recovery: return "High Stress Load"
            }
        }

        var message: String {
            switch self {
            case .peak:
                return "Morning recovery signals are running above your baseline trend."
            case .optimal:
                return "Morning HRV, resting HR, and sleep support normal training."
            case .adequate:
                return "Metrics are tracking within your normal baseline range."
            case .fatigued:
                return "One or more morning recovery signals have dipped below baseline."
            case .recovery:
                return "Multiple recovery signals are significantly off baseline."
            }
        }

        /// Point-based readiness with rolling averages. Hard failure conditions override.
        static func compute(
            hrv: Double?,
            rhr: Double?,
            sleepHours: Double?,
            avgHRV: Double?,
            avgRHR: Double?
        ) -> ReadinessScore {
            let poorSleep = sleepHours.map { $0 < 5.0 } ?? false
            let lowSleep = sleepHours.map { $0 < 5.5 } ?? false
            let hrvSuppressed = hrv.flatMap { h in
                avgHRV.flatMap { avg in avg > 0 ? h < avg * 0.75 : nil }
            } ?? false
            let rhrElevated = rhr.flatMap { r in
                avgRHR.flatMap { avg in avg > 0 ? r > avg * 1.12 : nil }
            } ?? false

            // One isolated HRV drop is noisy. Escalate to recovery only when it
            // lines up with elevated RHR, poor sleep, or very short sleep.
            if poorSleep { return .recovery }
            if hrvSuppressed && (rhrElevated || lowSleep) { return .recovery }
            if rhrElevated && lowSleep { return .recovery }

            var score = 0
            var maxScore = 0

            // Sleep
            if let sleep = sleepHours {
                maxScore += 3
                if      sleep >= 8.5 { score += 3 }
                else if sleep >= 7.5 { score += 2 }
                else if sleep >= 6.5 { score += 1 }
                else if sleep < 5.5  { score -= 1 }
            }

            // HRV vs rolling avg
            if let h = hrv {
                if let avg = avgHRV, avg > 0 {
                    maxScore += 3
                    let ratio = h / avg
                    if      ratio >= 1.12 { score += 3 }
                    else if ratio >= 1.0  { score += 2 }
                    else if ratio >= 0.88 { score += 1 }
                    else if ratio < 0.80  { score -= 1 }
                } else {
                    maxScore += 2
                    if      h >= 65 { score += 2 }
                    else if h >= 40 { score += 1 }
                }
            }

            // RHR vs rolling avg (lower = better)
            if let r = rhr {
                if let avg = avgRHR, avg > 0 {
                    maxScore += 3
                    let ratio = r / avg
                    if      ratio <= 0.95 { score += 3 }
                    else if ratio <= 1.0  { score += 2 }
                    else if ratio <= 1.06 { score += 1 }
                    else if ratio > 1.10  { score -= 1 }
                } else {
                    maxScore += 2
                    if      r <= 52 { score += 2 }
                    else if r <= 65 { score += 1 }
                }
            }

            guard maxScore > 0 else { return .adequate }
            let fraction = Double(max(score, 0)) / Double(maxScore)

            if fraction >= 0.83 { return .peak }
            if fraction >= 0.60 { return .optimal }
            if fraction >= 0.35 { return .adequate }
            return .fatigued
        }

        /// Fallback when no rolling average available
        static func computeSimple(hrv: Double?, rhr: Double?, sleepHours: Double?) -> ReadinessScore {
            compute(hrv: hrv, rhr: rhr, sleepHours: sleepHours, avgHRV: nil, avgRHR: nil)
        }
    }
}

// MARK: - Supabase health_metrics row

struct HealthMetricsRow: Codable {
    let id: UUID?
    let user_id: String
    let date: String          // "YYYY-MM-DD"
    let resting_heart_rate: Double?
    let hrv_ms: Double?
    let sleep_hours: Double?
    let sleep_quality: String?
    let readiness_score: String
    let steps: Int?

    static func dateString(from date: Date) -> String {
        // A fixed locale, because the athlete's calendar can count years differently.
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = .current
        return f.string(from: date)
    }
}

// MARK: - Workout Completion

struct WorkoutRow: Codable {
    let id: UUID
    let user_id: UUID
    let workout_type: String
    let workout_subtype: String?
    let started_at: String
    let ended_at: String?
}

// MARK: - HealthKit Workout

struct HKWorkoutSummary {
    let hkUUID: UUID
    let workoutType: HKWorkoutActivityType
    let startDate: Date
    let endDate: Date
    let durationSeconds: Double
    let activeCalories: Double?
    let runDetails: HKRunDetails?
}

struct HKRunDetails {
    let distanceKm: Double
    let avgPaceSecPerKm: Int?
    let avgHeartRate: Double?
    let maxHeartRate: Double?
    let elevationGainM: Double?
    let splits: [KmSplit]
}

struct KmSplit: Codable {
    let km: Int
    let paceSecPerKm: Int
    let heartRate: Double?
}
