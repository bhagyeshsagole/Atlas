//
//  AtlasApp.swift
//  Atlas
//
//  What this file is:
//  - App entry point that builds the data containers and injects shared stores into the UI.
//
//  Where it’s used:
//  - Runs at launch and wraps `ContentView` with environment objects for routines and history.
//  - Builds the SwiftData container that every screen depends on for persistence.
//
//  Called from:
//  - iOS app entry (main target) instantiates this `App` type; it then presents `ContentView`.
//
//  Key concepts:
//  - SwiftData `ModelContainer` is the on-device database; `ModelContext` is the handle we use to read/write it.
//  - `@StateObject` keeps shared stores alive for the whole app session instead of recreating them per view.
//
//  Safe to change:
//  - Logging lines or minor boot diagnostics; toggling debug prints.
//
//  NOT safe to change:
//  - The model list passed into the container or how the container is shared; changing this can break stored data.
//  - Environment injection of `RoutineStore` and `HistoryStore`, which routes data to the rest of the app.
//
//  Common bugs / gotchas:
//  - Removing a model from `modelTypes` can make SwiftData forget saved data for that type.
//  - Creating multiple `ModelContainer` instances will fragment persistence across screens.
//
//  DEV MAP:
//  - See: DEV_MAP.md → A) App Entry + Navigation
//
// FLOW SUMMARY:
// App launch → build SwiftData ModelContainer → create RoutineStore + HistoryStore → inject into ContentView → child screens read/write via shared context.
//

import SwiftUI
import SwiftData
import Foundation
import CryptoKit

@main
@MainActor
struct AtlasApp: App {
    /// DEV MAP: App entry + shared model container wiring lives here.
    @State private var routineStore: RoutineStore
    @State private var historyStore: HistoryStore
    @StateObject private var authStore: AuthStore
    @State private var friendsStore: FriendsStore
    @State private var friendHistoryStore: FriendHistoryStore
    @State private var cloudSyncCoordinator: CloudSyncCoordinator
    @State private var usernameStore: UsernameStore
    @State private var healthKitStore: HealthKitStore
    @State private var syncService: SyncService
    @State private var notesStore: ExerciseNotesStore
    @StateObject private var bootCoordinator: AppBootCoordinator
    @Environment(\.scenePhase) private var scenePhase

    @State private var dependencies: AppDependencies
    @State private var currentUserId: String?

    init() {
        let authStore = AuthStore()
        let deps = AtlasPersistence.makeDependencies(for: authStore, userId: authStore.currentUserId?.uuidString)
        _authStore = StateObject(wrappedValue: authStore)
        _routineStore = State(initialValue: deps.routineStore)
        _historyStore = State(initialValue: deps.historyStore)
        _friendsStore = State(initialValue: deps.friendsStore)
        _friendHistoryStore = State(initialValue: deps.friendHistoryStore)
        _cloudSyncCoordinator = State(initialValue: deps.cloudSyncCoordinator)
        _usernameStore = State(initialValue: deps.usernameStore)
        _healthKitStore = State(initialValue: deps.healthKitStore)
        _syncService = State(initialValue: deps.syncService)
        _notesStore = State(initialValue: deps.notesStore)
        _dependencies = State(initialValue: deps)
        _currentUserId = State(initialValue: authStore.currentUserId?.uuidString)
        _bootCoordinator = StateObject(wrappedValue: AppBootCoordinator(
            authStore: authStore,
            syncService: deps.syncService,
            friendsStore: deps.friendsStore,
            historyStore: deps.historyStore
        ))
    }

