//
//  RoutineStore.swift
//  Atlas
//
//  What this file is:
//  - JSON-backed routine (template) storage for the routine builder and list screens.
//
//  Where it’s used:
//  - Injected as an environment object in `AtlasApp` and read/written by routine views.
//  - Saves to `routines.json` in the app Documents directory unless a custom URL is injected (tests).
//
//  Called from:
//  - Used by `RoutineListView`, `CreateRoutineView`, `ReviewRoutineView`, `EditRoutineView`, and `RoutinePreStartView` via environment injection.
//
//  Key concepts:
//  - Uses `Codable` structs to turn routine data into JSON on disk.
//  - `@Published` array notifies SwiftUI views whenever routines change.
//
//  Safe to change:
//  - Add new fields to `Routine`/`RoutineWorkout` (with migration defaults), adjust file name/location if you also update load/save.
//
//  NOT safe to change:
//  - Removing fields without a migration plan; it will break decoding of existing user data.
//  - How `fileURL` resolves the Documents directory; altering without care can orphan user files.
//
//  Common bugs / gotchas:
//  - Forgetting to call `save()` after edits will drop changes on app quit.
//  - Changing `filename` without moving old data will make existing routines disappear.
//
//  DEV MAP:
//  - See: DEV_MAP.md → B) Routines (templates)
//
// FLOW SUMMARY:
// Routine views read/write RoutineStore → store serializes routines to routines.json → on app start, `load()` hydrates the in-memory list for the UI.
//

import Foundation
import Combine

struct Routine: Identifiable, Codable, Hashable {
    let id: UUID
    var localId: String
    var name: String
    var createdAt: Date
    var updatedAt: Date?
    var workouts: [RoutineWorkout]
    var summary: String
    var source: RoutineSource
    var coachPlanId: UUID?
    var expiresOnCompletion: Bool
    var generatedForRange: StatsLens?
    var coachName: String?
    var coachGroup: String?

    /// DEV MAP: Routine data model; persisted via JSON in RoutineStore.
    init(
        id: UUID,
        localId: String? = nil,
        name: String,
        createdAt: Date,
        updatedAt: Date? = nil,
        workouts: [RoutineWorkout],
        summary: String = "",
        source: RoutineSource = .user,
        coachPlanId: UUID? = nil,
        expiresOnCompletion: Bool = false,
        generatedForRange: StatsLens? = nil,
        coachName: String? = nil,
        coachGroup: String? = nil
    ) {
        self.id = id
        let resolvedLocal = (localId?.isEmpty == false ? localId : nil) ?? id.uuidString
        self.localId = resolvedLocal
        self.name = name
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.workouts = workouts
        self.summary = summary
        self.source = source
        self.coachPlanId = coachPlanId
        self.expiresOnCompletion = expiresOnCompletion
        self.generatedForRange = generatedForRange
        self.coachName = coachName
        self.coachGroup = coachGroup
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case localId
        case name
        case createdAt
        case updatedAt
        case workouts
        case summary
        case source
        case coachPlanId
        case expiresOnCompletion
        case generatedForRange
        case coachName
        case coachGroup
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        let decodedLocal = try container.decodeIfPresent(String.self, forKey: .localId)
        name = try container.decode(String.self, forKey: .name)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
        workouts = try container.decode([RoutineWorkout].self, forKey: .workouts)
        summary = try container.decodeIfPresent(String.self, forKey: .summary) ?? ""
        source = try container.decodeIfPresent(RoutineSource.self, forKey: .source) ?? .user
        coachPlanId = try container.decodeIfPresent(UUID.self, forKey: .coachPlanId)
        expiresOnCompletion = try container.decodeIfPresent(Bool.self, forKey: .expiresOnCompletion) ?? false
        generatedForRange = try container.decodeIfPresent(StatsLens.self, forKey: .generatedForRange)
        coachName = try container.decodeIfPresent(String.self, forKey: .coachName)
        coachGroup = try container.decodeIfPresent(String.self, forKey: .coachGroup)
        let resolvedLocal = (decodedLocal?.isEmpty == false ? decodedLocal : nil) ?? id.uuidString
        localId = resolvedLocal
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(localId, forKey: .localId)
        try container.encode(name, forKey: .name)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encode(workouts, forKey: .workouts)
        try container.encode(summary, forKey: .summary)
        try container.encode(source, forKey: .source)
        try container.encode(coachPlanId, forKey: .coachPlanId)
        try container.encode(expiresOnCompletion, forKey: .expiresOnCompletion)
        try container.encode(generatedForRange, forKey: .generatedForRange)
        try container.encode(coachName, forKey: .coachName)
        try container.encode(coachGroup, forKey: .coachGroup)
    }
}

