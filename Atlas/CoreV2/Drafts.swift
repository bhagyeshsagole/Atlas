import ActivityKit
import Foundation
import OSLog

/// Unfinished sessions. Each account has its own files, and a file can only be
/// read while the device is unlocked.
struct Drafts {
    enum Kind: String, CaseIterable { case workout, climbing }

    enum Stored<Draft> {
        case missing
        /// The file exists but can't be read yet. Never treat this as an empty session.
        case unreadable
        case found(Draft)
    }

    struct Workout: SessionDraft {
        static let kind = Kind.workout
        var name: String
        var type: String
        var subtype: String?
        var templateId: UUID?
        var attachToWorkoutId: UUID?
        var entityId: UUID
        var startedAt: Date
        var content: SessionSnapshot
    }

    struct Climbing: SessionDraft {
        static let kind = Kind.climbing
        var name: String
        var gradeSystem: ClimbingGradeSystem
        var startedAt: Date
        var climbs: [ClimbAttempt]
        /// Missing in drafts from earlier versions.
        var workoutId: UUID?
    }

    /// Enough for a reminder while the device is locked. It holds no training data.
    struct Marker: Codable, Equatable {
        let name: String
        let startedAt: Date
    }

    private struct Envelope<Draft: Codable>: Codable {
        let owner: UUID
        let draft: Draft
    }

    var defaults = UserDefaults.standard

    // MARK: - Files

    static func key(_ kind: Kind, _ owner: UUID) -> String { "draft-\(kind.rawValue)-\(owner.atlasId).json" }

    @discardableResult
    func save<Draft: SessionDraft>(_ draft: Draft, for owner: UUID) -> Bool {
        mark(Marker(name: draft.name, startedAt: draft.startedAt), Draft.kind)
        do {
            try ProtectedFileStore.write(Envelope(owner: owner, draft: draft), key: Self.key(Draft.kind, owner))
            return true
        } catch {
            AppLogger.workout.error("[Drafts] Could not save the \(Draft.kind.rawValue) draft: \(error)")
            return false
        }
    }

    /// Reads this account's draft. A draft from a version that did not record its owner goes
    /// to the account that was already signed in. After a new sign-in its owner is unknown,
    /// so it is removed.
    func open<Draft: SessionDraft>(_ type: Draft.Type, for owner: UUID, returning: Bool) -> Stored<Draft> {
        switch load(type, for: owner) {
        case .found(let draft):
            removeUnowned(type.kind)
            return .found(draft)
        case .unreadable:
            return .unreadable
        case .missing:
            guard returning else {
                removeUnowned(type.kind)
                return .missing
            }
            let unowned = type.unowned(in: defaults)
            if case .found(let draft) = unowned, save(draft, for: owner) { removeUnowned(type.kind) }
            return unowned
        }
    }

    private func load<Draft: SessionDraft>(_ type: Draft.Type, for owner: UUID) -> Stored<Draft> {
        let key = Self.key(type.kind, owner)
        do {
            guard let stored = try ProtectedFileStore.read(Envelope<Draft>.self, key: key),
                  stored.owner == owner else { return .missing }
            return .found(stored.draft)
        } catch let error as DecodingError {
            // Keep the damaged file for inspection and let the athlete start again.
            ProtectedFileStore.setAside(key: key)
            ErrorMonitoring.capture(error, feature: "workout", operation: "read_\(type.kind.rawValue)_draft")
            return .missing
        } catch {
            return .unreadable
        }
    }

    func remove(_ kind: Kind, for owner: UUID?) {
        if let owner { ProtectedFileStore.remove(key: Self.key(kind, owner)) }
        removeUnowned(kind)
        mark(nil, kind)
    }

    /// Removes everything this device saved for a deleted account.
    static func erase(_ owner: UUID) {
        IntroHistory.erase(owner)
        for kind in Kind.allCases {
            ProtectedFileStore.remove(key: key(kind, owner))
            ProtectedFileStore.remove(key: key(kind, owner) + ProtectedFileStore.damagedSuffix)
        }
        ProtectedFileStore.remove(key: HealthKitSyncService.progressKey(for: owner))
        ProtectedFileStore.remove(key: SavedInsights.key(for: owner))
        TemplateDraft.remove(for: owner)
        RoutineTargets.remove(for: owner)
        PinnedTemplateGroups.remove(for: owner)
        MediaLibraryService.remove(for: owner)
    }

    // MARK: - Marker

