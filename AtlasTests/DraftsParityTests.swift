import Foundation
import Testing
import UIKit
@testable import Atlas

/// Uses the real protected files and separate defaults. Each manager stands for one launch.
@MainActor
@Suite("F-295…297 unfinished sessions", .serialized)
struct DraftsParityTests {
    private let account = UUID()
    private let other = UUID()

    private func withDrafts(_ body: (Drafts) async throws -> Void) async throws {
        let suite = "atlas.test.\(UUID().uuidString)"
        let drafts = Drafts(defaults: try #require(UserDefaults(suiteName: suite)))
        let snapshot = ProtectedFileStore.url(WorkoutLoggerService.snapshotKey)
        try? FileManager.default.removeItem(at: snapshot)
        defer {
            for owner in [account, other] {
                for kind in Drafts.Kind.allCases { unlock(Drafts.key(kind, owner)) }
                Drafts.erase(owner)
            }
            unlock(WorkoutLoggerService.snapshotKey)
            try? FileManager.default.removeItem(at: snapshot)
            UserDefaults.standard.removePersistentDomain(forName: suite)
        }
        try await body(drafts)
    }

    // The simulator has no data protection. A file without read permission fails the same way.
    private func lock(_ key: String) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: ProtectedFileStore.url(key).path)
    }

    private func unlock(_ key: String) {
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: ProtectedFileStore.url(key).path)
    }

    private func session(attach: UUID? = nil, started: TimeInterval = -600) -> WorkoutLoggerService {
        let logger = WorkoutLoggerService(name: "Push", workoutType: "lift", workoutSubtype: "push",
                                          templateId: UUID(), attachToWorkoutId: attach)
        logger.startedAt = .now + started
        logger.exercises = [LoggedExercise(exercise: bench, prefillSets: [
            LoggedSet(id: UUID(), weightText: "185", repsText: "5", isWarmup: false, isEachHand: false),
            LoggedSet(id: UUID(), weightText: "95", repsText: "10", isWarmup: true, isEachHand: true)
        ])]
        logger.exercises[0].note = "Pause at the chest"
        logger.addedExercises = [bench]
        return logger
    }

    private let bench = Exercise(id: UUID(), name: "Bench Press", muscle_group: "chest", category: "barbell",
                                 is_default: true, created_by: nil)

    private func launch(_ drafts: Drafts, _ account: UUID, returning: Bool = true) -> WorkoutSessionManager {
        let manager = WorkoutSessionManager(drafts: drafts)
        manager.open(account, returning: returning)
        return manager
    }

    // MARK: Restart

    @Test("A relaunch restores every set, note and identity without presenting the logger")
    func relaunch() async throws {
        try await withDrafts { drafts in
            let attached = UUID()
            let first = launch(drafts, account)
            let logger = session(attach: attached)
            first.startSession(logger)
            logger.exercises[0].sets[0].repsText = "6"
            first.minimise()

            let second = launch(drafts, account)
            let restored = try #require(second.activeLogger)
            #expect(restored.sessionName == "Push" && restored.workoutType == "lift" && restored.workoutSubtype == "push")
            #expect(restored.templateId == logger.templateId)
            #expect(restored.attachToWorkoutId == attached)
            #expect(restored.sessionEntityId == logger.sessionEntityId)
            #expect(abs(restored.startedAt.timeIntervalSince(logger.startedAt)) < 0.01)
            #expect(restored.elapsedSeconds >= 600)
            #expect(restored.exercises.map(\.exercise) == [bench])
            #expect(restored.exercises[0].sets.map(\.weightText) == ["185", "95"])
            #expect(restored.exercises[0].sets.map(\.repsText) == ["6", "10"])
            #expect(restored.exercises[0].sets.map(\.isWarmup) == [false, true])
            #expect(restored.exercises[0].sets.map(\.isEachHand) == [false, true])
            #expect(restored.exercises[0].note == "Pause at the chest")
            #expect(restored.addedExercises == [bench])
            #expect(!second.isWorkoutPresented)
            #expect(drafts.marker(.workout)?.name == "Push")
            second.endSession()
            first.endSession()
        }
    }

    @Test("A reminder tapped before the session is restored opens it")
    func earlyResume() async throws {
        try await withDrafts { drafts in
            let first = launch(drafts, account)
            first.startSession(session())
            let second = WorkoutSessionManager(drafts: drafts)
            second.resume()
            second.open(account, returning: true)
            #expect(second.isWorkoutPresented)
            second.endSession()
            second.resume()
            #expect(!second.isWorkoutPresented)
            first.endSession()
        }
    }

    @Test("Starting again shows the running session and keeps its sets")
    func startAgain() async throws {
        try await withDrafts { drafts in
            let manager = launch(drafts, account)
            let running = session(), extra = WorkoutLoggerService(name: "Legs", workoutType: "lift")
            manager.startSession(running)
            manager.minimise()
            extra.startTimer()
            manager.startSession(extra)
            #expect(manager.activeLogger === running && manager.isWorkoutPresented)
            #expect(drafts.marker(.workout)?.name == "Push")
            manager.endSession()
        }
    }

    @Test("A workout and a climb can't run at the same time")
    func oneSession() async throws {
        let workout = WorkoutSessionManager.shared, climb = ClimbingSessionManager.shared
        try #require(!workout.isSessionActive && !climb.isSessionActive)
        defer {
            workout.endSession()
            climb.endSession()
        }
        climb.startSession()
        let climbing = try #require(climb.activeLogger)
        climb.minimise()
        workout.startSession(session())
        #expect(!workout.isSessionActive && !workout.isWorkoutPresented)
        #expect(climb.activeLogger === climbing && climb.isSessionPresented)
        climb.endSession()

        let running = session()
        workout.startSession(running)
        workout.minimise()
        climb.startSession()
        #expect(!climb.isSessionActive && workout.activeLogger === running && workout.isWorkoutPresented)
    }

    @Test("A session older than four hours waits for the athlete and keeps its identity")
    func stale() async throws {
        try await withDrafts { drafts in
            let first = launch(drafts, account)
            let logger = session(started: -5 * 3600)
            first.startSession(logger)
            let second = launch(drafts, account)
            #expect(second.hasStalePersisted && second.staleName == "Push" && !second.isSessionActive)
            second.resumeStalePersisted()
            #expect(second.activeLogger?.sessionEntityId == logger.sessionEntityId)
            #expect(second.activeLogger?.exercises.first?.sets.count == 2)
            #expect(second.isWorkoutPresented && !second.hasStalePersisted)

            let third = launch(drafts, account)
            third.clearPersisted()
            #expect(!third.hasStalePersisted)
            #expect(!launch(drafts, account).hasStalePersisted)
            second.endSession()
            first.endSession()
        }
    }

    // MARK: Accounts

    @Test("Signing out hides the session, another account never sees it, and it returns to its owner")
    func accounts() async throws {
        try await withDrafts { drafts in
            let manager = launch(drafts, account)
            let logger = session()
            manager.startSession(logger)
            manager.close()
            #expect(!manager.isSessionActive && !manager.isWorkoutPresented)
            #expect(drafts.marker(.workout) == nil)

            manager.open(other, returning: false)
            #expect(!manager.isSessionActive && !manager.hasStalePersisted)
            let second = session()
            second.sessionName = "Legs"
            manager.startSession(second)

            // Opening an account directly closes the one before it.
            manager.open(account, returning: true)
            #expect(manager.activeLogger?.sessionEntityId == logger.sessionEntityId)
            manager.endSession()
            manager.open(other, returning: true)
            #expect(manager.activeLogger?.sessionName == "Legs")
            manager.endSession()
        }
    }

    @Test("A draft copied into another account's file is refused, and deletion removes only its owner's files")
    func ownership() async throws {
        try await withDrafts { drafts in
            let climb = Drafts.Climbing(name: "Climb", gradeSystem: .vScale, startedAt: .now, climbs: [])
            drafts.save(climb, for: account)
            let mine = ProtectedFileStore.url(Drafts.key(.climbing, account))
            let theirs = ProtectedFileStore.url(Drafts.key(.climbing, other))
            try FileManager.default.copyItem(at: mine, to: theirs)
            guard case .missing = drafts.open(Drafts.Climbing.self, for: other, returning: true) else {
                Issue.record("Opened a draft that names another account")
                return
            }
            Drafts.erase(other)
            #expect(FileManager.default.fileExists(atPath: mine.path))
            #expect(!FileManager.default.fileExists(atPath: theirs.path))
        }
    }

    // MARK: Finish and discard

    @Test("Discarding removes the draft and later background saves don't bring it back")
    func discard() async throws {
        try await withDrafts { drafts in
            let manager = launch(drafts, account)
            let logger = session()
            manager.startSession(logger)
            manager.endSession()
            logger.saveSnapshot()
            NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
            try await Task.sleep(for: .milliseconds(100))
            #expect(!FileManager.default.fileExists(atPath: ProtectedFileStore.url(Drafts.key(.workout, account)).path))
            #expect(drafts.marker(.workout) == nil)
            #expect(!launch(drafts, account).isSessionActive)
        }
    }

    // MARK: Locked and damaged files

    @Test("A launch while the device is locked waits, then restores the untouched session")
    func lockedLaunch() async throws {
        try await withDrafts { drafts in
            let first = launch(drafts, account)
            first.startSession(session())
            let key = Drafts.key(.workout, account)
            try lock(key)

            let second = launch(drafts, account)
            #expect(!second.isSessionActive && !second.hasStalePersisted)
            second.resume()
            unlock(key)
            NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
            for _ in 0..<50 where !second.isSessionActive { try await Task.sleep(for: .milliseconds(20)) }
            #expect(second.activeLogger?.exercises.first?.sets.map(\.repsText) == ["5", "10"])
            #expect(second.isWorkoutPresented)
            second.endSession()
            first.endSession()
        }
    }

    @Test("A damaged draft is set aside and does not block a new session")
    func damaged() async throws {
        try await withDrafts { drafts in
            let key = Drafts.key(.workout, account)
            let bytes = Data(#"{"owner":"#.utf8)
            try bytes.write(to: ProtectedFileStore.url(key))
            let manager = launch(drafts, account)
            #expect(!manager.isSessionActive)
            #expect(try Data(contentsOf: ProtectedFileStore.url(key + ProtectedFileStore.damagedSuffix)) == bytes)
            manager.startSession(session())
            #expect(launch(drafts, account).isSessionActive)
            manager.endSession()
        }
    }

    // MARK: Drafts from earlier versions

    private func writeOldWorkout(_ defaults: UserDefaults) throws -> UUID {
        let entity = UUID()
        defaults.set("Old push", forKey: "wsm_session_name")
        defaults.set("lift", forKey: "wsm_workout_type")
        defaults.set(Date.now - 900, forKey: "wsm_started_at")
        defaults.set(entity.uuidString, forKey: "wsm_entity_id")
        try ProtectedFileStore.write(session().snapshot, key: "wsm_session_snapshot")
        return entity
    }

    @Test("An update moves the old workout to the account that was signed in")
    func oldWorkout() async throws {
        try await withDrafts { drafts in
            let entity = try writeOldWorkout(drafts.defaults)
            let manager = launch(drafts, account)
            #expect(manager.activeLogger?.sessionName == "Old push")
            #expect(manager.activeLogger?.sessionEntityId == entity)
            #expect(manager.activeLogger?.exercises.first?.sets.count == 2)
            #expect(drafts.defaults.object(forKey: "wsm_started_at") == nil)
            #expect(!FileManager.default.fileExists(atPath: ProtectedFileStore.url("wsm_session_snapshot").path))
            #expect(!launch(drafts, other).isSessionActive)
            #expect(launch(drafts, account).isSessionActive)
            manager.endSession()
        }
    }

    @Test("A new sign-in can't claim an old draft with no recorded owner")
    func oldWorkoutNewSignIn() async throws {
        try await withDrafts { drafts in
            _ = try writeOldWorkout(drafts.defaults)
            #expect(!launch(drafts, other, returning: false).isSessionActive)
            #expect(!launch(drafts, account).isSessionActive)
            #expect(drafts.defaults.string(forKey: "wsm_session_name") == nil)
        }
    }

    @Test("An old draft is kept while its sets can't be read")
    func oldWorkoutLocked() async throws {
        try await withDrafts { drafts in
            _ = try writeOldWorkout(drafts.defaults)
            try lock("wsm_session_snapshot")
            #expect(!launch(drafts, account).isSessionActive)
            unlock("wsm_session_snapshot")
            let manager = launch(drafts, account)
            #expect(manager.activeLogger?.exercises.first?.sets.count == 2)
            manager.endSession()
        }
    }

    // MARK: Climbing

    @Test("Climbs leave plain defaults, survive a relaunch and wait after eight hours")
    func climbing() async throws {
        try await withDrafts { drafts in
            let climbs = [ClimbAttempt(gradeSystem: .vScale, grade: "V5", attempts: 3, result: .project)]
            drafts.defaults.set(true, forKey: "climb_session_active")
            drafts.defaults.set("Gym", forKey: "climb_session_name")
            drafts.defaults.set(Date.now - 1200, forKey: "climb_started_at")
            drafts.defaults.set(try JSONEncoder().encode(climbs), forKey: "climb_climbs")

            let first = ClimbingSessionManager(drafts: drafts)
            first.open(account, returning: true)
            #expect(first.activeLogger?.climbs.map(\.id) == climbs.map(\.id))
            #expect(drafts.defaults.data(forKey: "climb_climbs") == nil)
            first.activeLogger?.logClimb(grade: "V6", attempts: 1, result: .project)
            first.climbStateChanged()

            let second = ClimbingSessionManager(drafts: drafts)
            second.open(other, returning: true)
            #expect(!second.isSessionActive && second.staleDraft == nil)
            second.open(account, returning: true)
            #expect(second.activeLogger?.climbs.map(\.grade) == ["V5", "V6"])
            #expect(second.activeLogger?.sessionName == "Gym")
            second.activeLogger?.startedAt = .now - 9 * 3600
            second.climbStateChanged()

            let third = ClimbingSessionManager(drafts: drafts)
            third.open(account, returning: true)
            #expect(!third.isSessionActive && third.staleDraft?.climbs.count == 2)
            third.resumeStale()
            #expect(third.isSessionPresented && third.activeLogger?.climbs.count == 2)
            third.endSession()
            let fourth = ClimbingSessionManager(drafts: drafts)
            fourth.open(account, returning: true)
            #expect(!fourth.isSessionActive && fourth.staleDraft == nil)
            [first, second].forEach { $0.endSession() }
        }
    }
}