struct RoutineWorkout: Identifiable, Codable, Hashable {
    let id: UUID
    let name: String
    var wtsText: String
    var repsText: String
}

enum RoutineSource: String, Codable, Hashable {
    case user
    case coach
}

@MainActor
final class RoutineStore: ObservableObject {
    nonisolated(unsafe) static let coachGroupId: String = "coach_suggested"
    nonisolated(unsafe) static let defaultUserGroupId: String = "user_default"

    @Published var routines: [Routine] = [] // Live in-memory list that drives routine UI.
    @Published var groupDisplayNames: [String: String] = [:] // Persisted group titles keyed by groupId.
    @Published var hiddenCoachGroup: Bool = false
    @Published var groupUpdatedAt: [String: Date] = [:]
    private let filename = "routines.json"
    private let customStorageURL: URL?
    private weak var syncService: SyncService?

    init(storageURL: URL? = nil) {
        self.customStorageURL = storageURL // Tests can inject a sandboxed path to avoid touching real user data.
    }

    func configureSyncService(_ service: SyncService) {
        syncService = service
    }

    /// VISUAL TWEAK: Change the filename or directory here to affect which routine file the UI reads.
    /// VISUAL TWEAK: Change storage location here to adjust how routines persist.
    private var fileURL: URL {
        if let customStorageURL {
            return customStorageURL
        }
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        // If Documents is unavailable (rare), fall back to temp to avoid crashing file writes.
        return (documents ?? URL(fileURLWithPath: NSTemporaryDirectory())).appendingPathComponent(filename)
    }