    func mark(_ marker: Marker?, _ kind: Kind) {
        let key = "atlas.session.running.\(kind.rawValue)"
        if let marker, let data = try? JSONEncoder().encode(marker) {
            defaults.set(data, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }

    func marker(_ kind: Kind) -> Marker? {
        defaults.data(forKey: "atlas.session.running.\(kind.rawValue)")
            .flatMap { try? JSONDecoder().decode(Marker.self, from: $0) }
    }

    // MARK: - Drafts without an owner

    private func removeUnowned(_ kind: Kind) {
        let keys = switch kind {
        case .workout: Workout.Old.allKeys
        case .climbing: Climbing.Old.allKeys
        }
        keys.forEach(defaults.removeObject)
        if kind == .workout { ProtectedFileStore.remove(key: WorkoutLoggerService.snapshotKey) }
    }
}

protocol SessionDraft: Codable {
    static var kind: Drafts.Kind { get }
    var name: String { get }
    var startedAt: Date { get }
    static func unowned(in defaults: UserDefaults) -> Drafts.Stored<Self>
}

extension Drafts.Workout {
    enum Old {
        static let name = "wsm_session_name", type = "wsm_workout_type", subtype = "wsm_workout_subtype"
        static let template = "wsm_template_id", startedAt = "wsm_started_at", entity = "wsm_entity_id"
        static let allKeys = [name, type, subtype, template, startedAt, entity]
    }

    static func unowned(in defaults: UserDefaults) -> Drafts.Stored<Self> {
        guard let name = defaults.string(forKey: Old.name),
              let type = defaults.string(forKey: Old.type),
              let startedAt = defaults.object(forKey: Old.startedAt) as? Date else { return .missing }
        var content = SessionSnapshot(exercises: [], currentExerciseIndex: 0)
        do {
            content = try ProtectedFileStore.read(SessionSnapshot.self, key: WorkoutLoggerService.snapshotKey) ?? content
        } catch is DecodingError {
            ProtectedFileStore.setAside(key: WorkoutLoggerService.snapshotKey)
        } catch {
            return .unreadable
        }
        return .found(.init(
            name: name, type: type, subtype: defaults.string(forKey: Old.subtype),
            templateId: defaults.string(forKey: Old.template).flatMap(UUID.init(uuidString:)),
            entityId: defaults.string(forKey: Old.entity).flatMap(UUID.init(uuidString:)) ?? UUID(),
            startedAt: startedAt, content: content
        ))
    }
}

extension Drafts.Climbing {
    enum Old {
        static let active = "climb_session_active", name = "climb_session_name", system = "climb_grade_system"
        static let startedAt = "climb_started_at", climbs = "climb_climbs"
        static let allKeys = [active, name, system, startedAt, climbs]
    }

    static func unowned(in defaults: UserDefaults) -> Drafts.Stored<Self> {
        guard defaults.bool(forKey: Old.active),
              let name = defaults.string(forKey: Old.name),
              let startedAt = defaults.object(forKey: Old.startedAt) as? Date else { return .missing }
        return .found(.init(
            name: name,
            gradeSystem: defaults.string(forKey: Old.system).flatMap(ClimbingGradeSystem.init(rawValue:)) ?? .vScale,
            startedAt: startedAt,
            climbs: defaults.data(forKey: Old.climbs)
                .flatMap { try? JSONDecoder().decode([ClimbAttempt].self, from: $0) } ?? []
        ))
    }
}

/// What happened to the account on this device.
enum AccountChange: Equatable {
    /// `returning` is true when the device was already signed in to this account.
    case opened(UUID, returning: Bool)
    case closed
    case deleted(UUID)

    /// Runs before the first signed-in screen, so a saved session is ready for it.
    @MainActor
    static func updateSessions(_ change: AccountChange) {
        switch change {
        case .opened(let account, let returning):
            WorkoutSessionManager.shared.open(account, returning: returning)
            ClimbingSessionManager.shared.open(account, returning: returning)
            MediaLibraryService.shared.open(account, returning: returning)
            AppDeepLinkRouter.shared.open(account)
            AthleteSession.shared.open(account)
        case .closed:
            AthleteSession.shared.close()
            AppDeepLinkRouter.shared.forget()
            WorkoutSessionManager.shared.close()
            ClimbingSessionManager.shared.close()
            WorkoutFeedService.shared.forget()
            NutritionService.shared.forget()
            ExerciseService.shared.forget()
            SocialService.shared.forget()
            SavedVideosService.shared.forget()
            MediaLibraryService.shared.forget()
            CoachService.shared.forget()
            WidgetSnapshotStore.clear()
            NotificationService.shared.forget()
            DataExportService.removeArchives()
            Task {
                await MessagesService.shared.stop()
                await SocialNotificationService.shared.stop()
            }
            // A restart loses track of these, and the Lock Screen would keep showing the sets.
            Task.detached {
                for activity in Activity<WorkoutActivityAttributes>.activities {
                    await activity.end(nil, dismissalPolicy: .immediate)
                }
            }
        case .deleted(let account):
            Drafts.erase(account)
            AthleteSession.shared.erase(account)
        }
    }
}
