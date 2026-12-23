import Foundation
import SwiftUI

struct WhatsNewFeature: Identifiable {
    let id: String
    let title: String
    let detail: String
    let systemImage: String
    let tint: Color
}

struct WhatsNewRelease: Identifiable {
    var id: String { version }
    let version: String
    let features: [WhatsNewFeature]
}

enum LocalWhatsNewProvider {
    static func release(for version: String) -> WhatsNewRelease? {
        releases.first { $0.version == version }
    }

    static let releases: [WhatsNewRelease] = [
        WhatsNewRelease(
            version: "1.0",
            features: [
                WhatsNewFeature(
                    id: "widgets",
                    title: "Atlas at a Glance",
                    detail: "Add workout, nutrition, recovery, and streak widgets to your Home Screen.",
                    systemImage: "widget.large",
                    tint: Theme.metricSleep
                ),
                WhatsNewFeature(
                    id: "siri",
                    title: "Ready for Siri",
                    detail: "Start workouts, log nutrition, and find Atlas data with natural voice requests and Shortcuts.",
                    systemImage: "waveform.badge.mic",
                    tint: Theme.accentLifting
                ),
                WhatsNewFeature(
                    id: "meal-photo",
                    title: "Photo Meal Logging",
                    detail: "Take or choose a meal photo and let Atlas suggest editable foods and nutrition before you save.",
                    systemImage: "camera.macro",
                    tint: Theme.metricProtein
                ),
            ]
        ),
    ]
}

final class WhatsNewVersionTracker {
    private let defaults: UserDefaults
    let currentVersion: String
    private let storageKey: String

    init(
        defaults: UserDefaults = .standard,
        currentVersion: String? = nil,
        storageKey: String = "whatsNew.lastShownVersion"
    ) {
        self.defaults = defaults
        self.currentVersion = currentVersion
            ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            ?? "1.0"
        self.storageKey = storageKey
    }

    var lastShownVersion: String? {
        defaults.string(forKey: storageKey)
    }

    /// First installs use onboarding instead. Existing installs see each later
    /// marketing-version release once, provided local content exists for it.
    func shouldShow() -> Bool {
        guard let lastShownVersion else {
            markCurrentVersionShown()
            return false
        }
        return currentVersion.compare(lastShownVersion, options: .numeric) == .orderedDescending
    }

    func markCurrentVersionShown() {
        defaults.set(currentVersion, forKey: storageKey)
    }
}