    /// VISUAL TWEAK: Change how initial data populates here to affect what appears in the Routine UI by default.
    /// VISUAL TWEAK: Change decoding/encoding strategy here to adjust how routines persist.
    func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            let data = try Data(contentsOf: fileURL)
            let decoder = JSONDecoder()
            if let stored = try? decoder.decode(StoredRoutines.self, from: data) {
                routines = stored.routines
                groupDisplayNames = stored.groupDisplayNames ?? [:]
                hiddenCoachGroup = stored.hiddenCoachGroup ?? false
                groupUpdatedAt = stored.groupUpdatedAt ?? [:]
            } else {
                let decoded = try decoder.decode([Routine].self, from: data)
                routines = decoded
                groupDisplayNames = [:]
                hiddenCoachGroup = false
                groupUpdatedAt = [:]
            }
            if groupDisplayNames[Self.defaultUserGroupId] == nil {
                groupDisplayNames[Self.defaultUserGroupId] = "My Routines"
                groupUpdatedAt[Self.defaultUserGroupId] = Date()
            }
            for key in groupDisplayNames.keys where groupUpdatedAt[key] == nil {
                groupUpdatedAt[key] = Date()
            }
        } catch {
            print("RoutineStore load error: \(error)")
        }
        var repairedIds = false
        for idx in routines.indices {
            if routines[idx].localId.isEmpty {
                routines[idx].localId = routines[idx].id.uuidString
                repairedIds = true
            }
        }
        if repairedIds {
            save()
        }
    }

    /// VISUAL TWEAK: Change when this save runs to affect how quickly UI updates reflect persistence.
    /// VISUAL TWEAK: Change the encoder settings here to adjust how routines persist.
    func save() {
        do {
            let data = try JSONEncoder().encode(StoredRoutines(
                routines: routines,
                groupDisplayNames: groupDisplayNames,
                hiddenCoachGroup: hiddenCoachGroup,
                groupUpdatedAt: groupUpdatedAt
            ))
            try data.write(to: fileURL, options: .atomic)
        } catch {
            print("RoutineStore save error: \(error)")
        }
    }

    /// VISUAL TWEAK: Change insertion ordering here to affect how new routines surface in the list.
    /// VISUAL TWEAK: Change persistence timing here to adjust how routines persist.
    func addRoutine(_ routine: Routine) {
        var copy = routine
        copy.updatedAt = Date()
        routines.insert(copy, at: 0)
        save()
        #if DEBUG
        print("[ROUTINE][LOCAL] saved local_id=\(copy.id) title=\"\(copy.name)\" workouts=\(copy.workouts.count) group=\(copy.groupId)")
        #endif
        Task.detached { [weak syncService] in
            await syncService?.upsertAllRoutines()
        }
    }

    /// VISUAL TWEAK: Change deletion filters here to affect which routines disappear from the UI.
    /// VISUAL TWEAK: Change save timing here to adjust how routines persist.
    func deleteRoutine(id: UUID) {
        guard let routine = routines.first(where: { $0.id == id }) else { return }
        routines.removeAll { $0.id == id }
        save()
        Task.detached { [weak syncService] in
            await syncService?.deleteRoutineRemote(routine: routine)
        }
    }

    /// VISUAL TWEAK: Change which fields update here to affect how edits reflect in the preview UI.
    /// VISUAL TWEAK: Change mutation order here to adjust how routines persist.
    func updateWorkoutTexts(routineId: UUID, workoutId: UUID, wts: String?, reps: String?) {
        guard let routineIndex = routines.firstIndex(where: { $0.id == routineId }) else { return }
        guard let workoutIndex = routines[routineIndex].workouts.firstIndex(where: { $0.id == workoutId }) else { return }

        if let wts {
            routines[routineIndex].workouts[workoutIndex].wtsText = wts
        }
        if let reps {
            routines[routineIndex].workouts[workoutIndex].repsText = reps
        }
        routines[routineIndex].updatedAt = Date()
        save()
        #if DEBUG
        let routine = routines[routineIndex]
        print("[ROUTINE][LOCAL] saved local_id=\(routine.id) title=\"\(routine.name)\" workouts=\(routine.workouts.count) group=\(routine.groupId)")
        #endif
        Task.detached { [weak syncService] in
            await syncService?.upsertAllRoutines()
        }
    }

    /// VISUAL TWEAK: Change which fields are updatable to control what the Edit screen can save.
    func updateRoutine(_ routine: Routine) {
        guard let index = routines.firstIndex(where: { $0.id == routine.id }) else { return }
        var updated = routine
        updated.updatedAt = Date()
        routines[index] = updated
        save()
        #if DEBUG
        print("[ROUTINE][LOCAL] saved local_id=\(updated.id) title=\"\(updated.name)\" workouts=\(updated.workouts.count) group=\(updated.groupId)")
        #endif
        Task.detached { [weak syncService] in
            await syncService?.upsertAllRoutines()
        }
    }

    func displayName(forGroupId id: String, fallback: String) -> String {
        if id == RoutineStore.coachGroupId { return "Coach Suggested" }
        return groupDisplayNames[id].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 } ?? fallback
    }

    func setGroupDisplayName(for id: String, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            groupDisplayNames[id] = nil
        } else {
            groupDisplayNames[id] = trimmed
        }
        groupUpdatedAt[id] = Date()
        save()
    }

    func createGroup(named name: String) -> String {
        let id = "user_\(UUID().uuidString)"
        setGroupDisplayName(for: id, name: name)
        return id
    }

    func deleteGroup(id: String) {
        if id == Self.coachGroupId {
            hiddenCoachGroup = true
            groupUpdatedAt[id] = Date()
        } else {
            // Delete all routines in the group.
            routines.removeAll { $0.groupId == id }
        }
        groupDisplayNames[id] = nil
        save()
        Task.detached { [weak syncService] in
            await syncService?.upsertAllRoutines()
        }
    }

    func setGroup(for routineId: UUID, groupId: String) {
        guard let idx = routines.firstIndex(where: { $0.id == routineId }) else { return }
        routines[idx].coachGroup = groupId
        routines[idx].updatedAt = Date()
        save()
    }

    func showCoachGroup() {
        hiddenCoachGroup = false
        groupUpdatedAt[Self.coachGroupId] = Date()
        save()
    }
}

