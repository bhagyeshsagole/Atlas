import OSLog
import Foundation
import HealthKit

final class VitalsMonitor: @unchecked Sendable {
    static let shared = VitalsMonitor()

    let outlierStdDevThreshold = 2.0
    let consecutiveSamplesRequired = 2
    let alertCooldown: TimeInterval = 3 * 60 * 60

    private let store = HKHealthStore()
    private let lock = NSLock()
    private var observerQueries: [HKObserverQuery] = []
    private var consecutiveOutliers: [String: Int] = [:]
    private var lastProcessedSample: [String: UUID] = [:]
    private var isMonitoring = false

    private struct Metric {
        let key: String
        let name: String
        let identifier: HKQuantityTypeIdentifier
        let unit: HKUnit
        let unitLabel: String
        let candidateDeviationFraction: Double
    }

    private let metrics: [Metric] = [
        Metric(key: "heartRate", name: "Heart Rate", identifier: .heartRate,
               unit: .count().unitDivided(by: .minute()), unitLabel: "bpm", candidateDeviationFraction: 0.15),
        Metric(key: "restingHeartRate", name: "Resting Heart Rate", identifier: .restingHeartRate,
               unit: .count().unitDivided(by: .minute()), unitLabel: "bpm", candidateDeviationFraction: 0.10),
        Metric(key: "hrv", name: "Heart Rate Variability", identifier: .heartRateVariabilitySDNN,
               unit: .secondUnit(with: .milli), unitLabel: "ms", candidateDeviationFraction: 0.15)
    ]

    private init() {}

    func requestAuthorization(completion: @escaping (Bool, Error?) -> Void) {
        guard HKHealthStore.isHealthDataAvailable() else {
            completion(false, nil)
            return
        }
        let types = Set(metrics.compactMap { HKObjectType.quantityType(forIdentifier: $0.identifier) })
        store.requestAuthorization(toShare: [], read: types) { granted, error in
            completion(granted, error)
        }
    }

    func startMonitoring() {
        lock.lock()
        guard !isMonitoring else { lock.unlock(); return }
        isMonitoring = true
        lock.unlock()

        for metric in metrics {
            guard let type = HKObjectType.quantityType(forIdentifier: metric.identifier) else { continue }
            let query = HKObserverQuery(sampleType: type, predicate: nil) { [weak self] _, completion, error in
                guard let self else { completion(); return }
                guard error == nil else { completion(); return }
                self.evaluateLatestSample(for: metric, type: type, completion: completion)
            }
            observerQueries.append(query)
            store.execute(query)
            store.enableBackgroundDelivery(for: type, frequency: .immediate) { _, error in
                if let error { AppLogger.health.error("[Vitals] Background delivery failed for \(metric.key): \(error)") }
            }
        }
    }

    /// Unregisters the retired outlier-alert pipeline, including HealthKit
    /// background delivery enabled by older builds.
    @MainActor
    func disableMonitoring() {
        lock.lock()
        let queries = observerQueries
        observerQueries.removeAll()
        isMonitoring = false
        lock.unlock()

        queries.forEach(store.stop)
        for metric in metrics {
            guard let type = HKObjectType.quantityType(forIdentifier: metric.identifier) else { continue }
            store.disableBackgroundDelivery(for: type) { _, _ in }
        }
        NotificationService.shared.removeLegacyVitalsNotifications()
    }

    private func evaluateLatestSample(
        for metric: Metric,
        type: HKQuantityType,
        completion: @escaping () -> Void
    ) {
        let start = Calendar.current.date(byAdding: .day, value: -14, to: Date())
        let predicate = start.map { HKQuery.predicateForSamples(withStart: $0, end: nil, options: .strictStartDate) }
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)
        let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: 100, sortDescriptors: [sort]) { [weak self] _, samples, _ in
            defer { completion() }
            guard let self,
                  let values = samples as? [HKQuantitySample],
                  values.count >= 10,
                  let latest = values.first else { return }

            self.lock.lock()
            let alreadyProcessed = self.lastProcessedSample[metric.key] == latest.uuid
            if !alreadyProcessed { self.lastProcessedSample[metric.key] = latest.uuid }
            self.lock.unlock()
            guard !alreadyProcessed else { return }

            let candidate = latest.quantity.doubleValue(for: metric.unit)
            let baseline = values.dropFirst().map { $0.quantity.doubleValue(for: metric.unit) }
            let mean = baseline.reduce(0, +) / Double(baseline.count)
            guard mean > 0,
                  abs(candidate - mean) / mean >= metric.candidateDeviationFraction else {
                self.recordNormal(metric.key)
                return
            }

            // Standard deviation is intentionally calculated only after the cheap
            // relative-deviation guard identifies an actual outlier candidate.
            let variance = baseline.reduce(0) { $0 + pow($1 - mean, 2) } / Double(baseline.count)
            let stddev = sqrt(variance)
            guard stddev > 0, abs(candidate - mean) >= self.outlierStdDevThreshold * stddev else {
                self.recordNormal(metric.key)
                return
            }
            self.recordOutlier(metric: metric, value: candidate)
        }
        store.execute(query)
    }

    private func recordNormal(_ key: String) {
        lock.lock(); consecutiveOutliers[key] = 0; lock.unlock()
    }

    private func recordOutlier(metric: Metric, value: Double) {
        lock.lock()
        let count = (consecutiveOutliers[metric.key] ?? 0) + 1
        consecutiveOutliers[metric.key] = count
        let cooldownKey = "vitals.lastAlert.\(metric.key)"
        let lastAlert = UserDefaults.standard.object(forKey: cooldownKey) as? Date
        let cooldownPassed = lastAlert.map { Date().timeIntervalSince($0) >= alertCooldown } ?? true
        let shouldAlert = count >= consecutiveSamplesRequired && cooldownPassed
        if shouldAlert {
            consecutiveOutliers[metric.key] = 0
            UserDefaults.standard.set(Date(), forKey: cooldownKey)
        }
        lock.unlock()

        guard shouldAlert else { return }

        // Automatic "unusual vitals" notifications are intentionally disabled.
        // Samples remain available to the app's recovery views.
        AppLogger.health.warning("[Vitals] Suppressed \(metric.name) outlier notification")
    }
}
