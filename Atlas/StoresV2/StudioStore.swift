import Foundation
import Observation

/// Pictures to share: the numbers of a workout, templates and drafts. Nothing leaves the device here.
@MainActor @Observable
final class StudioStore {
    /// What the next picture hides. New projects start with everything private hidden.
    var shield: PrivacyShield { didSet { context.set(shield, "shield") } }

    private let context: AthleteContext
    private let history: HistoryStore
    private let recovery: RecoveryStore

    init(_ context: AthleteContext, history: HistoryStore, recovery: RecoveryStore) {
        self.context = context
        self.history = history
        self.recovery = recovery
        shield = context.setting("shield", PrivacyShield())
    }

    var projects: [StudioProject] { context.records.list(.studio).sorted { $0.updatedAt > $1.updatedAt } }
    func save(_ project: StudioProject) { context.records.save(project, .studio, happenedAt: project.updatedAt) }
    func remove(_ project: StudioProject) { context.records.remove(project.id, .studio) }

    func start(_ template: StoryTemplate?, workout: UUID?) -> StudioProject {
        var project = StudioProject(template: template, workout: workout, at: context.now())
        project.shield = shield
        return project
    }

    /// The numbers a workout has. A missing one isn't in the list, so no template shows a blank or a zero.
    /// The interface turns them into text in the athlete's units.
    func values(for workout: UUID) -> [StudioStat: Double] {
        let history = history.current
        guard let fact = history.facts.first(where: { $0.id == workout }) else { return [:] }
        var values: [StudioStat: Double] = [:]
        if fact.minutes > 0 { values[.duration] = fact.minutes * 60 }
        values[.volume] = fact.volumeKg
        values[.sets] = fact.sets.map(Double.init)
        if fact.records > 0 { values[.records] = Double(fact.records) }
        let sets = history.sets.filter { $0.workout == workout && $0.kind.countsForStrength }
        values[.topSet] = sets.map(\.kg).filter { $0 > 0 }.max()
        values[.oneRepMax] = sets.compactMap { history.log.formula.estimate($0, bodyweight: history.log.bodyweight)?.kg }.max()

        let climbs = history.climbs.filter { $0.session == workout }
        if !climbs.isEmpty {
            values[.sends] = Double(climbs.filter(\.outcome.isSend).count)
            values[.tries] = Double(climbs.map(\.attempts).reduce(0, +))
            values[.highPoint] = climbs.compactMap(\.highPoint).max().map(Double.init)
        }
        if let meters = fact.meters, meters > 0 {
            if fact.discipline == .swimming {
                values[.swimDistance] = meters
                if fact.minutes > 0 { values[.swimPace] = fact.minutes * 60 / meters * 100 }
            } else {
                values[.distance] = meters
                if fact.minutes > 0 { values[.pace] = fact.minutes * 60 / (meters / 1_000) }
            }
        }
        let day = context.calendar.startOfDay(for: fact.date)
        values[.restingHeartRate] = recovery.vitals[.restingHeartRate]?.days.first { $0.day == day }?.value
        values[.sleep] = recovery.vitals[.sleepHours]?.days.first { $0.day == day }?.value
        if recovery.streak > 0 { values[.streak] = Double(recovery.streak) }
        values[.bodyweight] = history.log.bodyweight
        return values
    }

    /// The hardest send of the workout in each scale, as the grade was logged.
    func hardestSend(in workout: UUID) -> String? {
        history.current.climbs.filter { $0.session == workout && $0.outcome.isSend }.max { ($0.scale.level(of: $0.grade) ?? -1) < ($1.scale.level(of: $1.grade) ?? -1) }?.grade
    }

    func templates(for workout: UUID) -> [StoryTemplate] {
        var stats = Set(values(for: workout).keys)
        if hardestSend(in: workout) != nil { stats.formUnion([.hardestSend, .pyramid]) }
        if history.current.extras[workout]?.song != nil { stats.insert(.song) }
        if history.current.extras[workout]?.shoeId != nil { stats.insert(.shoes) }
        stats.insert(.date)
        return StoryTemplate.available(for: stats, shield: shield)
    }
}
