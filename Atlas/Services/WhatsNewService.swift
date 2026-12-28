import Foundation

struct WhatsNewFeature: Identifiable {
    let id: String
    let title: String
    let detail: String
    let systemImage: String
    let role: DotRole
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
            version: "2.0",
            features: [
                WhatsNewFeature(id: "pentagon", title: "Your day in five parts", detail: "Sleep, food, protein, training and your goal fill a pentagon of dots. Tap a part to add something. The middle shows how your body answered.", systemImage: "pentagon", role: .goalStep),
                WhatsNewFeature(id: "goals", title: "Goals that grow every week", detail: "Pick better sleep, your weight, a run or a lift. You get one step for each day, and every week adds a layer.", systemImage: "flag", role: .training),
                WhatsNewFeature(id: "sessions", title: "Sessions and routines", detail: "Start an empty session, pick from over 450 exercises, or tell Atlas what you want to train and it plans one. Save the ones you repeat as routines.", systemImage: "dumbbell", role: .training),
                WhatsNewFeature(id: "tabs", title: "Three tabs", detail: "Today, Goals and Progress. Workouts, food and friends open from there.", systemImage: "square.grid.3x1.below.line.grid.1x2", role: .energy),
                WhatsNewFeature(id: "ask", title: "The Atlas chat", detail: "Tap the ring next to the tabs. Write or photograph what you ate or trained and Atlas logs it, or ask about your own numbers. Type / to choose what to log. It asks before it sends any.", systemImage: "text.bubble", role: .sleep),
                WhatsNewFeature(id: "rankings", title: "Where your lifts stand", detail: "Compare your big three with people of your sex, age and weight who compete. Only you see it.", systemImage: "chart.bar", role: .protein),
            ]
        ),
        WhatsNewRelease(
            version: "1.0",
            features: [
                WhatsNewFeature(
                    id: "widgets",
                    title: "Atlas on your Home Screen",
                    detail: "Add widgets for workouts, food, recovery and your streak.",
                    systemImage: "widget.large",
                    role: .sleep
                ),
                WhatsNewFeature(
                    id: "siri",
                    title: "Ask Siri",
                    detail: "Start a workout, log food or ask for a number with your voice or a shortcut.",
                    systemImage: "waveform.badge.mic",
                    role: .training
                ),
                WhatsNewFeature(
                    id: "meal-photo",
                    title: "Meals from a photo",
                    detail: "Take or choose a photo. Atlas suggests the foods and amounts, and you check them before you save.",
                    systemImage: "camera.macro",
                    role: .protein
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