    /// Builds the main scene and injects the shared model container.
    /// Change impact: Changing the root view or container wiring alters navigation and data availability across the app.
    var body: some Scene {
        WindowGroup {
            AuthGateView()
                .id(currentUserId ?? "guest")
                .environmentObject(routineStore)
                .environmentObject(historyStore)
                .environmentObject(authStore)
                .environmentObject(friendsStore)
                .environmentObject(friendHistoryStore)
                .environmentObject(cloudSyncCoordinator)
                .environmentObject(usernameStore)
                .environmentObject(healthKitStore)
                .environmentObject(syncService)
                .environmentObject(notesStore)
                .environmentObject(bootCoordinator)
                .task {
                    authStore.startIfNeeded()
                    await cloudSyncCoordinator.startIfNeeded()
                    await syncService.processOutboxAndPull()
                    bootCoordinator.startBackgroundBootIfNeeded(reason: "app-launch")
                    #if DEBUG
                    await EdgeFunctionClient.debugLogHealth()
                    await EdgeFunctionClient.debugCheckParseImportHealth()
                    #endif
                }
                .onOpenURL { url in
                    authStore.handleAuthRedirect(url)
                    Task { await authStore.restoreSessionIfNeeded() }
                }
                .onChange(of: scenePhase) { phase in
                    if phase == .active {
                        Task { await cloudSyncCoordinator.syncIfNeeded(reason: "foreground") }
                        Task { await syncService.processOutboxAndPull() }
                        bootCoordinator.startBackgroundBootIfNeeded(reason: "foreground")
                    }
                }
                .onChange(of: authStore.userId) { _, newUserId in
                    Task { await rebuildDependencies(for: newUserId) }
                }
                .preferredColorScheme(.dark)
        }
        .modelContainer(dependencies.container)
    }

    @MainActor
    private func rebuildDependencies(for newUserId: String?) async {
        if newUserId == currentUserId { return }
        let previousUser = currentUserId

        // Phase 1 fix: Flush outbox before switching users to prevent data loss
        if let previousUser, previousUser != newUserId {
            #if DEBUG
            print("[BOOT] User switching from \(previousUser) to \(newUserId ?? "nil"), flushing outbox first...")
            #endif
            // Flush the OLD syncService's outbox before wiping
            let flushed = await syncService.flush(reason: "signOut", timeout: 30)
            if flushed {
                AtlasPersistence.wipeLocalData(for: previousUser)
                clearUserDefaults(for: previousUser)
            } else {
                #if DEBUG
                print("[BOOT][WARN] Skipped wipe for user \(previousUser) because flush failed.")
                #endif
            }
        }

        let deps = AtlasPersistence.makeDependencies(for: authStore, userId: newUserId)
        routineStore = deps.routineStore
        historyStore = deps.historyStore
        friendsStore = deps.friendsStore
        friendHistoryStore = deps.friendHistoryStore
        cloudSyncCoordinator = deps.cloudSyncCoordinator
        usernameStore = deps.usernameStore
        healthKitStore = deps.healthKitStore
        syncService = deps.syncService
        notesStore = deps.notesStore
        bootCoordinator.update(
            authStore: authStore,
            syncService: deps.syncService,
            friendsStore: deps.friendsStore,
            historyStore: deps.historyStore
        )
        dependencies = deps
        currentUserId = newUserId
        if let newUserId {
            UserDefaults.standard.set(newUserId, forKey: "lastAuthenticatedUserId")
        } else {
            UserDefaults.standard.removeObject(forKey: "lastAuthenticatedUserId")
        }
        routineStore.load()
        await cloudSyncCoordinator.startIfNeeded()
        friendHistoryStore.clear()
        await friendsStore.startIfNeeded()
        // Kick off background boot (non-blocking hydration/profile refresh)
        if newUserId != nil {
            bootCoordinator.startBackgroundBootIfNeeded(reason: "auth-change")
        }
    }

    private func clearUserDefaults(for userId: String) {
        AtlasPersistence.clearUserDefaults(for: userId)
    }
}

enum AtlasPersistence {
    /// DEV NOTE: Add/remove SwiftData @Model types in `modelTypes`.
    static let modelTypes: [any PersistentModel.Type] = [
        Workout.self,
        WorkoutSession.self,
        ExerciseLog.self,
        SetLog.self,
        SyncOutboxItem.self,
        HealthWorkoutCache.self,
        ExerciseNote.self
    ]

    static var isInMemory: Bool = false

    static func userHash(for userId: String?) -> String {
        guard let userId, let data = userId.data(using: .utf8) else { return "guest" }
        let digest = SHA256.hash(data: data)
        return String(digest.compactMap { String(format: "%02x", $0) }.joined().prefix(16))
    }