extension Routine {
    var safeLocalId: String { localId.isEmpty ? id.uuidString : localId }
    var localUUID: UUID { UUID(uuidString: safeLocalId) ?? id }
    var isCoachSuggested: Bool { source == .coach }
    var coachDisplayName: String? { coachName }
    var coachGroupLabel: String? { coachGroup }
    var groupId: String {
        if isCoachSuggested { return RoutineStore.coachGroupId }
        return coachGroup ?? RoutineStore.defaultUserGroupId
    }
}

private struct StoredRoutines: Codable {
    var routines: [Routine]
    var groupDisplayNames: [String: String]?
    var hiddenCoachGroup: Bool?
    var groupUpdatedAt: [String: Date]?
}

// MARK: - Remote merge helpers

extension RoutineStore {
    func mergeRemoteRoutines(rows: [RemoteRoutineRow], userId: UUID) {
        var changed = false
        let sortOrder: [UUID: Int] = Dictionary(uniqueKeysWithValues: rows.compactMap { row in
            let resolvedId = UUID(uuidString: (row.localId?.isEmpty == false ? row.localId! : row.id.uuidString)) ?? row.id
            return row.sortIndex.map { (resolvedId, $0) }
        })
        func applyPayload(_ payload: RoutinePayload?, to routine: inout Routine) {
            guard let payload else { return }
            let workouts = payload.workouts.map { RoutineWorkout(id: $0.id, name: $0.name, wtsText: $0.wtsText, repsText: $0.repsText) }
            if workouts.isEmpty == false {
                routine.workouts = workouts
            }
            routine.summary = payload.summary
            routine.expiresOnCompletion = payload.expiresOnCompletion
            routine.generatedForRange = payload.generatedForRange
            routine.coachName = payload.coachName
            routine.coachPlanId = payload.coachPlanId
            routine.source = payload.source
        }
        for row in rows where row.userId == userId || row.ownerUserId == userId {
            let remoteGroup = row.groupId.isEmpty ? RoutineStore.defaultUserGroupId : row.groupId
            let remoteLocalId = (row.localId?.isEmpty == false ? row.localId! : row.id.uuidString)
            let remoteId = UUID(uuidString: remoteLocalId) ?? row.id
            if let idx = routines.firstIndex(where: { $0.localId == remoteLocalId || $0.id == row.id }) {
                var local = routines[idx]
                let localUpdated = local.updatedAt ?? local.createdAt
                if row.updatedAt > localUpdated {
                    if row.deletedAt != nil {
                        routines.remove(at: idx)
                        changed = true
                        continue
                    }
                    local.name = row.title
                    local.coachGroup = remoteGroup
                    local.source = row.isCoachSuggested ? .coach : .user
                    local.updatedAt = row.updatedAt
                    local.createdAt = row.createdAt
                    local.localId = remoteLocalId
                    applyPayload(row.payload, to: &local)
                    routines[idx] = local
                    changed = true
                } else if local.localId.isEmpty {
                    local.localId = remoteLocalId
                    routines[idx] = local
                    changed = true
                }
            } else if row.deletedAt == nil {
                let routine = Routine(
                    id: remoteId,
                    localId: remoteLocalId,
                    name: row.title,
                    createdAt: row.createdAt,
                    updatedAt: row.updatedAt,
                    workouts: row.payload?.workouts.map { RoutineWorkout(id: $0.id, name: $0.name, wtsText: $0.wtsText, repsText: $0.repsText) } ?? [],
                    summary: row.payload?.summary ?? "",
                    source: row.payload?.source ?? (row.isCoachSuggested ? .coach : .user),
                    coachPlanId: row.payload?.coachPlanId,
                    expiresOnCompletion: row.payload?.expiresOnCompletion ?? false,
                    generatedForRange: row.payload?.generatedForRange,
                    coachName: row.payload?.coachName,
                    coachGroup: remoteGroup
                )
                routines.append(routine)
                changed = true
            }
        }
        if changed {
            routines.sort { lhs, rhs in
                let lSort = sortOrder[lhs.id] ?? sortOrder[lhs.localUUID]
                let rSort = sortOrder[rhs.id] ?? sortOrder[rhs.localUUID]
                if let lSort, let rSort {
                    return lSort < rSort
                }
                if lSort != nil { return true }
                if rSort != nil { return false }
                let lDate = lhs.updatedAt ?? lhs.createdAt
                let rDate = rhs.updatedAt ?? rhs.createdAt
                return lDate > rDate
            }
            save()
        }
    }

    func mergeRemoteRoutineExercises(rows: [RemoteRoutineExerciseRow]) {
        guard rows.isEmpty == false else { return }
        var changed = false
        let grouped = Dictionary(grouping: rows, by: { row in
            (row.routineLocalId?.isEmpty == false ? row.routineLocalId! : row.routineId.uuidString)
        })
        for (routineLocalId, exercises) in grouped {
            guard let idx = routines.firstIndex(where: { $0.localId == routineLocalId || $0.id.uuidString == routineLocalId || $0.id == exercises.first?.routineId }) else { continue }
            let routineUpdated = routines[idx].updatedAt ?? routines[idx].createdAt
            let remoteUpdated = exercises.compactMap { $0.updatedAt }.max() ?? .distantPast
            guard remoteUpdated >= routineUpdated else { continue }
            let activeExercises = exercises.filter { $0.deletedAt == nil }
            if activeExercises.isEmpty {
                routines[idx].workouts = []
                routines[idx].updatedAt = remoteUpdated
                changed = true
                continue
            }
            let existing = Dictionary(uniqueKeysWithValues: routines[idx].workouts.map { ($0.id, $0) })
            let workouts: [RoutineWorkout] = activeExercises
                .sorted { ($0.sortIndex ?? $0.sortOrder) < ($1.sortIndex ?? $1.sortOrder) }
                .map { row in
                    let cached = existing[row.id]
                    return RoutineWorkout(
                        id: row.id,
                        name: row.exerciseName,
                        wtsText: cached?.wtsText ?? "",
                        repsText: cached?.repsText ?? ""
                    )
                }
            routines[idx].workouts = workouts
            routines[idx].updatedAt = remoteUpdated
            changed = true
        }
        if changed { save() }
    }

    func mergeRemoteRoutineGroups(rows: [RemoteRoutineGroupRow], userId: UUID) {
        var changed = false
        for row in rows where row.userId == userId {
            let localUpdated = groupUpdatedAt[row.groupId] ?? .distantPast
            if row.updatedAt >= localUpdated {
                groupDisplayNames[row.groupId] = row.displayName ?? groupDisplayNames[row.groupId]
                if row.groupId == Self.coachGroupId {
                    hiddenCoachGroup = row.hidden
                }
                groupUpdatedAt[row.groupId] = row.updatedAt
                changed = true
            }
        }
        if changed { save() }
    }
}