    static func scope(for userId: String?) -> UserScope {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let key = userHash(for: userId)
        let directory = base
            .appendingPathComponent("AtlasData", isDirectory: true)
            .appendingPathComponent("user_\(key)", isDirectory: true)

        // Migrate any legacy directory named by raw userId.
        if let userId {
            let legacyDir = base
                .appendingPathComponent("AtlasData", isDirectory: true)
                .appendingPathComponent(userId, isDirectory: true)
            if FileManager.default.fileExists(atPath: legacyDir.path) &&
                FileManager.default.fileExists(atPath: directory.path) == false {
                try? FileManager.default.createDirectory(at: directory.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? FileManager.default.moveItem(at: legacyDir, to: directory)
            }
        }

        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            #if DEBUG
            print("[BOOT][ERROR] Failed to create store directory: \(error)")
            #endif
        }

        let storeURL = directory.appendingPathComponent("Atlas.store")
        let routineFilename = "routines_\(key).json"
        let routineURL = directory.appendingPathComponent(routineFilename)
        return UserScope(userId: userId, key: key, directory: directory, storeURL: storeURL, routineURL: routineURL)
    }

    static func userDirectory(for userId: String?) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let directory = base
            .appendingPathComponent("AtlasData", isDirectory: true)
            .appendingPathComponent(userId ?? "guest", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            #if DEBUG
            print("[BOOT][ERROR] Failed to create store directory: \(error)")
            #endif
        }
        return directory
    }

    static func routineFileURL(for userId: String?) -> URL {
        let scope = scope(for: userId)
        return scope.routineURL
    }

    static func migrateLegacyRoutineFile(to destination: URL, currentUserId: String?, lastKnownUserId: String?) {
        guard let currentUserId, let lastKnownUserId, currentUserId == lastKnownUserId else { return }
        guard FileManager.default.fileExists(atPath: destination.path) == false else { return }
        let legacy = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("routines.json")
        guard let legacy, FileManager.default.fileExists(atPath: legacy.path) else { return }
        do {
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: legacy, to: destination)
            #if DEBUG
            print("[BOOT] Migrated legacy routines.json to per-user location.")
            #endif
            try? FileManager.default.removeItem(at: legacy)
        } catch {
            #if DEBUG
            print("[BOOT][WARN] Failed to migrate routines.json: \(error)")
            #endif
        }
    }

    static func makeContainer(for userId: String?) -> ModelContainer {
        let schema = Schema(modelTypes)
        let scope = scope(for: userId)
        let storeURL = scope.storeURL
        do {
            let config = ModelConfiguration(
                "Atlas",
                schema: schema,
                url: storeURL
            )
            let container = try ModelContainer(for: schema, configurations: config)
            #if DEBUG
            print("[BOOT] SwiftData container initialized user=\(userId ?? "guest").")
            print("[BOOT] SwiftData store url=\(storeURL.path)")
            #endif
            isInMemory = config.isStoredInMemoryOnly
            return container
        } catch {
            #if DEBUG
            print("[BOOT] SwiftData container failed: \(error). Falling back to in-memory.")
            #endif
            let fallback = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            isInMemory = true
            return (try? ModelContainer(for: schema, configurations: fallback))
        ?? (try! ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)))
        }
    }

    static func wipeLocalData(for userId: String?) {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let directory = base
            .appendingPathComponent("AtlasData", isDirectory: true)
            .appendingPathComponent("user_\(userHash(for: userId))", isDirectory: true)
        do {
            if FileManager.default.fileExists(atPath: directory.path) {
                try FileManager.default.removeItem(at: directory)
                #if DEBUG
                print("[BOOT] Wiped local store for user=\(userId ?? "guest")")
                #endif
            }
            if let userId {
                let legacyDir = base.appendingPathComponent("AtlasData", isDirectory: true).appendingPathComponent(userId, isDirectory: true)
                if FileManager.default.fileExists(atPath: legacyDir.path) {
                    try? FileManager.default.removeItem(at: legacyDir)
                }
            }
            let legacyFiles = ["Atlas.store", "Atlas.store-wal", "Atlas.store-shm"].map {
                base.appendingPathComponent("AtlasData", isDirectory: true).appendingPathComponent($0)
            }
            for file in legacyFiles where FileManager.default.fileExists(atPath: file.path) {
                try? FileManager.default.removeItem(at: file)
            }
        } catch {
            #if DEBUG
            print("[BOOT][WARN] Failed to wipe directory \(directory.path): \(error)")
            #endif
        }
    }

    static func clearUserDefaults(for userId: String) {
        let defaults = UserDefaults.standard
        let userKey = userHash(for: userId)
        let prefixes = ["sync_\(userId)_", "sync_\(userKey)_"]
        for key in defaults.dictionaryRepresentation().keys where prefixes.contains(where: { key.hasPrefix($0) }) || key.contains(userId) || key.contains(userKey) {
            defaults.removeObject(forKey: key)
        }
        defaults.removeObject(forKey: "cloudsync.state.sessions.\(userKey)")
        ["weightUnit", "statsShowMinimums", "statsShowMuscles", "statsShowSections", "statsShowAlerts", "healthkit_last_checked_at", "atlas.username", "atlas.usernamePromptDismissed", "pinned_exercise_ids", "user_settings.updated_at"]
            .forEach { defaults.removeObject(forKey: $0) }
    }

    @MainActor
    static func makeDependencies(for authStore: AuthStore, userId: String?) -> AppDependencies {
        let scope = scope(for: userId)
        let container = makeContainer(for: userId)
        let modelContext = ModelContext(container)
        let routineURL = scope.routineURL
        let lastKnownUserId = UserDefaults.standard.string(forKey: "lastAuthenticatedUserId")
        migrateLegacyRoutineFile(to: routineURL, currentUserId: userId, lastKnownUserId: lastKnownUserId)
        let routineStore = RoutineStore(storageURL: routineURL)
        routineStore.load()
        let historyStore = HistoryStore(modelContext: modelContext)
        let friendsStore = FriendsStore(authStore: authStore)
        let friendHistoryStore = FriendHistoryStore(authStore: authStore)
        let cloudSyncCoordinator = CloudSyncCoordinator(historyStore: historyStore, authStore: authStore, userKey: scope.key)
        historyStore.configureCloudSyncCoordinator(cloudSyncCoordinator)
        historyStore.configureCloudSync(client: authStore.supabaseClient)
        let usernameStore = UsernameStore()
        let healthKitStore = HealthKitStore(modelContext: modelContext)
        let syncService = SyncService(
            modelContext: modelContext,
            authStore: authStore,
            routineStore: routineStore,
            historyStore: historyStore,
            userId: userId,
            userKey: scope.key
        )
        let notesStore = ExerciseNotesStore(
            modelContext: modelContext,
            syncService: syncService,
            userIdProvider: { authStore.currentUserId }
        )
        historyStore.configureSyncService(syncService)
        routineStore.configureSyncService(syncService)
        friendsStore.configureSyncService(syncService)
        syncService.configureNotesStore(notesStore)

        return AppDependencies(
            container: container,
            modelContext: modelContext,
            routineStore: routineStore,
            historyStore: historyStore,
            friendsStore: friendsStore,
            friendHistoryStore: friendHistoryStore,
            cloudSyncCoordinator: cloudSyncCoordinator,
            usernameStore: usernameStore,
            healthKitStore: healthKitStore,
            syncService: syncService,
            notesStore: notesStore,
            scope: scope
        )
    }
}

struct AppDependencies {
    let container: ModelContainer
    let modelContext: ModelContext
    let routineStore: RoutineStore
    let historyStore: HistoryStore
    let friendsStore: FriendsStore
    let friendHistoryStore: FriendHistoryStore
    let cloudSyncCoordinator: CloudSyncCoordinator
    let usernameStore: UsernameStore
    let healthKitStore: HealthKitStore
    let syncService: SyncService
    let notesStore: ExerciseNotesStore
    let scope: UserScope
}

struct UserScope {
    let userId: String?
    let key: String
    let directory: URL
    let storeURL: URL
    let routineURL: URL
}
